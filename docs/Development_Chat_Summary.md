# Development chat summary · Shared core through Proposed I

- **Prepared** on 16 November 2026 and updated on 18 November 2026.
- **Repository** at `D:\tushar\Downloads\FFT_IFFT`.
- **Implementation checkpoint** at `c1aef72` (`every power of two from 16 through 1024`).
- **Scope** covers the shared-core refactor, baseline cascade, Proposed I implementation and verification, and the first FPGA test plan.

## 1. Current result

The repository contains two complete, simulation-verified cascades. The baseline reorders the filtered FFT output before the inverse. Proposed I schedules the inverse directly from the FFT's output order.

| Design | Top module | Sizes verified in behavioral simulation | First valid pair at N = 16 and N = 64 |
|---|---|---|---|
| Baseline | `cascade_naive` | 16 and 64 in Icarus Verilog | 21 and 99 cycles |
| Proposed I (ASAP) | `cascade_asap` | 16, 32, 64, 128, 256, 512, and 1024 in Vivado | 18 and 78 cycles |

The immediate hardware task is a 16-point self-test on the candidate ZedBoard using a stored frame. The board wrapper, constraints, synthesis, implementation, and on-board measurements are pending. Proposed II interleaving and the Python/TFT interface are still planned work.

### Baseline cascade

```text
16-bit complex input lanes
          |
          v
        fft.v
          | 17-bit frequency-domain lanes
          v
       hmul.v
          | multiply by the stored filter spectrum H
          v
       reoc.v
          | reorder complete pairs for the baseline IFFT
          v
   ifft_naive.v
          | inverse core, then saturation
          v
16-bit complex output lanes + out_valid
```

The top-level module is [cascade_naive.v](D:/tushar/Downloads/FFT_IFFT/rtl/cascade_naive.v). It passed Icarus Verilog simulation at N = 16 and N = 64, including numerical outputs, intermediate streams, labels, valid timing, and reset/restart checks.

Measured first-output latency:

- N = 16: **21 cycles**.
- N = 64: **99 cycles**.

The user's Vivado screenshots independently confirmed the N = 16 **standalone FFT** test in Vivado 2025.2. The recorded baseline IFFT and complete-cascade verification used Icarus Verilog.

## 2. Working agreement established in the chat

- Proceed in manageable implementation steps, pausing at useful checkpoints.
- Explain the hardware arrangement and interface before changing code.
- Explicitly list repository changes after each step.
- Preserve the established architecture, arithmetic, and interfaces unless a change is explained.
- Verify each step with relevant tests; distinguish actual tests from expected behavior.
- The repository is the primary source for what is implemented. PDF plans and conversation claims are supporting context.

The user initially asked for no changes during analysis, then explicitly authorized implementation with “let's start” and subsequent requests to continue.

## 3. Starting point before our changes

The repository already contained the forward FFT, H multiplier, and REOC, along with their supporting primitives, Python models, and reference vectors.

Existing RTL:

- `butterfly.v`: signed radix-2 sums/differences, with selectable halving or saturation.
- `cmult.v`: fixed-point complex multiplication.
- `stage.v`: butterfly plus bottom-lane twiddle multiplication.
- `dsd.v`: delay-switch-delay data routing.
- `fft.v`: complete forward FFT, including preprocessing and the stage chain.
- `hmul.v`: multiplication by the stored filter spectrum H.
- `reoc.v`: baseline reorder using a tapped delay chain.

The missing functionality was the complete inverse transform wrapper and cascade top level. The agreed first step was to extract the common FFT/baseline-IFFT stage chain into a reusable module.

## 4. Step 1: add the reusable core

Added:

- [rtl/core.v](D:/tushar/Downloads/FFT_IFFT/rtl/core.v)
- [tb/tb_core.v](D:/tushar/Downloads/FFT_IFFT/tb/tb_core.v)

At this first checkpoint, the existing FFT was still unchanged. The new core was tested separately before connecting it inside the FFT.

### Core responsibilities

For N = 16:

```text
Prepared pairs -> Stage A -> DSD 4 -> Stage B -> DSD 2 -> Stage C -> DSD 1 -> Stage D
```

The core contains the butterfly/twiddle stages, interstage DSDs, and logic deriving stage labels, twiddle indices, and switch controls.

It receives:

- `clk` and synchronous active-high `rst`.
- Two complex input lanes, each component W bits wide; W defaults to 17.
- `in_lab`: the butterfly label currently being processed by stage A.

It produces two W-bit complex lanes and `out_lab`, the current final-stage butterfly label.

The core has no independent counter, input preprocessing DSD, input sign extension, output-port saturation, or valid pipeline. Its caller supplies the phase through `in_lab`, advancing every clock.

### Configuration and timing

| Configuration | SHIFT | INV |
|---|---:|---:|
| Forward FFT | 1 | 0 |
| Baseline inverse transform | 0 | 1 |

At N = 16, the stage start offsets relative to stage A are 0, 4, 6, and 7 cycles. These are calculated from N. The standalone core delay is 7 cycles; at N = 64 it is 31 cycles.

The core testbench compares forward results with `fft_out` vectors. For inverse mode, it applies test-only 16-bit saturation and compares with `naive_out` vectors. This tests the inverse core's externally observable result, rather than every internal 17-bit inverse intermediate.

Both modes passed at both sizes: 88 pairs at N = 16 and 352 pairs at N = 64, covering 11 frames per configuration. Labels and measured timing matched.

## 5. Step 2: refactor fft.v to instantiate the core

Modified:

- [rtl/fft.v](D:/tushar/Downloads/FFT_IFFT/rtl/fft.v): replaced its internal stage-generation chain with a `core` instance named `datapath`.
- [tb/tb_fft.v](D:/tushar/Downloads/FFT_IFFT/tb/tb_fft.v): updated its compile-command comment to include `rtl/core.v`.
- [tb/tb_hmul.v](D:/tushar/Downloads/FFT_IFFT/tb/tb_hmul.v): same command-comment update.
- [tb/tb_reoc.v](D:/tushar/Downloads/FFT_IFFT/tb/tb_reoc.v): same command-comment update.

The testbench logic did not change. The edited files also received a final newline.

The resulting hierarchy is:

```text
fft.v
  |-- Input sign extension: 16 bits -> 17 bits
  |-- Preprocessing DSD
  |-- Counter and stage-A label generation
  |-- Input-valid delay
  `-- core instance: SHIFT=1, INV=0
        `-- Processing stages and interstage DSDs
```

### Why instantiate core inside fft?

`core.v` defines a circuit. An instance places that circuit into the design and connects it. Without the instance, the FFT wrapper would prepare inputs but have no connected processing stages to compute the transform.

The FFT and IFFT instantiate separate physical cores. They share a module definition, not one time-shared hardware processor.

### Preserving the original schedule

For N = 16, the wrapper supplies `in_lab = cnt - 4`. The core subtracts its relative stage offsets:

| Stage | New calculation | Original calculation |
|---|---|---|
| A | `(cnt - 4) - 0` | `cnt - 4` |
| B | `(cnt - 4) - 4` | `cnt - 8` |
| C | `(cnt - 4) - 6` | `cnt - 10` |
| D | `(cnt - 4) - 7` | `cnt - 11` |

Thus the stage labels, twiddle selections, and switch schedule remain equivalent.

### Verification

All 17 simulations in that checkpoint passed: 15 core/existing regression runs, plus direct original-versus-refactored FFT comparisons at N = 16 and N = 64.

The direct comparisons checked data, labels, and valid signals at 1,024 observations per size, including reset. All matched. These were simulation comparisons, not a formal proof.

N = 16 FFT latency remained 11 cycles; FFT -> H -> REOC first output remained cycle 14.

## 6. Step 3: implement the baseline IFFT wrapper

Added:

- [rtl/ifft_naive.v](D:/tushar/Downloads/FFT_IFFT/rtl/ifft_naive.v)
- [tb/tb_ifft_naive.v](D:/tushar/Downloads/FFT_IFFT/tb/tb_ifft_naive.v)

No existing repository files were modified in this step.

```text
REOC data + REOC out_lab
            |
            v
      core: SHIFT=0, INV=1
            |
       17-bit outputs
            |
       sat16 on each component
            |
       16-bit output pairs
```

Important decisions:

- REOC already delivers `(Y_j, Y_(j+N/2))`, so the IFFT needs no input preprocessing DSD.
- Inputs are already 17 bits; no input sign extension is needed.
- REOC's `out_lab` becomes the IFFT's `in_lab`.
- `INV=1` selects conjugated twiddles.
- `SHIFT=0` removes stage halving. This inverse is unnormalized because the preceding forward FFT already supplies the cascade's 1/N scaling.
- Final output conversion saturates to signed 16-bit range while retaining 15 fractional bits. It adds no register delay.
- The wrapper preserves the baseline's bit-reversed pair order.
- The complete cascade owns valid timing; `ifft_naive.v` itself has no valid interface.

Saturation examples, using stored integer values:

| Internal value | Output value |
|---:|---:|
| 12000 | 12000 |
| 40000 | 32767 |
| -40000 | -32768 |

### IFFT test coverage

1. IFFT alone: `reoc_out` input against `naive_out` expected output.
2. REOC -> IFFT: `hmul_out` input against `naive_out`.
3. Directed DC-only spectra checking known constant inverse outputs, signed limits, clipping, and restart after reset.

| Result | N = 16 | N = 64 |
|---|---:|---:|
| Model pairs checked per configuration | 88 | 352 |
| Model frames | 11 | 11 |
| IFFT-only delay | 7 cycles | 31 cycles |
| REOC + IFFT delay | 10 cycles | 52 cycles |
| Directed output pairs | 64 | 256 |
| Label errors | 0 | 0 |

All checks passed. Including existing regressions, this checkpoint had 17 passing simulation runs.

## 7. Step 4: implement the complete baseline cascade

Added:

- [rtl/cascade_naive.v](D:/tushar/Downloads/FFT_IFFT/rtl/cascade_naive.v)
- [tb/tb_cascade_naive.v](D:/tushar/Downloads/FFT_IFFT/tb/tb_cascade_naive.v)

No existing repository files were modified in this step.

### Data and control connections

| Connection | Purpose |
|---|---|
| FFT data -> H multiplier | Apply the filter spectrum |
| FFT `out_lab` -> H multiplier `m` | Select coefficients for the correct bin pair |
| H-multiplier data -> REOC | Reorder the filtered frequency bins |
| FFT `out_lab` -> REOC `m` | Identify the arriving pair |
| REOC data -> IFFT data | Supply stage-A pairs |
| REOC `out_lab` -> IFFT `in_lab` | Align inverse-stage control |

External ports are `clk`, `rst`, `in_valid`, four signed 16-bit input components, four signed 16-bit output components, and `out_valid`.

The wrapper reuses FFT `out_valid`, delaying it by the additional REOC-plus-IFFT latency. Timing constants are computed at elaboration from stage delays and the reorder dependency constraint. They are not copied from the paper's numeric examples.

| Size | FFT | H multiplier | REOC | IFFT | Total |
|---|---:|---:|---:|---:|---:|
| N = 16 | 11 | 0 | 3 | 7 | **21** |
| N = 64 | 47 | 0 | 21 | 31 | **99** |

These numbers use cycle 0 as the first input-pair cycle after reset.

### Streaming contract

- Supply the first input pair immediately after synchronous reset.
- Supply complete frames back to back, two complex samples per clock, in the project's specified input order.
- `in_valid` marks the continuous stream and its end; it does not stop counters or storage.
- Reset before starting a new independent stream.
- Arbitrary bubbles, stalls, and backpressure are not implemented.
- The baseline output remains in its defined pair order and carries the H ROM's scaling factor.

### Complete-cascade verification

The testbench records every cycle at four points: FFT output, H-multiplier output, REOC output, and final output. It finds the output offsets from the data and then checks the model timings and valid signals.

Two complete runs are performed per size:

1. Cold start with all 11 reference frames.
2. A fresh run after reset interrupts active processing, with the first input frame changed by rotating the frame sequence.

This checks the handling of stale data in REOC's unreset registers as well as reset of the control and valid pipelines.

| Result | N = 16 | N = 64 |
|---|---:|---:|
| Final pairs matching per complete run | 88/88 | 352/352 |
| First FFT and H output | Cycle 11 | Cycle 47 |
| First REOC output | Cycle 14 | Cycle 68 |
| First final output | Cycle 21 | Cycle 99 |
| Output-valid count per run | 88 | 352 |
| Label/valid mismatches | 0 | 0 |

All intermediate outputs also matched. The final checkpoint passed **19 simulation runs**: two complete-cascade simulations plus the established 17-run regression suite.

### Independent numerical comparison

The actual RTL output was captured and reordered into natural sample order. For the first random frame at each size, NumPy independently calculated:

```text
reference = numpy.fft.ifft(numpy.fft.fft(input) * quantized_H_ROM)
```

This comparison did not use `naive_out` as its numerical reference. It used the same quantized H ROM as the hardware and measured fixed-point error relative to floating-point arithmetic. It covered one frame per size, not every vector frame.

| Size | Maximum complex absolute error | SQNR |
|---|---:|---:|
| N = 16 | 0.000125428945 | 65.1287 dB |
| N = 64 | 0.000274643076 | 57.8323 dB |

Both exceeded the project's existing 40 dB first-frame cascade accuracy criterion.

## 8. Git discussion and actual commit status

We explained the sequence:

```text
Edit files -> git add -> git commit -> git push
              stage     local save    remote upload
```

`git add` selects the current contents of new or modified files for the next commit. Edits made after staging need to be staged again to enter that commit. It does not itself commit or upload anything.

The assistant did not run staging, commit, or push commands. Later inspections confirmed these local commits:

| Commit | Message | Contents |
|---|---|---|
| `9ea6144` | `core` | Added core/testbench; refactored FFT; updated three compile-command comments |
| `6869dbe` | `ifft_naive` | Added both IFFT files **and both complete-cascade files** |
| `ebf0be8` | `summary` | Added the original baseline development summary |
| `9038613` | `asap1` | Added ASAP reference vectors, stage-by-stage inverse RTL, and the Proposed I cascade |
| `cc92a09` | `asap2` | Consolidated the inverse into `ifft_asap_core.v` and updated its tests |
| `c1aef72` | `every power of two from 16 through 1024` | Extended Proposed I to seven sizes, added their regression data, and cleaned up the vectors folder |

Before this update, the working tree was clean and local `main` matched its locally recorded `origin/main` tracking ref. The implementation and vector cleanup are in `c1aef72`. This summary update is a working-tree edit.

## 9. Running simulations from PowerShell

Run from the repository root so the existing `vectors/...` paths resolve:

```powershell
cd D:\tushar\Downloads\FFT_IFFT
$cad = 'D:\tushar\Downloads\oss-cad-suite-windows-x64-20260826\oss-cad-suite'
$env:Path = "$cad\bin;$cad\lib;$env:Path"
```

### FFT

```powershell
iverilog -g2012 -s tb_fft -o sim_fft tb/tb_fft.v rtl/fft.v rtl/core.v rtl/stage.v rtl/butterfly.v rtl/cmult.v rtl/dsd.v
vvp sim_fft
```

Expected final result:

```text
PASS: 16-point FFT bit-exact on 11 frames, latency 11 measured = model
```

### Baseline IFFT

```powershell
iverilog -g2012 -s tb_ifft_naive -o sim_ifft tb/tb_ifft_naive.v rtl/ifft_naive.v rtl/reoc.v rtl/core.v rtl/stage.v rtl/butterfly.v rtl/cmult.v rtl/dsd.v
vvp sim_ifft
```

Expected final result:

```text
PASS: naive IFFT N=16, 11 model frames alone and behind REOC
```

### Complete baseline cascade

```powershell
iverilog -g2012 -s tb_cascade_naive -o sim_cascade tb/tb_cascade_naive.v rtl/cascade_naive.v rtl/fft.v rtl/hmul.v rtl/reoc.v rtl/ifft_naive.v rtl/core.v rtl/stage.v rtl/butterfly.v rtl/cmult.v rtl/dsd.v
vvp sim_cascade
```

Expected final result:

```text
PASS: naive cascade N=16, 11 frames per run, latency 21, data/labels/valid/reset checked
```

Only run `vvp` after compilation succeeds. The testbench is the simulation top: it supplies the clock, reset, stimulus, and checks. The hardware module alone does not supply those signals.

For N = 64, override the testbench's N and select matching N64 twiddle/H ROM paths. The new testbenches expose these as parameters. The simulation runner used explicit overrides for the N64 tests.

## 10. Vivado setup and issues resolved during the chat

The user's screenshots showed Vivado 2025.2 with project:

```text
C:/Users/tusha/dsp_project/dsp_project.xpr
```

### Source categories

| Files | Use |
|---|---|
| RTL `.v` files | Design Sources |
| Testbench `.v` files | Simulation Sources |
| Input/expected-output/timing vectors | Simulation data read at runtime |
| Twiddle and H ROM files | Memory initialization inputs; needed by the relevant RTL |
| Python model files | Run separately, not compiled by Vivado |
| PDFs/Markdown | Documentation |
| Board `.xdc` constraints | Future board implementation |

The screenshots showed imported copies under the Vivado project's `imports` directory. When repository files change, ensure the Vivado project uses the updated version; do not assume an imported copy automatically follows the repository.

### Relative vector paths

Current code opens paths such as `vectors/fft_in_N16.hex`. The user's simulation working directory was shown as:

```text
C:/Users/tusha/dsp_project/dsp_project.sim/sim_1/behav/xsim/
```

The manual-copy setup discussed in the chat places the entire vectors folder at:

```text
C:/Users/tusha/dsp_project/dsp_project.sim/sim_1/behav/xsim/vectors/
```

Adding individual data files to the Sources window does not by itself establish that exact subfolder layout. For this setup, retain the `vectors` directory name.

The first instructions omitted an important cleanup detail, which was corrected: Vivado generally reuses the simulation run location but may clean its contents. Disable **Clean Up Simulation Files**, or launch with:

```tcl
launch_simulation -mode behavioral -noclean_dir
```

Resetting/cleaning a simulation may still require recopying the folder. Refresh copied vectors after regenerating them. Keep the originals in the repository. This is a manual simulation setup; synthesis ROM-path handling and an automated staging flow have not been implemented.

### Choosing the active test

In Simulation Sources, right-click the desired testbench and select **Set as Top**. Opening an RTL file in the editor does not change the simulation top.

- FFT: `tb_fft`
- IFFT: `tb_ifft_naive`
- Complete baseline: `tb_cascade_naive`
- Proposed I: `tb_cascade_asap` at N = 16 or `tb_cascade_asap_<N>` for the other six supported sizes

### Pausing at 1000 ns

The initial Vivado FFT launch ran only 1000 ns. The FFT test needed approximately 1220 ns to reach its final checks, so the absence of a PASS message at 1000 ns did not indicate failure.

Continue a paused test once with:

```tcl
run -all
```

The screenshot subsequently showed 88/88 FFT pairs matching, zero valid mismatches, measured latency 11, PASS, and `$finish` at 1220 ns. This is direct evidence of the N16 FFT test passing in Vivado.

The baseline cascade test finishes at approximately 3770 ns for N16 and 14810 ns for N64 with the current testbench. Simulation duration includes multiple frames and reset tests; it is not the processing latency of one frame.

### Running again after `$finish`

After the FFT printed PASS and `$finish`, another run command resumed time advancement. The clock process (`always #5 clk = ~clk`) continues scheduling events while the completed checking process has no further stop to execute. The user was instructed to cancel that extra run.

Stop after the test prints its final PASS and `$finish`. To rerun a completed test, restart or relaunch intentionally rather than continuing beyond its finish point.

### Waveform warnings and display

The orange warnings said the large `vin`, `vout`, and `cap` arrays exceeded the waveform display bit limit. They concerned visualization, not the testbench's ability to use those arrays.

The waveform view was also extremely zoomed in near 1000 ns. Zoom Fit was suggested to view the recorded interval. Useful signals include clock, reset, valid signals, input/output lanes, and labels.

Official references consulted for the Vivado guidance:

- [AMD UG900: Working with Simulation Sets](https://docs.amd.com/r/2023.2-English/ug900-vivado-logic-simulation/Working-with-Simulation-Sets)
- [AMD UG900: Run Menu](https://docs.amd.com/r/en-US/ug900-vivado-logic-simulation/Run-Menu)
- [AMD UG835: launch_simulation](https://docs.amd.com/r/en-US/ug835-vivado-tcl-commands/launch_simulation)
- [AMD UG900: Preserving simulator settings and cleanup behavior](https://docs.amd.com/r/2024.1-English/ug900-vivado-logic-simulation/Using-the-Saved-Simulator-User-Interface-Settings)

## 11. Proposed I implementation

Proposed I removes the baseline's pair reorder stage by changing when each inverse butterfly fires. The filtered FFT output already contains pairs of bins separated by N/2. The inverse can process each incoming pair immediately by visiting its butterfly labels in bit-reversed order. In the 16-point case, the FFT and H multiplier produce their first pair on cycle 11. The first inverse stage uses twiddle indices `0, 4, 2, 6, 1, 5, 3, 7` on successive clocks. After each interstage delay, the next stage adjusts its slot before reversing the bits and computing its own twiddle index.

| 16-point inverse stage | First cycle | Delay to the next stage |
|---|---:|---:|
| A | 11 | 1 clock |
| B | 12 | 2 clocks |
| C | 14 | 4 clocks |
| D | 18 | Final output |

The forward FFT still scales by 1/N. The inverse uses conjugate twiddles and no stage scaling. The output wrapper clamps each real and imaginary component to signed Q1.15. Output pair `j` carries `y[j]` and `y[j+N/2]`. The filter's coefficient scale still applies to the result. [Numeric conventions](D:/tushar/Downloads/FFT_IFFT/docs/conventions.md)

1. **Prepare the reference.** The fixed-point model gained an ASAP output file for all 11 test frames and intermediate snapshots for debugging the inverse. The timing reference comes from the model's dependency schedule. [Fixed-point model](D:/tushar/Downloads/FFT_IFFT/model/fft_fixed.py)
2. **Build up the inverse one stage at a time.** Commit `9038613` added the stage A through E development modules, the completed inverse for 16 and 64 points, and the Proposed I cascade. Partial-path tests compared the staged outputs against the scheduled reference.
3. **Consolidate the working inverse.** Commit `cc92a09` removed the intermediate stage RTL wrappers. The generated inverse core now creates `log2(N)` stages and delays of `1, 2, ..., N/4`. The old partial-path testbenches use the consolidated core's internal signals for diagnosis. The top-level inverse wrapper handles output saturation. The forward `core.v` uses a different schedule and is still shared by the FFT and the baseline inverse. [ASAP core](D:/tushar/Downloads/FFT_IFFT/rtl/ifft_asap_core.v) · [ASAP inverse wrapper](D:/tushar/Downloads/FFT_IFFT/rtl/ifft_asap.v) · [Shared forward/baseline core](D:/tushar/Downloads/FFT_IFFT/rtl/core.v)

## 12. Transform-size extension and vector cleanup

We verified 256 points first, followed by 1024 and then 128. The 128-point test covered the first odd stage count. Finally, 32 and 512 filled the gaps. The core now checks for a power of two from 16 through 1024. Default twiddle selection is shared by the forward and inverse stages, and the cascade selects the matching H ROM. Explicit file overrides remain available. `N` is a build-time parameter. [Stage ROM selection](D:/tushar/Downloads/FFT_IFFT/rtl/stage.v) · [Cascade parameters](D:/tushar/Downloads/FFT_IFFT/rtl/cascade_asap.v)

| N | First valid output cycle | Bit-exact output pairs across 11 frames |
|---:|---:|---:|
| 16 | 18 | 88 |
| 32 | 38 | 176 |
| 64 | 78 | 352 |
| 128 | 158 | 704 |
| 256 | 318 | 1,408 |
| 512 | 638 | 2,816 |
| 1024 | 1278 | 5,632 |

Vivado behavioral simulations matched all **11,176 pairs** against the fixed-point model in output order. All seven sizes passed the cycle-by-cycle valid check, reset during an active stream, and output saturation checks for six DC frames on both lanes. Separate simulations confirmed that the core rejects N = 8, 24, and 2048. The measured cycle values follow `5N/4 - 2`, with the first input pair counted as cycle 0. The first filtered FFT pair arrives at `3N/4 - 1`, and the inverse interstage delays add `N/2 - 1`. [Cascade testbench](D:/tushar/Downloads/FFT_IFFT/tb/tb_cascade_asap.v)

The cleanup removed **29 per-stage snapshots** and **two first-frame output files**. The first-frame output files matched the first frame of the corresponding full `asap_out` files. The 43 retained files include coefficient ROMs and the input, timing, and output references used by the current tests. A model run for every supported size reproduced the retained references. Opt-in generation reproduced all 29 stage snapshots with identical contents.

Run `python model/fft_fixed.py 16 --stage-vectors` before a 16-point low-level test that reads stage snapshots. Use `64` for the corresponding 64-point tests. Git ignores these generated fixtures. Vivado passed the 16-point cascade test after cleanup and all 105 butterfly checks after regeneration. The butterfly bench also correctly reported missing fixtures. [Fixture instructions](D:/tushar/Downloads/FFT_IFFT/docs/conventions.md) · [Butterfly testbench](D:/tushar/Downloads/FFT_IFFT/tb/tb_butterfly.v)

## 13. Plan for live vectors and TFT output

The cascade reads samples from its input ports. The simulation testbench supplies those samples from files. Live samples would reach the same ports through the ZedBoard's input buffer.

```text
Python -> USB-UART -> Zynq processing system -> programmable logic input buffer
                                                   |
                                            feed cascade_asap
                                                   |
                                             output buffer
                                           /               \
                                 Python verification    TFT + buttons
```

The onboard USB-UART connects to the Zynq processing system. The live-input design would add firmware and an interface such as an AXI-mapped buffer between the processor and programmable logic. Python would send N complex samples in normal index order, using signed Q1.15 for each component. The wrapper would buffer the whole frame and then feed it in the FFT's required lane order at two samples per clock. For N = 16, the first pair is `(x[0], x[4])`, and the wrapper sends eight consecutive valid pairs starting on cycle 0 after reset. [ZedBoard hardware guide, §2.3.2](https://digilent.com/reference/_media/zedboard/zedboard_ug.pdf) · [Input lane order](D:/tushar/Downloads/FFT_IFFT/docs/conventions.md)

On `out_valid`, the wrapper would store output pair `j` at indices `j` and `j+N/2`. The first live-vector milestone is to return a complete frame to Python and compare it against the fixed-point model using the same H ROM. The TFT can then read the buffer, show the sample number and its complex value in `a + jb` form, and let two push buttons step forward or backward. A continuous source such as an ADC would require buffering sized for the incoming sample rate.

## 14. Verification limits and inherited issues

- Passing simulation covers the tested sizes, stimuli, and streaming protocol. It does not establish FPGA timing closure, resource utilization, or maximum clock frequency.
- Arbitrary stalls and partial-frame validity are unsupported.
- This baseline REOC is a tapped delay-chain implementation. Its resource use should not be equated to the paper's compact reorder implementation without a separate comparison.
- The independent NumPy comparison described in Section 7 covered one baseline frame at each of its two tested sizes. Proposed I's all-frame RTL checks use the bit-exact fixed-point model.
- The earlier audit identified an extreme full-width SHIFT=1 butterfly rounding case: a=65535, b=-65536 gives a rounded difference of 65536, which should saturate to 65535 but wraps in the current implementation. That pre-existing primitive issue was not changed in this sequence. Existing passing regressions are not evidence that this corner case has been fixed.
- An H ROM that fits Q1.15 does not by itself guarantee absence of internal clipping for every possible filter/input.
- Full-cascade synthesis, timing closure, resource measurements, and an on-board test remain pending. Proposed II interleaving is also pending.

## 15. Exact continuation point

The next repository task is a **16-point board self-test wrapper** around `cascade_asap`. It is the planned first hardware test before adding live communications and TFT navigation.

1. Use the first eight rows of `fft_in_N16.hex` as the stored stimulus and the first eight rows of `asap_out_N16.hex` as the expected result. Include the 16-point twiddle and H ROMs in the hardware build. [Input vector](D:/tushar/Downloads/FFT_IFFT/vectors/fft_in_N16.hex) · [Expected output](D:/tushar/Downloads/FFT_IFFT/vectors/asap_out_N16.hex)
2. On a synchronized start-button event, reset the cascade, send the frame at one pair per clock, and check the result. Require the first valid output on cycle 18 and all eight pairs in order before latching PASS on an LED. Verify the wrapper in behavioral simulation.
3. Add the ZedBoard clock, button, and LED constraints, synthesize and implement the design, check timing, and program the bitstream over JTAG. Use Vivado's Integrated Logic Analyzer if internal timing or data needs inspection. [Vivado programming and debugging guide](https://docs.amd.com/r/2025.2-English/ug908-vivado-programming-debugging)

## 16. Local verification artifacts

Generated executables, temporary comparison benches, captures, and logs were stored outside the repository under:

```text
C:\Users\tusha\.codex\visualizations\2026\11\14\01a1dbbf-4ff8-7392-b24d-de8e22b70309\
```

Relevant subfolders:

- `core_step_checks/`: initial standalone core and regression results.
- `fft_refactor_checks/`: refactor regression and direct before/after comparisons.
- `ifft_wrapper_checks/`: IFFT and established regression results.
- `cascade_naive_checks/`: full-cascade logs, actual output captures, NumPy comparison JSON, and regression log.

These local artifacts are not part of the Git repository. The permanent testbenches and existing vector files are available in the repository to reproduce the core simulation checks.
