import numpy as np
import matplotlib.pyplot as plt

N = 16
x = np.random.randn(10)     # input signal, 10 samples
h = np.random.randn(8)      # filter, 7 taps -> 10 + 7 - 1 = 16, fits in N

# the hardware path: FFT -> multiply -> IFFT
X = np.fft.fft(x, N)        # zero-pads to 16
H = np.fft.fft(h, N)
y_fft = np.fft.ifft(X * H).real

# the boring direct way
y_direct = np.convolve(x, h)

L = len(y_direct)
if L <= N:
    print("fits, max error:", np.max(np.abs(y_fft - y_direct[:N])))
else:
    wrapped = y_direct[:N].copy()
    wrapped[:L - N] += y_direct[N:]      # the extra samples fold back onto the start
    print("too long by", L - N, "sample(s)")
    print("vs direct:  ", np.max(np.abs(y_fft - y_direct[:N])))
    print("vs wrapped: ", np.max(np.abs(y_fft - wrapped)))

plt.stem(y_direct, linefmt="C0-", markerfmt="C0o", label="np.convolve")
plt.plot(y_fft, "rx", markersize=10, label="FFT -> x H -> IFFT")
plt.legend()
plt.title("16-point FFT convolution check")
plt.show()