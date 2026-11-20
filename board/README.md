# Capture the 16-point FFT and IFFT on ZedBoard

A button press plays every model frame (11 frames, 88 pairs) back to back into
the cascade. Programmable logic checks every FFT pair and every final IFFT pair
against the model, and checks on every clock that each valid signal is high
exactly when the model says it should be. The expected cycles and the row count
come from `vectors/fpga_info_N16.mem`, not from the RTL. LD0 (pass) and LD1
(fail) show the result.

It also records the first frame (eight FFT pairs and eight final IFFT pairs) in
independent memories. The ARM application reads both through AXI GPIO and sends
one text frame over the onboard USB-UART. The laptop saves it and compares it to
the first frame of the matching model files. Each build contains one cascade.
Capture hardware and the AXI interface contribute to whole-design utilization.

All `vectors/fpga_*_N16.mem` files are written by `model/fft_fixed.py`. Run
`python model/fft_fixed.py 16` after any model change and before building.

## Build and program

1. In a Vivado command shell, run the following from the repository root.
   Choose a new directory outside the checkout. Replace `asap` with `naive`
   and use another directory for the baseline build.

   ```powershell
   vivado -mode batch -source board/create_capture_project.tcl -tclargs D:/fpga_builds/capture_asap asap
   ```

2. Open the resulting `capture.xpr`. The design uses the ZedBoard PS preset,
   a 25 MHz fabric clock, pushbutton P16 and LEDs LD0 (pass) and LD1 (fail).
   The XDC uses the ZedBoard preset's 2.5 V pushbutton bank setting. Check
   the VADJ jumper against your board revision before programming. Generate
   the bitstream and inspect implementation timing and ROM initialization.
   Export the hardware as an XSA including the bitstream.
3. In Vitis create a platform from the XSA with a standalone domain on
   Cortex-A9 CPU 0. Set BSP stdout to `ps7_uart_1` at 115200 baud. Create
   an empty C application for that domain and add `board/capture_main.c` as
   its main source. Build, connect JTAG and the board's USB-UART port, then
   launch the application with PS initialization and FPGA programming enabled.
4. Close other serial terminals holding the UART COM port. On the laptop run
   the following, replacing COM5 with the board's port. Press the start button
   after the receiver prints its ready message. Hold it for at least 50 ms.

   ```powershell
   python -m pip install pyserial
   python board/receive_capture.py --port COM5 --output capture_asap.txt
   ```

Use a fresh output filename for each run. The receiver waits up to 60 seconds
for activity. LD0/LD1 show the hardware data and timing result over all
frames. A complete failed frame is also saved, with mismatches reported on the
laptop. An incomplete frame is rejected. A new press while the previous frame
is held for readout is ignored. Re-arm the receiver before each new press.

## Read the text file

The file starts with `BEGIN ASAP PASS` (or the actual design and LED result),
then `FFT`, N/2 rows, `IFFT`, N/2 rows, and `END`. Each row is one clock
pair in hardware order: top real, top imaginary, bottom real, bottom imaginary.
FFT fields use five hex digits for 17-bit two's complement; final IFFT fields
use four digits for 16 bits. Each has 15 fractional bits. The FFT is sampled
before the H multiplier. The two IFFT architectures emit different row orders,
so the receiver uses `asap_out_N<N>.hex` or `naive_out_N<N>.hex` respectively.

## Simulation capture

In Vivado add `rtl/*.v` as design sources and `tb/tb_zedboard_capture.v` as
a simulation source. Place the repository's `vectors/` directory in the
simulation working directory. Select `tb_zedboard_capture` for ASAP or
`tb_zedboard_capture_naive` for Naive and run until completion. Each top
exercises two acquisitions, holds an unread frame across another button press,
and acknowledges it before the next acquisition. Expect a harmless
"Not enough words in the file" warning: the ROMs have room for 16 frames.

The testbench writes `capture_asap_sim.txt` or `capture_naive_sim.txt` in
the simulator working directory. To verify the simulated data with the
same parser as hardware:

```powershell
python board/receive_capture.py --input path/to/capture_asap_sim.txt --output checked_asap.txt
```

## Other sizes

`create_capture_project.tcl` accepts the FFT size and clock in MHz after the
project directory and cascade mode. For example, create the 1024-point ASAP
project at 20 MHz with:

```powershell
vivado -mode batch -source board/create_capture_project.tcl -tclargs D:/fpga_builds/capture_asap_1024 asap 1024 20
```

The project stages the matching ROMs and sets the GPIO control width to
`log2(N/2) + 4`. Build the C app against the platform exported from that project
so the BSP provides the matching GPIO width. For a 1024-point capture, run:

```powershell
python board/receive_capture.py --port COM3 --size 1024 --output capture_asap_1024.txt
```

Replace COM3 with the board's UART port. The size defaults to 16 for existing
commands. For simulation, set the testbench's `N` parameter and pass that same
size to the receiver when checking its text file.
