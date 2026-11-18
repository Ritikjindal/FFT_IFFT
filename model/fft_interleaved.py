"""
Two-channel interleaved FFT-IFFT cascade (Proposed II, Section 3 of the paper).

Two independent signals x and y come in on the two lanes, one sample of each
per clock: top lane = channel X, bottom lane = channel Y. A DSD with N/2 delays
turns that into whole N/2-pair frames, X frame first, then Y frame. From there the
FFT, the H multiply, the REOC and both IFFTs are the same blocks as the
single-channel cascade, they just see X and Y frames take turns. A second N/2 DSD
at the end puts each channel back on its own lane.

This file does three things, for any N:
  1. Works out the cycle every butterfly fires for both channels, from the data
     dependencies (same rule as fft_model.schedule(), with both channels sharing one
     butterfly per stage), and the cycle the de-interleaved outputs leave.
  2. Computes the bit-exact data with the fixed-point functions in fft_fixed.py.
  3. Writes the interleaved test vectors and the timing file the testbench checks.

The H ROM is read back from vectors/h_rom_N<N>.hex, the file the RTL loads, so
run fft_fixed.py for the same N first. Paper numbers (Fig. 4) are only compared
against, never used.

Run:  python3 model/fft_interleaved.py        (N = 16)
      python3 model/fft_interleaved.py 1024

Files written into vectors/ (every frame pair back to back):
  il_in_N16.hex          input, one line per clock: x_n (top), y_n (bottom), 16 bits
  il_fft_out_N16.hex     FFT output: X frame (N/2 lines) then Y frame, 17 bits
  il_asap_ifft_N16.hex   Proposed II IFFT output, before de-interleaving, 16 bits
  il_naive_ifft_N16.hex  naive interleaved IFFT output, before de-interleaving, 16 bits
  il_asap_out_N16.hex    Proposed II port output: X lane (top), Y lane (bottom), 16 bits
  il_naive_out_N16.hex   naive port output, same layout
  il_timing_N16.hex      cycle of line 0 of each file above, from the schedule
"""
import argparse
import math
import os
import sys
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from fft_model import butterflies, bitrev, STAGE_NAMES
from fft_fixed import (dif_fixed, cmult_q15, sat16, test_frames, write_pairs, h16,
                       to_complex, sqnr_db, check, DATA_BITS)

CHANNELS = ("X", "Y")


# ------------------------------------------------ timing
def schedule_il(N, ready, order):
    """Cycle each butterfly fires when two channels share the hardware.
    ready[ch][position] = cycle that value exists at the input of stage A.
    order: 'label' (FFT and naive IFFT) or 'bitrev' (ASAP IFFT), per channel.
    Each stage has one butterfly unit. It runs channel X's N/2 butterflies, then
    channel Y's, on consecutive cycles, starting as early as the data allows.
    Returns times[ch][stage][label]."""
    bits = int(math.log2(N)) - 1
    ready = [dict(r) for r in ready]
    times = [[], []]
    for stage in butterflies(N):
        nb = len(stage)
        per_ch = list(range(nb)) if order == "label" else [bitrev(i, bits) for i in range(nb)]
        run = [(ch, label) for ch in (0, 1) for label in per_ch]
        need = [max(ready[ch][stage[label][0]], ready[ch][stage[label][1]]) for ch, label in run]
        start = max(need[slot] - slot for slot in range(len(run)))
        t = [[0] * nb, [0] * nb]
        for slot, (ch, label) in enumerate(run):
            t[ch][label] = start + slot
        for ch in (0, 1):
            times[ch].append(t[ch])
            ready[ch] = {}
            for label, (a, b) in enumerate(stage):
                ready[ch][a] = ready[ch][b] = t[ch][label]
    return times


def lane_order(N, stage_times):
    """What the de-interleaving DSD emits for one channel, from one channel's last-stage
    firing times: the top value of each pair in the order the pairs arrive, then the
    bottom values in the same order (that is what a DSD with N/2 delays does).
    Returns a list of (position, ready_cycle) for lane slots 0 .. N-1."""
    last = butterflies(N)[-1]
    arrive = sorted(range(len(last)), key=lambda label: stage_times[label])
    tops = [(last[l][0], stage_times[l]) for l in arrive]
    bots = [(last[l][1], stage_times[l]) for l in arrive]
    return tops + bots


def port_start(lanes):
    """Earliest cycle the two lanes can start, both channels in step: lane slot k of
    both channels leaves at start + k, and no value may leave before it exists."""
    return max(cyc - k for lane in lanes for k, (_, cyc) in enumerate(lane))


def il_schedules(N):
    """FFT, naive IFFT and ASAP IFFT schedules for both channels, plus the cycle the
    de-interleaved port output starts. Cycle 0 = the cycle x_0 and y_0 enter."""
    n = int(math.log2(N))
    arrival = {p: p for p in range(N)}            # sample n of each channel enters at cycle n
    fft_t = schedule_il(N, [arrival, arrival], "label")
    last = butterflies(N)[-1]
    y_ready = [{}, {}]                            # IFFT input bin -> cycle it leaves the FFT
    for ch in (0, 1):
        for label, (a, b) in enumerate(last):
            y_ready[ch][bitrev(a, n)] = fft_t[ch][-1][label]
            y_ready[ch][bitrev(b, n)] = fft_t[ch][-1][label]
    naive_t = schedule_il(N, y_ready, "label")
    asap_t = schedule_il(N, y_ready, "bitrev")
    lanes = {name: [lane_order(N, t[ch][-1]) for ch in (0, 1)]
             for name, t in (("naive", naive_t), ("asap", asap_t))}
    return fft_t, naive_t, asap_t, lanes


# Fig. 4 of the paper, N = 16, label order 0..7: (X-channel red, Y-channel blue).
# Compared against, never used to build anything.
PAPER_FIG4 = {
    "FFT":   [[(8 + j, 16 + j) for j in range(8)], [(12 + j, 20 + j) for j in range(8)],
              [(14 + j, 22 + j) for j in range(8)], [(15 + j, 23 + j) for j in range(8)]],
    "naive": [[(18 + j, 26 + j) for j in range(8)], [(22 + j, 30 + j) for j in range(8)],
              [(24 + j, 32 + j) for j in range(8)], [(25 + j, 33 + j) for j in range(8)]],
    "ASAP":  [[(c, c + 8) for c in (15, 19, 17, 21, 16, 20, 18, 22)],
              [(c, c + 8) for c in (16, 20, 18, 22, 17, 21, 19, 23)],
              [(c, c + 8) for c in (18, 22, 20, 24, 19, 23, 21, 25)],
              [(c, c + 8) for c in (22, 26, 24, 28, 23, 27, 25, 29)]],
}


def as_pairs(t):
    return [[(t[0][s][l], t[1][s][l]) for l in range(len(t[0][s]))] for s in range(len(t[0]))]


# ------------------------------------------------ data
def read_rows(path, bits):
    rows = []
    for line in open(path):
        line = line.split("//")[0].strip()
        if not line:
            continue
        f = [int(tok, 16) for tok in line.split()]
        f = [v - (1 << bits) if v >= (1 << (bits - 1)) else v for v in f]
        rows.append(((f[0], f[1]), (f[2], f[3])) if len(f) == 4 else tuple(f))
    return rows


def cascade_frame(xq, Hpos, N):
    """One channel frame through the cascade, bit-exact (same rules as fft_fixed.py).
    Returns (FFT output pairs in stage-D label order, IFFT port values by position)."""
    last = butterflies(N)[-1]
    n = int(math.log2(N))
    Xpos, _ = dif_fixed(xq)
    Ypos = [cmult_q15(*Xpos[p], *Hpos[p]) for p in range(N)]
    Ynat = [Ypos[bitrev(k, n)] for k in range(N)]
    yin, _ = dif_fixed(Ynat, inverse=True, shift=False)
    yport = [(sat16(r), sat16(i)) for r, i in yin]
    return [(Xpos[a], Xpos[b]) for a, b in last], yport


# ------------------------------------------------ main
def main(N=16):
    n = int(math.log2(N))
    half = N // 2
    last = butterflies(N)[-1]
    vec = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "vectors")
    P = lambda name: os.path.join(vec, f"{name}_N{N}.hex")
    allok = True

    # ---- 1. timing, from the data dependencies
    fft_t, naive_t, asap_t, lanes = il_schedules(N)
    print(f"Interleaved cascade, N = {N}: schedule from data dependencies")
    if N == 16:
        print("  compared with Fig. 4 of the paper (comparison only):")
        allok &= check("interleaved FFT matches Fig. 4(a)", as_pairs(fft_t) == PAPER_FIG4["FFT"])
        allok &= check("naive interleaved IFFT matches Fig. 4(b)", as_pairs(naive_t) == PAPER_FIG4["naive"])
        allok &= check("optimized interleaved IFFT matches Fig. 4(c)", as_pairs(asap_t) == PAPER_FIG4["ASAP"])
    for name, t in (("FFT", fft_t), ("naive IFFT", naive_t), ("ASAP IFFT", asap_t)):
        print(f"\n  {name} (X-channel, Y-channel)")
        for s in range(n):
            print(f"    {STAGE_NAMES[s]}  " + " ".join(f"{t[0][s][l]:>4},{t[1][s][l]:<4}" for l in range(half)))

    # every stream must leave one line per clock, X frame then Y frame right after it,
    # so the testbench needs one start cycle per file
    def run_of(t):
        order = sorted(range(half), key=lambda l: t[0][-1][l])
        return order, [t[ch][-1][l] for ch in (0, 1) for l in order]
    fft_run, fft_cyc = run_of(fft_t)
    nv_run, nv_cyc = run_of(naive_t)
    as_run, as_cyc = run_of(asap_t)
    consecutive = lambda cyc: all(c == cyc[0] + i for i, c in enumerate(cyc))
    allok &= check("FFT, naive IFFT and ASAP IFFT each give one pair per clock, X frame then Y frame",
                   all(consecutive(c) for c in (fft_cyc, nv_cyc, as_cyc)))
    allok &= check("both channels' IFFT pairs come out in the same order", all(
        sorted(range(half), key=lambda l: t[1][-1][l]) == r for t, r in ((naive_t, nv_run), (asap_t, as_run))))
    allok &= check("FFT output is in stage-D label order (what hmul and REOC expect)", fft_run == list(range(half)))
    port = {name: port_start(lanes[name]) for name in ("naive", "asap")}

    # ---- 2. data. Same 11 frames as fft_fixed.py feed channel X; channel Y gets the
    # same frames shifted by one, so every frame pair holds two different signals.
    frames = test_frames(N, np.random.default_rng(7))     # identical to fft_fixed.py's frames
    F = len(frames)
    xs = [frames[f][1] for f in range(F)]
    ys = [frames[(f + 1) % F][1] for f in range(F)]
    try:
        hrows = read_rows(P("h_rom"), 16)
        single_fft = read_rows(P("fft_out"), DATA_BITS)
        single_asap = read_rows(P("asap_out"), 16)
        single_naive = read_rows(P("naive_out"), 16)
    except FileNotFoundError as e:
        print(f"\nMissing {e.filename}. Run  python3 model/fft_fixed.py {N}  first.")
        return False
    Hpos = {}
    for m, (a, b) in enumerate(last):
        Hpos[a], Hpos[b] = hrows[m]

    il_in, il_fft, il_asap_ifft, il_naive_ifft, il_asap_out, il_naive_out = [], [], [], [], [], []
    results = {}
    for f in range(F):
        for n_ in range(N):
            il_in.append((xs[f][n_], ys[f][n_]))
        per_ch = [cascade_frame(xs[f], Hpos, N), cascade_frame(ys[f], Hpos, N)]
        results[f] = per_ch
        for ch in (0, 1):
            il_fft += per_ch[ch][0]
        for run, rows in ((as_run, il_asap_ifft), (list(range(half)), il_naive_ifft)):
            for ch in (0, 1):
                yport = per_ch[ch][1]
                rows += [(yport[last[l][0]], yport[last[l][1]]) for l in run]
        for name, rows in (("asap", il_asap_out), ("naive", il_naive_out)):
            for k in range(N):
                xpos, ypos_ = lanes[name][0][k][0], lanes[name][1][k][0]
                rows.append((per_ch[0][1][xpos], per_ch[1][1][ypos_]))

    # ---- 3. cross-checks against the single-channel vectors the RTL already passes
    def frame_rows(rows, f):
        return rows[f * half:(f + 1) * half]
    allok &= check("every FFT frame equals the single-channel fft_out frame of the same signal", all(
        il_fft[(2 * f + ch) * half:(2 * f + ch + 1) * half] == frame_rows(single_fft, (f + ch) % F)
        for f in range(F) for ch in (0, 1)))
    allok &= check("every ASAP IFFT frame equals the single-channel asap_out frame", all(
        il_asap_ifft[(2 * f + ch) * half:(2 * f + ch + 1) * half] == frame_rows(single_asap, (f + ch) % F)
        for f in range(F) for ch in (0, 1)))
    allok &= check("every naive IFFT frame equals the single-channel naive_out frame", all(
        il_naive_ifft[(2 * f + ch) * half:(2 * f + ch + 1) * half] == frame_rows(single_naive, (f + ch) % F)
        for f in range(F) for ch in (0, 1)))
    nat = [bitrev(pos, n) for pos, _ in lanes["asap"][0]]
    allok &= check("Proposed II port output is in natural order y_0, y_1, ..., y_N-1 on each lane",
                   nat == list(range(N)) and [bitrev(p, n) for p, _ in lanes["asap"][1]] == nat)
    nv_order = [bitrev(pos, n) for pos, _ in lanes["naive"][0]]
    print(f"  naive port order on each lane: {nv_order if N <= 32 else str(nv_order[:8])[:-1] + ', ...]'}")

    # the port really is the convolution, lane by lane (catches a swapped lane or order)
    Hbin = np.zeros(N, dtype=complex)
    for p in range(N):
        Hbin[bitrev(p, n)] = complex(*Hpos[p]) / 32768.0
    for f, ch, label in ((0, 0, "X lane, frame 0"), (F - 1, 1, "Y lane, last frame")):
        x = to_complex(xs[f] if ch == 0 else ys[f])
        ref = np.fft.ifft(np.fft.fft(x) * Hbin)
        got = np.array([complex(*il_asap_out[f * N + k][ch]) for k in range(N)]) / 32768.0
        snr = sqnr_db(ref, got)
        allok &= check(f"Proposed II {label} = circular convolution with H: {snr:.1f} dB", snr > 40)

    # ---- 4. files
    write_pairs(P("il_in"), il_in, fmt=h16)
    write_pairs(P("il_fft_out"), il_fft)
    write_pairs(P("il_asap_ifft"), il_asap_ifft, fmt=h16)
    write_pairs(P("il_naive_ifft"), il_naive_ifft, fmt=h16)
    write_pairs(P("il_asap_out"), il_asap_out, fmt=h16)
    write_pairs(P("il_naive_out"), il_naive_out, fmt=h16)
    first = [
        ("il_fft_out line 0 (FFT stage D, channel X, label 0)",       fft_cyc[0]),
        ("il_naive_ifft line 0 (naive IFFT stage D, channel X)",     nv_cyc[0]),
        ("il_asap_ifft line 0 (ASAP IFFT stage D, channel X)",       as_cyc[0]),
        ("il_naive_out line 0 (naive port, after de-interleaving)",  port["naive"]),
        ("il_asap_out line 0 (Proposed II port, after de-interleaving)", port["asap"]),
    ]
    with open(P("il_timing"), "w") as fh:
        fh.write(f"// interleaved first-output cycles for N = {N}, from model/fft_interleaved.py (not the paper)\n")
        fh.write("// one value per line, hex. Cycle 0 = the cycle x_0 and y_0 enter\n")
        for what, cyc in first:
            fh.write(f"{cyc:04x}   // {cyc:5d}: {what}\n")
    print()
    for what, cyc in first:
        print(f"  timing  cycle {cyc:5d}  {what}")
    allok &= check("files hold every frame pair", len(il_in) == F * N and
                   all(len(r) == F * N for r in (il_fft, il_asap_ifft, il_naive_ifft, il_asap_out, il_naive_out)))
    allok &= check("il_asap_out reads back identical", read_rows(P("il_asap_out"), 16) == il_asap_out)

    print("\nALL CHECKS PASSED" if allok else "\nSOMETHING FAILED, look above")
    return allok


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Interleaved FFT-IFFT model and test vectors.")
    parser.add_argument("N", nargs="?", type=int, default=16)
    args = parser.parse_args()
    sys.exit(0 if main(args.N) else 1)
