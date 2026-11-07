"""
Float reference model of Parhi's low-latency FFT-IFFT cascade (ICASSP 2024).

Day 2 of the plan: floating point only. It does three things.
  1. Builds the radix-2 DIF flow graph with the paper's labels (A0..A7, B0..B7, ...).
  2. Computes the FFT and the IFFT through that graph, butterfly by butterfly.
  3. Works out the cycle each butterfly fires for the FFT, the naive IFFT and
     the proposed ASAP IFFT, and checks them against Fig. 2 of the paper.

Run:  python3 model/fft_model.py
Every check prints PASS or FAIL. Tomorrow's fixed-point model reuses this structure.
"""
import math
import numpy as np

STAGE_NAMES = "ABCDEFGHIJ"   # enough letters for N up to 1024


# ---------------------------------------------------------------- the graph
def butterflies(N):
    """For each stage, the list of butterflies in the paper's label order.
    Each butterfly is (a, b): the two data positions it combines.
    Stage A: A_i combines positions i and i + N/2.
    Later stages split each half again, so the pair distance halves each stage."""
    stages = []
    n = int(math.log2(N))
    for s in range(n):
        span = N >> (s + 1)                  # pair distance: 8, 4, 2, 1 for N = 16
        stage = []
        for group in range(0, N, 2 * span):
            for k in range(span):
                stage.append((group + k, group + k + span))
        stages.append(stage)
    return stages


def twiddle_index(N, s, a):
    """Twiddle exponent k for the bottom output of the butterfly whose top input
    is position a in stage s. Stage A: k = i. Stage B: 2*(i mod 4). Stage C: 4*(i mod 2)..."""
    span = N >> (s + 1)
    return (a % span) * (1 << s)


def bitrev(x, bits):
    return int(format(x, f"0{bits}b")[::-1], 2)


# ---------------------------------------------------------------- the maths
def dif_transform(v, inverse=False):
    """Run data through the DIF graph. Returns the values by position, so
    position p holds bin bitrev(p) (bit-reversed order), exactly like the hardware.
    inverse=True uses conjugate twiddles and divides by N (an IFFT)."""
    N = len(v)
    v = np.array(v, dtype=complex)
    for s, stage in enumerate(butterflies(N)):
        out = v.copy()
        for a, b in stage:
            k = twiddle_index(N, s, a)
            W = np.exp((2j if inverse else -2j) * np.pi * k / N)
            out[a] = v[a] + v[b]             # top output
            out[b] = (v[a] - v[b]) * W       # bottom output
        v = out
    return v / N if inverse else v


def to_natural(v):
    """Undo bit reversal: natural[k] = v[bitrev(k)]."""
    N = len(v); bits = int(math.log2(N))
    return np.array([v[bitrev(k, bits)] for k in range(N)])


# ---------------------------------------------------------------- the timing
def input_arrival(N):
    """Cycle each input sample reaches stage A, after the front DSD.
    Pairs (x_i, x_i+N/2) arrive in order: A_i's inputs are ready at cycle N/4 + i."""
    return {p: N // 4 + (p % (N // 2)) for p in range(N)}


def schedule(N, ready, order):
    """Cycle each butterfly fires.
    ready: data position -> cycle its value exists at the input of stage A.
    order: 'label'  = run each stage in label order (FFT and naive IFFT, Eq. 1 and 2)
           'bitrev' = run each stage in bit-reversed label order (ASAP IFFT, Eq. 3)
    Within a stage the butterflies run on consecutive cycles, starting as early
    as the data allows. Returns times[stage][label]."""
    bits = int(math.log2(N)) - 1
    times = []
    ready = dict(ready)
    for stage in butterflies(N):
        nb = len(stage)
        need = [max(ready[a], ready[b]) for a, b in stage]
        run = list(range(nb)) if order == "label" else [bitrev(i, bits) for i in range(nb)]
        start = max(need[run[slot]] - slot for slot in range(nb))
        t = [0] * nb
        for slot, label in enumerate(run):
            t[label] = start + slot
        times.append(t)
        ready = {}
        for label, (a, b) in enumerate(stage):
            ready[a] = ready[b] = t[label]
    return times


def cascade_schedules(N):
    """FFT schedule, plus naive and ASAP IFFT schedules fed by the FFT's output."""
    bits = int(math.log2(N))
    fft_t = schedule(N, input_arrival(N), "label")
    last = butterflies(N)[-1]
    # FFT output position p holds bin bitrev(p). IFFT A_i needs bins i and i + N/2.
    y_ready = {}
    for label, (a, b) in enumerate(last):
        y_ready[bitrev(a, bits)] = fft_t[-1][label]
        y_ready[bitrev(b, bits)] = fft_t[-1][label]
    naive_t = schedule(N, y_ready, "label")
    asap_t = schedule(N, y_ready, "bitrev")
    return fft_t, naive_t, asap_t


# ---------------------------------------------------------------- checks
# Red numbers from Fig. 2 of the paper, N = 16, in label order 0..7.
PAPER_FIG2 = {
    "FFT":   [[4, 5, 6, 7, 8, 9, 10, 11], [8, 9, 10, 11, 12, 13, 14, 15],
              [10, 11, 12, 13, 14, 15, 16, 17], [11, 12, 13, 14, 15, 16, 17, 18]],
    "naive": [[14, 15, 16, 17, 18, 19, 20, 21], [18, 19, 20, 21, 22, 23, 24, 25],
              [20, 21, 22, 23, 24, 25, 26, 27], [21, 22, 23, 24, 25, 26, 27, 28]],
    "ASAP":  [[11, 15, 13, 17, 12, 16, 14, 18], [12, 16, 14, 18, 13, 17, 15, 19],
              [14, 18, 16, 20, 15, 19, 17, 21], [18, 22, 20, 24, 19, 23, 21, 25]],
}


def check(name, ok):
    print(f"  {'PASS' if ok else 'FAIL'}  {name}")
    return ok


def print_schedule(title, t):
    print(f"\n{title}")
    print("  stage | " + " ".join(f"{i:>3}" for i in range(len(t[0]))))
    for s, row in enumerate(t):
        print(f"    {STAGE_NAMES[s]}   | " + " ".join(f"{c:>3}" for c in row))


def main():
    rng = np.random.default_rng(1)
    N = 16                                # try 32 or 64 too
    allok = True
    print(f"Maths checks, N = {N}")
    x = rng.standard_normal(N) + 1j * rng.standard_normal(N)
    allok &= check("DIF graph = np.fft.fft (after undoing bit reversal)",
                   np.allclose(to_natural(dif_transform(x)), np.fft.fft(x)))
    X = to_natural(dif_transform(x))
    allok &= check("IFFT through the same graph gets x back",
                   np.allclose(to_natural(dif_transform(X, inverse=True)), x))

    # cascade: real x, real h, short enough that circular = linear convolution
    L, M = N - 6, 7                       # L + M - 1 = N, so the result just fits
    xs = rng.standard_normal(L); h = rng.standard_normal(M)
    Xn = to_natural(dif_transform(np.pad(xs, (0, N - L))))
    Hn = np.fft.fft(np.pad(h, (0, N - M)))
    y = to_natural(dif_transform(Xn * Hn, inverse=True)).real
    allok &= check(f"FFT -> x H -> IFFT = np.convolve ({L} + {M} - 1 = {N} fits)",
                   np.allclose(y, np.convolve(xs, h)))

    fft_t, naive_t, asap_t = cascade_schedules(N)
    if N == 16:                           # the paper only gives cycle numbers for N = 16
        print("\nTiming checks against Fig. 2 of the paper")
        allok &= check("FFT schedule matches Fig. 2(a)", fft_t == PAPER_FIG2["FFT"])
        allok &= check("naive IFFT matches Fig. 2(b)", naive_t == PAPER_FIG2["naive"])
        allok &= check("ASAP IFFT matches Fig. 2(c)", asap_t == PAPER_FIG2["ASAP"])
    print_schedule(f"FFT (cycle each butterfly fires, label 0..{N // 2 - 1})", fft_t)
    print_schedule("Naive IFFT", naive_t)
    print_schedule("ASAP IFFT (the paper's design)", asap_t)

    print("\nLatency (first output cycle) for bigger N")
    for n in [16, 64, 256, 1024]:
        _, nv, asp = cascade_schedules(n)
        first = min(asp[-1])
        allok &= check(f"N = {n:>4}: ASAP first output {first} = 1.25N - 2 = {int(1.25 * n - 2)}",
                       first == 1.25 * n - 2)
        print(f"          naive first output {min(nv[-1])}, paper's formula 1.5N - 3 = {int(1.5 * n - 3)}")

    print("\nALL CHECKS PASSED" if allok else "\nSOMETHING FAILED, look above")


if __name__ == "__main__":
    main()