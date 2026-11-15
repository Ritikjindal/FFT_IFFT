# Development chat summary: shared core through baseline cascade

**Prepared:** 16 November 2026  
**Repository:** `D:\tushar\Downloads\FFT_IFFT`  
**Implementation checkpoint:** `6869dbe` (`ifft_naive`)  
**Scope:** From the point where we started modifying the repository, through the completed baseline FFT-IFFT cascade and Vivado simulation guidance.

## 1. Current result

The complete baseline cascade is implemented:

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

The user's Vivado screenshots independently confirmed that the N = 16 **FFT test** passed in Vivado 2025.2. A Vivado PASS result for the IFFT or complete cascade had not yet been shown in the chat when this summary was written.

The ASAP architecture, complete-design synthesis, and FPGA board integration remain future work.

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

**Updated status:** The working tree was clean immediately before this summary was created. Earlier chat statements that the IFFT/cascade files were uncommitted were correct at that time but are now superseded. Remote push status was not checked.

This summary itself is a new documentation file and has not been committed by the assistant.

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

## 11. Future FPGA input/output plan discussed

This was a proposed board-level approach, not an implemented subsystem or a selected board:

```text
Laptop Python -> USB/UART -> FPGA input buffer -> input controller
                                                    |
                                                 cascade
                                                    |
Laptop results/plots <- USB/UART <- FPGA output buffer
```

The buffer is necessary because serial communication is much slower than the two-complex-samples-per-clock processing interface. Load complete frames first, then replay them at the FPGA clock rate with the required input order and reset alignment.

Output capture uses `out_valid`. Python can reconstruct sample order, convert fixed-point values, account for H scaling, compare with the model, and plot results. The processing latency must be measured inside the FPGA separately from communication time.

For suitable AMD/Xilinx hardware, ILA over JTAG was discussed for internal-signal debugging. Board choice, communication implementation, buffers, controller, constraints, and measured hardware results are still pending.

## 12. Verification limits and inherited issues

- Passing simulation covers the tested sizes, stimuli, and streaming protocol. It does not establish FPGA timing closure, resource utilization, or maximum clock frequency.
- Arbitrary stalls and partial-frame validity are unsupported.
- This baseline REOC is a tapped delay-chain implementation. Its resource use should not be equated to the paper's compact reorder implementation without a separate comparison.
- The mathematical reference comparison above covered the first random frame at each size and the quantized H ROM used by the RTL.
- The earlier audit identified an extreme full-width SHIFT=1 butterfly rounding case: a=65535, b=-65536 gives a rounded difference of 65536, which should saturate to 65535 but wraps in the current implementation. That pre-existing primitive issue was not changed in this sequence. Existing passing regressions are not evidence that this corner case has been fixed.
- An H ROM that fits Q1.15 does not by itself guarantee absence of internal clipping for every possible filter/input.
- No full-cascade synthesis or on-board test was performed in this sequence.

## 13. Exact continuation point

The baseline implementation and Icarus verification checkpoint is complete. The immediate user-side checkpoint is to run `tb_cascade_naive` in Vivado and confirm the expected PASS result.

The next development task is **ASAP reference-vector preparation**:

1. Extend [model/fft_fixed.py](D:/tushar/Downloads/FFT_IFFT/model/fft_fixed.py) to emit an ASAP output file for every existing frame, preserving the current stimuli and random sequence.
2. The current `cascade_out` file contains only the first frame in ASAP order. It is insufficient for the intended all-frame RTL regression.
3. Preserve the verified baseline vectors and behavior.
4. Derive ASAP stage labels, twiddle indices, and DSD controls from the existing schedule/graph.
5. Implement and verify `ifft_asap.v`, then `cascade_asap.v` and their testbenches.

For N16, the existing model predicts ASAP stage starts 11, 12, 14, 18, with interstage DSD sizes 1, 2, 4. The first final output is expected at cycle 18. These are model targets, not measured ASAP RTL results: ASAP RTL has not yet been written.

The existing `core.v` implements the forward/baseline stage arrangement. The proposed ASAP inverse uses different scheduling and should not be assumed to work merely by changing its SHIFT/INV parameters.

After both cascades pass, compare latency and synthesized resources, then plan board integration. The interleaved Proposed II architecture and optional optimizations remain later work.

## 14. Local verification artifacts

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
