# Project conventions

Both the Python model and the Verilog follow these rules exactly. If either
side needs to change one, change it here first, then in both places.

Status: v3, Nov 13.
- v2: the IFFT no longer shifts (see Scaling).
- v3: one guard bit. Values inside the cascade are 17 bits, ports stay 16 bits,
  so any 16-bit input works and the FFT can never overflow.
model/fft_fixed.py implements every rule here, so when in doubt, read that.

## Numbers

- Ports and ROMs: 16-bit signed two's complement, Q1.15.
  1 sign bit, 15 fraction bits. Value = integer / 32768. Range [-1, +0.99997].
- Inside the cascade: 17-bit signed, Q2.15. Same 15 fraction bits, one extra
  integer bit (the guard bit). Value = integer / 32768. Range [-2, +1.99997].
- A complex value is two of these, re and im, kept as separate signals.
- At the input port, a 16-bit value becomes 17 bits by sign extension:
  {x[15], x}. The value doesn't change.
- At the output port, a 17-bit value goes back to 16 bits by saturation.
- Any 16-bit input is allowed. The worst value a butterfly can make from a
  16-bit input is a rotated value of size sqrt(2) = 1.41, which fits under 2.
  So nothing inside the FFT can overflow, for any input.
- The IFFT doesn't shift, so for some filters h its values can still grow
  past 2. That's why every inside value is still saturated, never wrapped,
  and the model counts outputs clipped at the output port.
- Test vectors cover every corner: full-scale, all -32768, quiet, impulse, DC,
  alternating, random 16-bit values. The Verilog must match all of them.

## Butterfly (DIF), in this exact order

1. s = a + b, d = a - b        (18-bit intermediate, no rounding yet)
2. FFT:  top = round_shift1(s), bottom = round_shift1(d)
   IFFT: top = sat17(s),        bottom = sat17(d)      (no shift)
3. if the twiddle index k is not 0: bottom = cmult(bottom, W^k)
   if k is 0: skip the multiply, bottom passes straight through

round_shift1(v) = sat17((v + 1) >>> 1)   (arithmetic shift, round half up)
sat17 clamps to -65536 .. +65535.
In Verilog, give the butterfly a parameter SHIFT: 1 in the FFT, 0 in the IFFT,
and a parameter W for the data width (17). W = 16 must give the old behaviour.

## Scaling

- FFT: shifts every stage, so its output is X / N.
- IFFT: no shifts. Its natural growth of up to N cancels the FFT's 1/N.
- Whole cascade output = y * 2^-sH (the H scale below). No 1/N left over.
- Why: shifting in both loses 6 dB per stage. Measured with the model,
  cascade SQNR at N = 1024 is 10 dB with shifts in both, 46 dB with this rule.

## Complex multiply

- Twiddle W^k = cos(2*pi*k/N) - j*sin(2*pi*k/N), stored in 16 bits as
  wr = round(32767 * cos), wi = -round(32767 * sin)   (note the minus)
  e.g. N = 16, k = 1: wr = 7641, wi = cf05 (that's -12539).
- IFFT uses the conjugate W^-k: same wr, wi = +round(32767 * sin).
- Product: data (17 bits) times twiddle (16 bits). Four 17x16 multiplies,
  add or subtract, then (p + 2^14) >>> 15 and saturate to 17 bits.
- A 17x16 multiply still fits one Xilinx DSP48 slice (25x18), so the guard
  bit costs no extra DSPs.
- 4-multiplier form for now (pr = ar*wr - ai*wi, pi = ar*wi + ai*wr).
- The multiply by H works the same way: 17-bit data times 16-bit H.

## H (the filter spectrum)

- H = FFT(h), scaled by 2^-sH so every |re| and |im| is below 1. 16 bits.
- The script that writes the H ROM picks sH and prints it.
- Cascade output scale = 2^-sH. The model applies the same scale.
- H is stored in the FFT output order: line m holds the pair stage D_m produces.

## Hardware interface

Top level (the whole cascade), 16-bit ports:

    clk, rst                          rst is synchronous, active high
    in_valid                          1 when the input lanes hold data
    in_top_re,  in_top_im             16-bit signed
    in_bot_re,  in_bot_im             16-bit signed
    out_valid
    out_top_re, out_top_im, out_bot_re, out_bot_im     16-bit signed

Blocks inside (butterfly, DSD, stages): same names, but W = 17 bits wide.

## Test vector files

The end-to-end cascade tests use the files already in `vectors/`. Before running the
butterfly, forward core, individual FFT stage, or partial ASAP inverse tests, generate
their stage snapshots from the repository root with `python model/fft_fixed.py 16 --stage-vectors`.
Use `64` for the 64-point tests. Git ignores these reproducible snapshots.

- Location: vectors/
- Name: <block>_<in|out>_N<size>.hex, e.g. stageA_in_N16.hex
- One line per clock cycle, four hex fields separated by a space:
      top_re top_im bot_re bot_im
- Inside values (stageA_in, stageA_out, fft_out): 17 bits, 5 hex digits.
  Example: 01000 00000 1f000 00000   (top = 0.125, bottom = -0.125)
- Port and ROM values (fft_in, h_rom, twiddle, asap_out): 16 bits, 4 digits.
  Example: 1000 0000 f000 0000
- The testbench reads with $readmemh into a flat array of words,
  so line i is words 4i to 4i+3:
      reg [16:0] vec [0:4*LINES-1];          // [15:0] for 16-bit files
      initial $readmemh("vectors/stageA_in_N16.hex", vec);
      // cycle i: top_re = vec[4*i], top_im = vec[4*i+1], ...
- Files hold several test frames back to back. Run every line.
- Twiddle .mem files have two fields per line (wr wi), read the same way.
- Compare output lines exactly. One bit off is a fail.

## Input order into the FFT (2 samples per cycle)

    cycle:   0    1    2    3    4    5    6    7
    top:     x0   x1   x2   x3   x8   x9   x10  x11
    bottom:  x4   x5   x6   x7   x12  x13  x14  x15

The 4-DSD in front turns this into (x_i, x_i+8) pairs for stage A.

## Repo

- One branch: main. git pull before you start, git push when you stop.
- Put a one-line status at the top of README.md when you stop.
