// Testbench for rtl/hmul.v, in two parts. No expected result is typed in by
// hand: line counts come from the vector files, and the expected latency is
// our own fft.v's latency, measured from the data in the same run.
//   Part 1: hmul on its own. Line i of fft_out goes in with m = i mod N/2
//           (the model writes every frame in stage D label order), and line i
//           of hmul_out must come out. Tests the ROM order and the arithmetic.
//   Part 2: fft.v -> hmul.v, fed from fft_in, with m from fft.v's out_lab.
//           Both outputs are recorded and both latencies measured. hmul must
//           add exactly 0 cycles to what the FFT measures. This tests out_lab.
// Run from the repo root:
//   iverilog -g2012 -o sim_hmul tb/tb_hmul.v rtl/hmul.v rtl/fft.v rtl/core.v rtl/stage.v rtl/butterfly.v rtl/cmult.v rtl/dsd.v && vvp sim_hmul
`timescale 1ns/1ps
module tb_hmul;
  localparam N       = 16;
  localparam W       = 17;
  localparam CB      = $clog2(N/2);
  // ROM files for the DUTs. Verilog can't build a parameter string from N, so
  // they sit here next to N. The line-count check below fails loudly if N is
  // changed and these aren't.
  localparam H_FILE  = "vectors/h_rom_N16.hex";
  localparam TW_FILE = "vectors/twiddle_A_N16.mem";
  localparam MAXL    = 4096;             // array size limit in lines, not a test value
  localparam MAXD    = 2 * N;            // latency search window: 0 .. 2N-1 cycles

  reg clk = 0, rst = 1, in_valid = 0;
  always #5 clk = ~clk;

  reg [15:0]  vin   [0:4*MAXL-1];        // fft_in:   16-bit, part 2 input
  reg [W-1:0] vx    [0:4*MAXL-1];        // fft_out:  17-bit, part 1 input, part 2 FFT check
  reg [W-1:0] vy    [0:4*MAXL-1];        // hmul_out: 17-bit, expected in both parts
  reg [W-1:0] cap_f [0:4*(MAXL+MAXD)-1]; // part 2: what came out of fft.v, every cycle
  reg [W-1:0] cap_h [0:4*(MAXL+MAXD)-1]; // part 2: what came out of hmul, every cycle
  reg [8*64-1:0] fin, fx, fy;
  integer lines, n_in, n_x, n_h, n_tw, cyc;
  integer c, i, errors1, shown, d_f, good_f, d_h, good_h;

  // ---------------- part 1 DUT: hmul alone, inputs driven by the testbench
  reg  [CB-1:0]       m1;
  reg  signed [W-1:0] xt_re, xt_im, xb_re, xb_im;
  wire signed [W-1:0] y1t_re, y1t_im, y1b_re, y1b_im;
  hmul #(.N(N), .W(W), .H_FILE(H_FILE)) dut1 (
    .m(m1),
    .in_top_re(xt_re),   .in_top_im(xt_im),   .in_bot_re(xb_re),   .in_bot_im(xb_im),
    .out_top_re(y1t_re), .out_top_im(y1t_im), .out_bot_re(y1b_re), .out_bot_im(y1b_im));

  // ---------------- part 2 DUT: fft.v -> hmul.v, address from out_lab
  reg  signed [15:0]  it_re, it_im, ib_re, ib_im;
  wire                fv;
  wire [CB-1:0]       lab;
  wire signed [W-1:0] ft_re, ft_im, fb_re, fb_im;
  wire signed [W-1:0] y2t_re, y2t_im, y2b_re, y2b_im;
  fft #(.N(N), .W(W), .TW_FILE(TW_FILE)) f (
    .clk(clk), .rst(rst), .in_valid(in_valid),
    .in_top_re(it_re), .in_top_im(it_im), .in_bot_re(ib_re), .in_bot_im(ib_im),
    .out_valid(fv), .out_lab(lab),
    .out_top_re(ft_re), .out_top_im(ft_im), .out_bot_re(fb_re), .out_bot_im(fb_im));
  hmul #(.N(N), .W(W), .H_FILE(H_FILE)) dut2 (
    .m(lab),
    .in_top_re(ft_re),   .in_top_im(ft_im),   .in_bot_re(fb_re),   .in_bot_im(fb_im),
    .out_top_re(y2t_re), .out_top_im(y2t_im), .out_bot_re(y2b_re), .out_bot_im(y2b_im));

  // ---------------- helpers
  // number of lines in a text file
  task count_lines(input [8*64-1:0] name, output integer n);
    integer fd;
    reg [8*128-1:0] ln;
    begin
      n = 0;
      fd = $fopen(name, "r");
      if (fd == 0) begin $display("FAIL: cannot open %0s", name); $finish; end
      while ($fgets(ln, fd) > 0) n = n + 1;
      $fclose(fd);
    end
  endtask

  // does recorded cycle cy hold expected line ln?  sel = 0: fft.v vs fft_out, 1: hmul vs hmul_out
  function match(input sel, input integer cy, input integer ln);
    begin
      if (sel) match = (cap_h[4*cy]   === vy[4*ln])   && (cap_h[4*cy+1] === vy[4*ln+1]) &&
                       (cap_h[4*cy+2] === vy[4*ln+2]) && (cap_h[4*cy+3] === vy[4*ln+3]);
      else     match = (cap_f[4*cy]   === vx[4*ln])   && (cap_f[4*cy+1] === vx[4*ln+1]) &&
                       (cap_f[4*cy+2] === vx[4*ln+2]) && (cap_f[4*cy+3] === vx[4*ln+3]);
    end
  endfunction

  // slide the expected lines over the recording, return the best offset
  task find_offset(input sel, output integer bd, output integer bg);
    integer d, g, k;
    begin
      bd = 0; bg = -1;
      for (d = 0; d < MAXD; d = d + 1) begin
        g = 0;
        for (k = 0; k < lines; k = k + 1) if (match(sel, d + k, k)) g = g + 1;
        if (g > bg) begin bg = g; bd = d; end
      end
    end
  endtask

  initial begin
    // ---- 0. read the vectors, sizes taken from the files themselves
    $sformat(fin, "vectors/fft_in_N%0d.hex",   N);
    $sformat(fx,  "vectors/fft_out_N%0d.hex",  N);
    $sformat(fy,  "vectors/hmul_out_N%0d.hex", N);
    count_lines(fin, n_in);  count_lines(fx, n_x);  count_lines(fy, lines);
    count_lines(H_FILE, n_h); count_lines(TW_FILE, n_tw);
    $display("vectors: %0d lines (%0d frames of %0d), h_rom %0d lines, twiddles %0d lines",
             lines, lines / (N/2), N/2, n_h, n_tw);
    if (n_in != lines || n_x != lines || lines % (N/2) != 0 || lines > MAXL ||
        n_h != N/2 || n_tw != N/2) begin
      $display("FAIL: vector files don't fit N = %0d (rerun fft_fixed.py, or fix H_FILE / TW_FILE)", N);
      $finish;
    end
    $readmemh(fin, vin, 0, 4*lines-1);
    $readmemh(fx,  vx,  0, 4*lines-1);
    $readmemh(fy,  vy,  0, 4*lines-1);
    cyc = lines + MAXD;
    it_re = 0; it_im = 0; ib_re = 0; ib_im = 0;

    // ---- part 1: hmul alone (fft stays in reset meanwhile)
    errors1 = 0; shown = 0;
    for (i = 0; i < lines; i = i + 1) begin
      m1    = i % (N/2);                       // stage D label of fft_out line i
      xt_re = vx[4*i];   xt_im = vx[4*i+1];
      xb_re = vx[4*i+2]; xb_im = vx[4*i+3];
      #1;
      if ({y1t_re, y1t_im, y1b_re, y1b_im} !== {vy[4*i], vy[4*i+1], vy[4*i+2], vy[4*i+3]}) begin
        errors1 = errors1 + 1;
        if (shown < 5) begin
          $display("PART 1 MISMATCH line %0d (frame %0d, m = %0d)", i, i / (N/2), m1);
          $display("   got  %h %h %h %h", y1t_re, y1t_im, y1b_re, y1b_im);
          $display("   want %h %h %h %h", vy[4*i], vy[4*i+1], vy[4*i+2], vy[4*i+3]);
          shown = shown + 1;
        end
      end
    end
    if (errors1 == 0) $display("PART 1 PASS: hmul alone, %0d lines bit-exact", lines);
    else              $display("PART 1 FAIL: %0d of %0d lines wrong", errors1, lines);

    // ---- part 2: fft -> hmul, same timing as tb_fft, record both outputs
    @(negedge clk); @(negedge clk);
    rst = 0;                                   // cycle 0 starts now
    for (c = 0; c < cyc; c = c + 1) begin
      if (c < lines) begin
        in_valid = 1;
        it_re = vin[4*c]; it_im = vin[4*c+1]; ib_re = vin[4*c+2]; ib_im = vin[4*c+3];
      end else begin
        in_valid = 0; it_re = 0; it_im = 0; ib_re = 0; ib_im = 0;
      end
      #1;
      cap_f[4*c] = ft_re;  cap_f[4*c+1] = ft_im;  cap_f[4*c+2] = fb_re;  cap_f[4*c+3] = fb_im;
      cap_h[4*c] = y2t_re; cap_h[4*c+1] = y2t_im; cap_h[4*c+2] = y2b_re; cap_h[4*c+3] = y2b_im;
      @(negedge clk);
    end

    find_offset(0, d_f, good_f);
    find_offset(1, d_h, good_h);
    $display("PART 2 fft.v  output: offset %0d cycles, %0d of %0d lines bit-exact", d_f, good_f, lines);
    $display("PART 2 hmul.v output: offset %0d cycles, %0d of %0d lines bit-exact", d_h, good_h, lines);

    if (good_h < lines) begin                  // show where it went wrong (first 5)
      shown = 0;
      for (i = 0; i < lines && shown < 5; i = i + 1)
        if (!match(1, d_h + i, i)) begin
          $display("PART 2 MISMATCH line %0d (frame %0d, m = %0d)", i, i / (N/2), i % (N/2));
          $display("   got  %h %h %h %h", cap_h[4*(d_h+i)], cap_h[4*(d_h+i)+1],
                                          cap_h[4*(d_h+i)+2], cap_h[4*(d_h+i)+3]);
          $display("   want %h %h %h %h", vy[4*i], vy[4*i+1], vy[4*i+2], vy[4*i+3]);
          shown = shown + 1;
        end
    end

    $display("cycles added by hmul: %0d (must be 0)", d_h - d_f);
    if (errors1 == 0 && good_f == lines && good_h == lines && d_h == d_f)
      $display("PASS: hmul bit-exact alone and behind fft.v, %0d frames, adds 0 cycles", lines / (N/2));
    else
      $display("FAIL");
    $finish;
  end
endmodule
