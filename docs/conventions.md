# Project conventions

Both the Python model and the Verilog follow these rules exactly. If either
side needs to change one, change it here first, then in both places.

Status: DRAFT. Ritik and Tushar to confirm on the day-1 call.

## Numbers

- Every real value is a 16-bit signed two's-complement number in Q1.15:
  1 sign bit, 15 fraction bits. Value = integer / 32768. Range [-1, +0.99997].
- A complex value is two of these, re and im, kept as separate signals.
- Test inputs x[n] have |re| and |im| no larger than 0.5. This leaves headroom
  so the twiddle multiply can't overflow (rotating a value can grow one
  component by up to sqrt(2)).
- On overflow, saturate to +32767 or -32768. Never wrap.

## Butterfly (DIF), in this exact order

1. s = a + b, d = a - b        (17-bit intermediate, no rounding yet)
2. top    = round_shift1(s)    (back to 16 bits)
3. bottom = round_shift1(d)
4. if the twiddle index k is not 0: bottom = cmult(bottom, W^k)
   if k is 0: skip the multiply, bottom passes straight through

round_shift1(v) = (v + 1) >>> 1   (arithmetic shift, round half up)

Every stage shifts by 1, in both the FFT and the IFFT. So for N = 16:
- FFT output = X / 16
- IFFT output = true IFFT of its input (the shifts are the 1/N)
- Whole cascade output = y / 16, times the H scale below

## Complex multiply

- Twiddle W^k = cos(2*pi*k/N) - j*sin(2*pi*k/N), stored as
  round(32767 * cos) and round(32767 * sin) in Q1.15.
- IFFT uses the conjugate: W^-k (flip the sign of the imaginary part).
- Product: four 16x16 multiplies give 32-bit Q2.30 values. Add or subtract
  them, then convert back with (p + 2^14) >>> 15 and saturate to 16 bits.
- 4-multiplier form for now (pr = ar*wr - ai*wi, pi = ar*wi + ai*wr).
  The 3-multiplier trick can come later if DSP slices get tight.

## H (the filter spectrum)

- H = FFT(h), scaled by 2^-sH so every |re| and |im| is below 1.
- The script that writes the H ROM picks sH and prints it.
- Cascade output scale = 2^-sH / N. The model applies the same scale.

## Hardware interface (every block with a 2-lane stream)

    clk, rst                          rst is synchronous, active high
    in_valid                          1 when the input lanes hold data
    in_top_re,  in_top_im             16-bit signed
    in_bot_re,  in_bot_im             16-bit signed
    out_valid
    out_top_re, out_top_im, out_bot_re, out_bot_im

## Test vector files

- Location: vectors/
- Name: <block>_<in|out>_N<size>.hex, e.g. stageA_in_N16.hex
- One line per clock cycle, four 4-digit hex fields separated by a space:
      top_re top_im bot_re bot_im
  Example: 1000 0000 f000 0000   (top = 0.125, bottom = -0.125)
- The testbench reads with $readmemh and compares out lines exactly.

## Input order into the FFT (2 samples per cycle)

    cycle:   0    1    2    3    4    5    6    7
    top:     x0   x1   x2   x3   x8   x9   x10  x11
    bottom:  x4   x5   x6   x7   x12  x13  x14  x15

The 4-DSD in front turns this into (x_i, x_i+8) pairs for stage A.

## Repo

- One branch: main. git pull before you start, git push when you stop.
- Put a one-line status at the top of README.md when you stop.