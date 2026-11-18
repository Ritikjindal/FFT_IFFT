# Proposed II: the two-channel interleaved cascade

Status (Nov 18, 2026): model, RTL and testbench done. Both the Proposed II design and the naive interleaved baseline are bit-exact against the model at every N from 16 to 1024 (Icarus 12). Not synthesized yet.

This covers Section 3 of the paper (Eqs. 4 to 6, Figs. 4 and 5).

## What it does

Two independent signals, x and y, share one cascade. Each one arrives at one sample per clock: x on the top lane, y on the bottom lane. Both results leave the same way, one sample of each per clock. The hardware is the single-channel 2-parallel cascade with one DSD of N/2 delays added at each end.

```
            channel                    interleaved FFT                                ASAP IFFT                  channel
          interleaving                 (core.v, unchanged)                      (ifft_asap_core, unchanged)    de-interleaving
         ┌───────────┐   ┌──────────────────────────────────────────┐       ┌──────────────────────────────┐   ┌───────────┐
x_n ────►│           │──►│ BF A ─ DSD N/4 ─ BF B ─ ... ─ DSD 1 ─ BF D│──►×H─►│ BF A ─ DSD 1 ─ ... ─ DSD N/4 │──►│           │────► x result
y_n ────►│  DSD N/2  │──►│                                           │──►×H─►│                  ─ BF D      │──►│  DSD N/2  │────► y result
         └───────────┘   └──────────────────────────────────────────┘       └──────────────────────────────┘   └───────────┘
              swap = second half of each N-cycle period                                swap = a Y frame is passing
```

The naive baseline (Fig. 5, middle) puts `reoc.v` after the H multiply and uses `ifft_naive.v` (the FFT-style IFFT) in place of the ASAP IFFT.

## Why nothing else had to change

After the front DSD, the FFT just sees whole N/2-pair frames back to back: an X frame, then a Y frame, then the next X frame. That's exactly what `core.v` already handles in the single-channel cascade. The stage labels, twiddles, H lookup, REOC and both IFFTs depend only on the pair's position inside its frame, never on which signal it came from. So `core.v`, `hmul.v`, `reoc.v`, `ifft_naive.v` and `ifft_asap.v` are reused untouched, and both channels share one H ROM.

How the front DSD pairs things up, N = 16 (the DSD crosses during cycles 8 to 15 of every 16):

```
cycle         0 .. 7            8 .. 15                 16 .. 23                 24 .. 31
lanes in      x0..x7, y0..y7    x8..x15, y8..y15         next x0..x7, y0..y7      next x8..x15, ...
stage A gets  (previous frame)  (x0,x8) .. (x7,x15)      (y0,y8) .. (y7,y15)      next (x0,x8) ...
                                └──── X frame ─────┘     └──── Y frame ─────┘
```

The output DSD does the reverse. The IFFT gives (y_j, y_j+8) pairs, X frame then Y frame. The DSD holds the X frame back N/2 cycles so that x_j leaves the top lane on the same clock as y_j leaves the bottom lane.

## Files

| File | What it is |
|---|---|
| `model/fft_interleaved.py` | Schedule from data dependencies (both channels sharing one butterfly per stage), bit-exact data, vectors and timing file. Reads `vectors/h_rom_N<N>.hex`, so run `fft_fixed.py` first |
| `rtl/fft_il.v` | Channel-interleaving DSD + `core.v`. Gives `out_phase`, the pair's position in the N-cycle X/Y period |
| `rtl/cascade_il_asap.v` | Proposed II: `fft_il` → `hmul` → `ifft_asap` → de-interleaving DSD |
| `rtl/cascade_il_naive.v` | Baseline: `fft_il` → `hmul` → `reoc` → `ifft_naive` → de-interleaving DSD |
| `tb/tb_cascade_il.v` | Checks three streams on every clock (FFT output, IFFT output, port) against the model, plus a reset in the middle of a stream |
| `vectors/il_*_N<N>.hex` | `il_in`, `il_fft_out`, `il_asap_ifft`, `il_naive_ifft`, `il_asap_out`, `il_naive_out`, `il_timing` |

The test data uses the same 11 frames as the single-channel vectors. Channel X gets frame f and channel Y gets frame f+1, so every frame pair carries two different signals. If a lane gets swapped, the test fails.

## How to run

From the repo root:

```
python3 model/fft_fixed.py 16
python3 model/fft_interleaved.py 16
iverilog -g2012 -s tb_cascade_il -o sim_il tb/tb_cascade_il.v rtl/cascade_il_asap.v \
  rtl/cascade_il_naive.v rtl/fft_il.v rtl/core.v rtl/stage.v rtl/butterfly.v rtl/cmult.v \
  rtl/dsd.v rtl/hmul.v rtl/reoc.v rtl/ifft_naive.v rtl/ifft_asap.v rtl/ifft_asap_core.v
vvp sim_il
```

For the baseline add `-Ptb_cascade_il.ASAP=0`. For another size add `-Ptb_cascade_il.N=256` (after running both models for that N).

## How it was checked

- The model's schedule reproduces all three panels of Fig. 4 (FFT, traditional IFFT, optimized IFFT), every butterfly, both channels. It's computed from the data dependencies, and the paper's numbers are only compared against.
- Every interleaved frame equals the single-channel vector of the same signal (FFT output, ASAP output, naive output). Those single-channel vectors are the ones the existing cascades already pass.
- The Proposed II port output equals the circular convolution with H on both lanes (65 dB SQNR), so the lane assignment and natural output order are right.
- RTL: 14 runs (2 designs × 7 sizes), every line of all three streams bit-exact, each valid rising exactly on the model's cycle.
- Negative tests at N = 16, each caught at the expected place: flipped de-interleave swap, flipped interleave swap, one bit changed in frame 7 of the expected output, timing file off by one, X and Y lanes swapped at the input.
- The existing single-channel cascades still pass. No existing file was changed.

## Results (RTL-measured, cycle 0 = the cycle x_0 and y_0 enter)

| N | FFT first out | Proposed II IFFT out | Proposed II port | naive IFFT out | naive port | cycles saved |
|---|---|---|---|---|---|---|
| 16 | 15 | 22 | 30 | 25 | 33 | 3 |
| 32 | 31 | 46 | 62 | 55 | 71 | 9 |
| 64 | 63 | 94 | 126 | 115 | 147 | 21 |
| 128 | 127 | 190 | 254 | 239 | 303 | 49 |
| 256 | 255 | 382 | 510 | 487 | 615 | 105 |
| 512 | 511 | 766 | 1022 | 991 | 1247 | 225 |
| 1024 | 1023 | 1534 | 2046 | 1999 | 2511 | 465 |

"IFFT out" is the first pair leaving the IFFT's last stage, the point Fig. 4 counts to. "Port" adds the de-interleaving DSD (N/2 cycles). The saving is the REOC latency C(N), exactly as in the single-channel case.

Data registers (complex words) in our RTL, counting a DSD of delay D as 2D words and a REOC line as 2 words:

| N | Proposed II | naive (ours) | saved |
|---|---|---|---|
| 16 | 60 | 72 | 12 |
| 64 | 252 | 336 | 84 |
| 256 | 1020 | 1440 | 420 |
| 1024 | 4092 | 5952 | 1860 |

Proposed II = 4N − 4 words, which matches Table 1. The naive count depends on how the REOC is built. Ours is a tapped delay chain, which is longer than the minimum (already noted for the single-channel report).

## Compared with the paper

- **Fig. 4:** matches our schedule exactly, all three panels.
- **Proposed II latency, Table 1:** the formula 1.5N − 2 gives our IFFT-out numbers (22 at N = 16, 1534 at N = 1024). The number printed in the table, 2046, is our **port** number at N = 1024, which includes the output de-interleaving DSD. So the table mixes the two. Formula and figure count to the IFFT output, and the printed value counts to the de-interleaved port (2N − 2).
- **Baseline [19], 2N − 3:** that gives 29 at N = 16, but Fig. 4(b) (and our RTL) gives 25 at the IFFT output and 33 at the port. At N = 1024 the formula gives 2045, against our 1999 and 2511. It's the same story as the single-channel baseline: the paper's formula doesn't follow the real REOC latency.
- **Savings claim (N/2 cycles):** we measure C(N) cycles (465 at N = 1024, against the paper's 512).
- **"Two more DSD units" in the baseline:** the text says the naive version needs DSDs to de-interleave and re-interleave around the H multiply. Fig. 5 doesn't draw them, and they aren't needed here, because the FFT already gives whole channel frames and H depends only on the bin. Our baseline follows Fig. 5. If those two DSDs were added, the baseline would get slower and bigger, so leaving them out can only make Proposed II's measured advantage smaller, never bigger.

## Not done yet

- Synthesis. Expect the same long combinational path as the single-channel ASAP cascade (see the board notes): the interleaving DSD's bottom lane is a straight wire, just like the single-channel pre-DSD.
- A testbench where the two channels use different H. The paper uses one H, so does this.
