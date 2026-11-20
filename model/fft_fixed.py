"""
Bit-exact fixed-point model of the FFT-IFFT cascade. Day 3 of the plan.

This computes exactly the integers the Verilog must produce, following
docs/conventions.md rule by rule. It reuses the graph and schedules from
fft_model.py, so the structure is identical to the float model.

Run:  python3 model/fft_fixed.py          (N = 16)
      python3 model/fft_fixed.py 64
      python3 model/fft_fixed.py 16 --stage-vectors   (include low-level test fixtures)

It writes these files into vectors/:
  twiddle_A_N16.mem    stage A twiddles W^0 .. W^(N/2-1), one per line: re im
  fft_in_N16.hex       full FFT input, in arrival order (2 samples per cycle)
  fft_out_N16.hex      full FFT output, in the order it leaves stage D
  h_rom_N16.hex        H, stored in the FFT output order, one pair per line
  hmul_out_N16.hex     Y = X * H, same order as fft_out (17 bits)
  reoc_out_N16.hex     (Y_j, Y_j+N/2) for j = 0 .. N/2-1: naive IFFT stage A input (17 bits)
  naive_out_N16.hex    naive IFFT output, in the order its stage D makes it (16 bits)
  asap_out_N16.hex     all frames in ASAP order: row j pairs y[j] with y[j+N/2]
  timing_N16.hex       cycle at which line 0 of fft_out, reoc_out, naive_out and
                       asap_out appears, from fft_model.schedule() (not the paper)
It also writes the board self-test ROMs fpga_{input,fft_out,asap_out,naive_out,info}_N16.mem
(every frame, one packed pair per line) for rtl/zedboard_capture_top.v.
With --stage-vectors, it also writes stage<L>_{in,out} and asap_stage<L>_out
files for the individual stage testbenches.
Every .hex line is four hex fields: top_re top_im bot_re bot_im
(two fields for the .mem file). Negative numbers are two's complement.
Width: values inside the cascade are DATA_BITS = 17 bits (5 hex digits).
Port and ROM values are 16 bits (4 hex digits): fft_in, h_rom, twiddle, naive_out, asap_out.
The stage A, FFT and naive cascade files hold all test frames back to back
(see test_frames), including every corner case. The Verilog must match every line exactly.
"""
import argparse
import math
import os
import sys
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from fft_model import butterflies, twiddle_index, bitrev, dif_transform, to_natural, cascade_schedules

MAXV, MINV = 32767, -32768                       # 16-bit limits: ports and ROMs
DATA_BITS = 17                                   # inside width: 16 + 1 guard bit
DMAX, DMIN = 2 ** (DATA_BITS - 1) - 1, -2 ** (DATA_BITS - 1)   # 65535, -65536


# ------------------------------------------------ the hardware rules
def sat16(v):
    """Clamp to a signed 16-bit range. Used at the ports and for ROM values."""
    return MAXV if v > MAXV else MINV if v < MINV else v


def sat_d(v):
    """Clamp to the inside width (DATA_BITS). Used for every value inside the cascade."""
    return DMAX if v > DMAX else DMIN if v < DMIN else v


def to_q15(f):
    """Float to Q1.15 integer."""
    return sat16(int(round(f * 32768)))


def round_shift1(v):
    """(v + 1) >>> 1: divide by 2, round half up. Python's >> on a negative
    int is an arithmetic shift, same as Verilog's >>>."""
    return sat_d((v + 1) >> 1)


def cmult_q15(ar, ai, wr, wi):
    """Complex multiply: data (ar + j ai, DATA_BITS wide) times a Q1.15 constant
    (wr + j wi, 16 bits). Each product is 17 x 16 bits. Add/sub, then
    (p + 2^14) >>> 15 to drop 15 fraction bits, and clamp to DATA_BITS."""
    pr = ar * wr - ai * wi
    pi = ar * wi + ai * wr
    return sat_d((pr + (1 << 14)) >> 15), sat_d((pi + (1 << 14)) >> 15)


def twiddle_q15(N, k, inverse=False):
    """W^k = cos(2 pi k/N) - j sin(2 pi k/N) as Q1.15 integers (wr, wi).
    FFT: wi = -round(32767 sin). IFFT uses the conjugate: wi = +round(32767 sin)."""
    wr = int(round(32767 * math.cos(2 * math.pi * k / N)))
    s = int(round(32767 * math.sin(2 * math.pi * k / N)))
    return wr, (s if inverse else -s)


# ------------------------------------------------ the fixed-point transform
def butterfly_q15(a, b, N, k, inverse=False, shift=True):
    """One DIF butterfly, in exactly the conventions.md order.
    a, b are (re, im) integer pairs. Returns (top, bottom).
    shift=True (FFT): divide by 2 with rounding. shift=False (IFFT): just saturate."""
    sr, si = a[0] + b[0], a[1] + b[1]          # DATA_BITS + 1 wide, no rounding yet
    dr, di = a[0] - b[0], a[1] - b[1]
    fix = round_shift1 if shift else sat_d
    top = (fix(sr), fix(si))
    bot = (fix(dr), fix(di))
    if k != 0:                                 # k = 0 means W = 1: skip the multiply
        wr, wi = twiddle_q15(N, k, inverse)
        bot = cmult_q15(bot[0], bot[1], wr, wi)
    return top, bot


def dif_fixed(v, inverse=False, shift=True):
    """Run integer data through the DIF graph. v is a list of (re, im) by position.
    Returns (output by position, list of per-stage (inputs, outputs) per butterfly)."""
    N = len(v)
    v = list(v)
    trace = []
    for s, stage in enumerate(butterflies(N)):
        out = list(v)
        ins, outs = [], []
        for a, b in stage:
            k = twiddle_index(N, s, a)
            top, bot = butterfly_q15(v[a], v[b], N, k, inverse, shift)
            out[a], out[b] = top, bot
            ins.append((v[a], v[b])); outs.append((top, bot))
        trace.append((ins, outs))
        v = out
    return v, trace


# ------------------------------------------------ file writing
def h16(v):
    """16-bit value as 4 hex digits (ports and ROMs)."""
    return format(v & 0xFFFF, "04x")


def hd(v):
    """Inside value as DATA_BITS-wide hex: 5 digits for 17 bits."""
    return format(v & ((1 << DATA_BITS) - 1), f"0{(DATA_BITS + 3) // 4}x")


def write_pairs(path, pairs, fmt=hd):
    """One line per cycle: top_re top_im bot_re bot_im.
    fmt=hd for inside values (default), fmt=h16 for port and ROM values."""
    with open(path, "w") as f:
        for top, bot in pairs:
            f.write(f"{fmt(top[0])} {fmt(top[1])} {fmt(bot[0])} {fmt(bot[1])}\n")


def write_twiddles(path, N, ks, inverse=False):
    with open(path, "w") as f:
        for k in ks:
            wr, wi = twiddle_q15(N, k, inverse)
            f.write(f"{h16(wr)} {h16(wi)}\n")


# ------------------------------------------------ helpers for the checks
def to_complex(v):
    return np.array([complex(r, i) for r, i in v]) / 32768.0


def sqnr_db(ref, test):
    err = np.sum(np.abs(ref - test) ** 2)
    return float("inf") if err == 0 else 10 * np.log10(np.sum(np.abs(ref) ** 2) / err)


def check(name, ok):
    print(f"  {'PASS' if ok else 'FAIL'}  {name}")
    return ok



# ------------------------------------------------ test inputs
def test_frames(N, rng):
    """List of (name, samples, min_db). min_db is the accuracy the frame must reach.
    None means the frame is meant to overflow: it only tests that saturation matches.
    Quiet inputs get a lower pass mark: 20 dB quieter means about 20 dB less SQNR,
    because rounding noise stays the same size while the signal shrinks."""
    q = lambda c: (to_q15(c.real), to_q15(c.imag))
    M, m = MAXV, MINV
    n = np.arange(N)
    def disk(r):                             # random points inside a circle of radius r
        return r * np.sqrt(rng.uniform(0, 1, N)) * np.exp(2j * np.pi * rng.uniform(0, 1, N))
    return [
        ("random, |x| <= 1",          [q(c) for c in disk(0.999)], 45),
        ("random, |x| <= 0.1",        [q(c) for c in disk(0.1)], 25),
        ("real full scale -1..+1",    [(to_q15(r), 0) for r in rng.uniform(-1, 1, N)], 45),
        ("impulse, max",              [(M, 0)] + [(0, 0)] * (N - 1), 45),
        ("DC, max real",              [(M, 0)] * N, 45),
        ("alternating +max/-max",     [(M, 0) if i % 2 == 0 else (m, 0) for i in range(N)], 45),
        ("full-scale tone, bin 1",    [q(0.999 * np.exp(2j * np.pi * n_ / N)) for n_ in n], 45),
        ("all zeros",                 [(0, 0)] * N, 45),
        # These two overflowed with 16 bits inside. With the guard bit they must not.
        ("square corners, |x| = 1.41", [q(c) for c in rng.choice([1, -1], N) * 0.999 + 1j * rng.choice([1, -1], N) * 0.999], 45),
        ("all -32768 - 32768j",        [(m, m)] * N, 45),
        ("random, any 16-bit value",   [(int(r), int(i)) for r, i in rng.integers(MINV, MAXV + 1, (N, 2))], 45),
    ]

# ------------------------------------------------ main
def main(N=16, stage_vectors=False, *, unity_filter=False, output_dir=None):
    n = int(math.log2(N))
    half = N // 2
    default_dir = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "vectors")
    out_dir = os.path.realpath(output_dir if output_dir is not None else default_dir)
    if unity_filter and os.path.normcase(out_dir) == os.path.normcase(os.path.realpath(default_dir)):
        raise ValueError("Unity-filter vectors require a separate output directory.")
    os.makedirs(out_dir, exist_ok=True)
    P = lambda name: os.path.join(out_dir, f"{name}_N{N}.{ 'mem' if name.startswith('twiddle') else 'hex'}")
    rng = np.random.default_rng(7)
    allok = True

    # ---- 1. test inputs: several frames, from gentle to nasty
    frames = test_frames(N, rng)
    print(f"Fixed-point FFT, N = {N}, {len(frames)} test frames")

    # ---- 2. FFT on every frame
    n_stages = int(math.log2(N))
    letters = "ABCDEFGHIJ"[:n_stages]              # A, B, C, D for N = 16
    saved_stages = letters if stage_vectors else ""
    stage_in  = {L: [] for L in saved_stages}
    stage_out = {L: [] for L in saved_stages}
    fft_in, fft_out = [], []
    last = butterflies(N)[-1]                # stage D fires in label order 0..N/2-1
    for name, xq, min_db in frames:
        Xpos, trace = dif_fixed(xq)
        # largest value anywhere inside the FFT, as a fraction of the 17-bit limit
        peak = max(abs(c) for _, outs_s in trace for pair in outs_s for z in pair for c in z)
        allok &= check(f"{name:28s} biggest value inside: {peak / 32768:.2f} (limit 2.0)", peak < DMAX)
        if min_db is not None:               # |x| <= 1: must be accurate, not just bit-exact
            ref = to_natural(dif_transform(to_complex(xq))) / N   # hardware output is X / N
            snr = sqnr_db(ref, to_natural(to_complex(Xpos)))
            allok &= check(f"{name:28s} fixed vs float: {snr:6.1f} dB (need {min_db})", snr > min_db)
        else:
            print(f"  ----  {name:28s} out of range on purpose, only tests saturation")
        for s, L in enumerate(saved_stages):       # trace[s] = (inputs, outputs) of stage s
            ins, outs = trace[s]
            stage_in[L] += ins; stage_out[L] += outs
        for c in range(half):                # conventions.md input order
            top = c if c < N // 4 else c + N // 4
            fft_in.append((xq[top], xq[top + N // 4]))
        fft_out += [(Xpos[a], Xpos[b]) for a, b in last]
    for L in saved_stages:
        write_pairs(P(f"stage{L}_in"), stage_in[L])
        write_pairs(P(f"stage{L}_out"), stage_out[L])
    write_twiddles(P("twiddle_A"), N, range(half))
    write_pairs(P("fft_in"), fft_in, fmt=h16)          # the input port is 16 bits
    write_pairs(P("fft_out"), fft_out)

    # the cascade check below uses the first random frame
    xq = frames[0][1]
    Xpos, _ = dif_fixed(xq)

    # ---- 3. Multiply by H, stored in FFT output order.
    if unity_filter:
        Hs = np.full(N, MAXV / (1 << 15), dtype=complex)
        print("\nUnity filter: all bins use 0x7fff + j0 (closest Q15 value to 1)")
    else:
        M = 7
        h = rng.uniform(-1, 1, M)
        H = np.fft.fft(np.pad(h, (0, N - M)))
        sH = max(0, math.ceil(math.log2(np.max(np.abs(np.concatenate([H.real, H.imag]))) + 1e-12)) + 1)
        Hs = H / 2 ** sH
        print(f"\nH scaled by 2^-{sH}")
    Hq = {k: (to_q15(Hs[k].real), to_q15(Hs[k].imag)) for k in range(N)}
    write_pairs(P("h_rom"), [(Hq[bitrev(a, n)], Hq[bitrev(b, n)]) for a, b in last], fmt=h16)
    Ypos = [cmult_q15(*Xpos[p], *Hq[bitrev(p, n)]) for p in range(N)]

    # ---- 4. IFFT. It takes Y in natural order (Y_i, Y_{i+N/2}), same graph, conjugate twiddles.
    # No shifts in the IFFT: the FFT's shifts already divided by N, so the IFFT's growth
    # brings the signal back to full scale. (Shifting in both loses 6 dB per stage.)
    Ynat = [Ypos[bitrev(k, n)] for k in range(N)]
    yinside, _ = dif_fixed(Ynat, inverse=True, shift=False)
    ypos = [(sat16(r), sat16(i)) for r, i in yinside]      # output port: back to 16 bits
    yfix = to_natural(to_complex(ypos))
    # Floating-point reference with the same scaled filter response.
    yref = np.fft.ifft(np.fft.fft(to_complex(xq)) * Hs)
    snr2 = sqnr_db(yref, yfix)
    allok &= check(f"fixed cascade vs floating-point reference: {snr2:.1f} dB", snr2 > 40)
    nsat = sum(1 for p, q in zip(yinside, ypos) for c, d in zip(p, q) if c != d)
    allok &= check(f"no outputs clipped at the 16-bit port ({nsat} found)", nsat == 0)

    # ---- 4b. cascade vectors, every frame back to back
    # One file per block boundary, so a failing testbench points at one block.
    fft_t, naive_t, asap_t = cascade_schedules(N)
    # The scheduler indexes butterflies by label. Sort by firing cycle for the port stream.
    run = sorted(range(half), key=lambda label: asap_t[-1][label])
    # Each trace is indexed by butterfly label. Emit the implemented stages
    # in firing order, preserving the full internal width on every boundary.
    stage_orders = [sorted(range(half), key=times.__getitem__) for times in asap_t[:5]]
    inverse_stage_files = [f"asap_stage{letter}_out" for letter in saved_stages[:len(stage_orders)]]
    inverse_stage_rows = [[] for _ in inverse_stage_files]
    hmul_out, reoc_out, naive_out, asap_out = [], [], [], []
    for _, xf, _ in frames:
        Xf, _ = dif_fixed(xf)
        Yf = [cmult_q15(*Xf[p], *Hq[bitrev(p, n)]) for p in range(N)]
        hmul_out += [(Yf[a], Yf[b]) for a, b in last]               # FFT output order
        Ynat_f = [Yf[bitrev(k, n)] for k in range(N)]
        reoc_out += [(Ynat_f[j], Ynat_f[j + half]) for j in range(half)]
        yin_f, inverse_trace = dif_fixed(Ynat_f, inverse=True, shift=False)
        for s, rows in enumerate(inverse_stage_rows):
            stage_pairs = inverse_trace[s][1]
            rows.extend(stage_pairs[label] for label in stage_orders[s])
        yport = [(sat16(r), sat16(i)) for r, i in yin_f]
        pairs = [(yport[a], yport[b]) for a, b in last]              # final stage, label order
        naive_out.extend(pairs)
        asap_out.extend(pairs[m] for m in run)
    write_pairs(P("hmul_out"), hmul_out)
    write_pairs(P("reoc_out"), reoc_out)
    write_pairs(P("naive_out"), naive_out, fmt=h16)
    write_pairs(P("asap_out"), asap_out, fmt=h16)
    for s, name in enumerate(inverse_stage_files):
        write_pairs(P(name), inverse_stage_rows[s])
    for s in range(1, len(stage_orders)):
        delay = 1 << (s - 1)              # A->B 1, B->C 2, C->D 4, D->E 8
        first_cycle = min(asap_t[s-1]) + delay
        allok &= check(f"ASAP stage {letters[s]} starts {delay} cycles after {letters[s-1]} and fires consecutively",
                       all(asap_t[s][label] == first_cycle + slot for slot, label in enumerate(stage_orders[s])))
    # stage D's pair (2m, 2m+1) holds bins (j, j + N/2): REOC moves whole lines, never lanes
    allok &= check("every FFT output line is already a (Y_j, Y_j+N/2) pair",
                   all(bitrev(b, n) == bitrev(a, n) + half for a, b in last))
    allok &= check("naive_out frame 0 matches the cascade result above",
                   naive_out[:half] == [(ypos[a], ypos[b]) for a, b in last])

    # output in the order the ASAP IFFT produces it: stage D runs in bit-reversed label order
    first_frame = [(ypos[last[m][0]], ypos[last[m][1]]) for m in run]
    natural = all((bitrev(last[m][0], n), bitrev(last[m][1], n)) == (j, j + half)
                  for j, m in enumerate(run))
    allok &= check("ASAP output comes out as (y0, y_N/2), (y1, ...), natural order", natural)

    # ---- 4c. timing: the cycle at which line 0 of each file appears, from OUR schedule.
    # fft_model.schedule() follows the data dependencies through the graph, so these
    # numbers come from our model, not from a formula in the paper. Cycle 0 = the
    # first input line into fft.v. The testbenches measure the RTL and must hit these.
    first = [
        ("fft_out / hmul_out line 0 (FFT stage D, label 0)",     fft_t[-1][0]),
        ("reoc_out line 0 (naive IFFT stage A, label 0)",        naive_t[0][0]),
        ("naive_out line 0 (naive IFFT stage D, label 0)",       naive_t[-1][0]),
        ("cascade_out line 0 (ASAP IFFT stage D, first slot)",   asap_t[-1][run[0]]),
    ]
    # the testbenches look for one offset per file, which only works if every
    # file's lines come out on consecutive cycles. Check that here.
    one_per_cycle = (
        all(fft_t[-1][m] == fft_t[-1][0] + m for m in range(half)) and
        all(naive_t[0][j] == naive_t[0][0] + j for j in range(half)) and
        all(naive_t[-1][m] == naive_t[-1][0] + m for m in range(half)) and
        all(asap_t[-1][run[m]] == asap_t[-1][run[0]] + m for m in range(half)))
    allok &= check("every file comes out one line per cycle (one offset per file is enough)", one_per_cycle)
    with open(P("timing"), "w") as f:
        f.write(f"// first-output cycles for N = {N}, from fft_model.schedule() (our model, not the paper)\n")
        f.write("// one value per line, hex. Cycle 0 = first input line into fft.v\n")
        for what, cyc in first:
            f.write(f"{cyc:04x}   // {cyc:5d}: {what}\n")
    for what, cyc in first:
        print(f"  timing  cycle {cyc:5d}  {what}")

    # ---- 4d. board self-test ROMs for rtl/zedboard_capture_top.v, every frame back to back.
    # One packed word per clock (top_re, top_im, bot_re, bot_im, MSB first), so a
    # Verilog $readmemh loads a whole pair per address. fpga_info holds the row count
    # and the first-output cycles from the schedule above, so the board wrapper has
    # no expected number typed into it.
    def pack(pair, bits):
        mask, word = (1 << bits) - 1, 0
        for v in (pair[0][0], pair[0][1], pair[1][0], pair[1][1]):
            word = (word << bits) | (v & mask)
        return format(word, f"0{(4 * bits + 3) // 4}x")

    def write_fpga(name, rows, bits, source):
        with open(os.path.join(out_dir, f"fpga_{name}_N{N}.mem"), "w") as f:
            f.write(f"// {source} for N = {N}, packed: {len(rows) // half} frames x {half} pairs, from model/fft_fixed.py\n")
            f.write(f"// one {4 * bits}-bit word per clock: top_re, top_im, bot_re, bot_im ({bits}-bit two's complement)\n")
            for r in rows:
                f.write(pack(r, bits) + "\n")

    write_fpga("input", fft_in, 16, "fft_in")
    write_fpga("fft_out", fft_out, DATA_BITS, "fft_out")
    write_fpga("asap_out", asap_out, 16, "asap_out")
    write_fpga("naive_out", naive_out, 16, "naive_out")
    info = [(len(fft_in), "rows: every frame back to back"),
            (first[0][1], "cycle of the first FFT output (timing line 0)"),
            (first[3][1], "cycle of the first ASAP output (timing line 3)"),
            (first[2][1], "cycle of the first naive output (timing line 2)")]
    with open(os.path.join(out_dir, f"fpga_info_N{N}.mem"), "w") as f:
        f.write(f"// board self-test parameters for N = {N}, from model/fft_fixed.py and its schedule\n")
        for value, what in info:
            f.write(f"{value:04x}   // {value:5d}: {what}\n")
    allok &= check("board ROMs hold every frame of fft_in, fft_out, asap_out and naive_out",
                   all(len(x) == len(frames) * half for x in (fft_in, fft_out, asap_out, naive_out)))

    # ---- 5. round trip on the files
    def read_hex(path, bits=DATA_BITS):
        rows = []
        for line in open(path):
            f = [int(t, 16) for t in line.split()]
            f = [x - (1 << bits) if x >= (1 << (bits - 1)) else x for x in f]
            rows.append(((f[0], f[1]), (f[2], f[3])))
        return rows
    if stage_vectors:
        allok &= check("stageA_out file reads back identical", read_hex(P("stageA_out")) == stage_out["A"])
    asap_rows = read_hex(P("asap_out"), bits=16)
    allok &= check("asap_out contains every frame at the 16-bit port",
                   len(asap_rows) == len(frames) * half and asap_rows == asap_out)
    allok &= check("asap_out frame 0 matches the first-frame cascade result", asap_rows[:half] == first_frame)

    print(f"\nFiles written to {out_dir} for N = {N}:")
    stage_files = [f"stage{L}_{d}" for L in saved_stages for d in ("in", "out")]
    for name in stage_files + ["twiddle_A", "fft_in", "fft_out", "h_rom",
                               "hmul_out", "reoc_out", "naive_out", "asap_out", *inverse_stage_files, "timing"]:
        print("   ", os.path.basename(P(name)))
    for name in ("input", "fft_out", "asap_out", "naive_out", "info"):
        print("    " + f"fpga_{name}_N{N}.mem")
    print("\nALL CHECKS PASSED" if allok else "\nSOMETHING FAILED, look above")
    return allok


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Generate fixed-point FFT–IFFT test vectors.")
    parser.add_argument("N", nargs="?", type=int, default=16)
    parser.add_argument("--stage-vectors", action="store_true", help="also write individual stage inputs and outputs")
    parser.add_argument("--unity-filter", action="store_true", help="use 0x7fff + j0 for every filter bin")
    parser.add_argument("--output-dir", help="directory for generated vectors")
    args = parser.parse_args()
    if args.unity_filter and not args.output_dir:
        parser.error("--unity-filter requires a separate --output-dir")
    try:
        ok = main(args.N, args.stage_vectors, unity_filter=args.unity_filter, output_dir=args.output_dir)
    except ValueError as error:
        parser.error(str(error))
    sys.exit(0 if ok else 1)
