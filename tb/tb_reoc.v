// Testbench for rtl/reoc.v, in two parts. Expected cycles come from
// vectors/timing_N16.hex (our model's schedule). Line counts come from the files.
//   Part 1: REOC alone. hmul_out line c goes in on cycle c with m = c mod N/2.
//           reoc_out must come out (timing[1] - timing[0]) cycles later.
//   Part 2: fft.v -> hmul.v -> reoc.v, fed from fft_in, m from fft.v's out_lab.
//           reoc_out must come out at cycle timing[1].
//   Both parts also check REOC's out_lab: on output line i it must read
//   i mod N/2, because the naive IFFT will use it as its stage A label.
// Run from the repo root:
//   iverilog -g2012 -o sim_reoc tb/tb_reoc.v rtl/reoc.v rtl/hmul.v rtl/fft.v rtl/core.v rtl/stage.v rtl/butterfly.v rtl/cmult.v rtl/dsd.v && vvp sim_reoc
`timescale 1ns/1ps
module tb_reoc;
  localparam N       = 16;
  localparam W       = 17;
  localparam P       = N / 2;            // lines per frame
  localparam CB      = $clog2(P);
  // Verilog can't build a parameter string from N, so the ROM files sit here
  // next to N. The line-count check below fails loudly if they don't match.
  localparam H_FILE  = "vectors/h_rom_N16.hex";
  localparam TW_FILE = "vectors/twiddle_A_N16.mem";
  localparam MAXL    = 4096;             // array size limit in lines, not a test value
  localparam MAXD    = 4 * N;            // latency search window: 0 .. 4N-1 cycles

  reg clk = 0, rst = 1, in_valid = 0;
  always #5 clk = ~clk;

  reg [15:0]   vin  [0:4*MAXL-1];        // fft_in:   part 2 input
  reg [W-1:0]  vy   [0:4*MAXL-1];        // hmul_out: part 1 input
  reg [W-1:0]  vr   [0:4*MAXL-1];        // reoc_out: expected in both parts
  reg [W-1:0]  cap1 [0:4*(MAXL+MAXD)-1]; // part 1: REOC output, every cycle
  reg [W-1:0]  cap2 [0:4*(MAXL+MAXD)-1]; // part 2: REOC output, every cycle
  reg [CB-1:0] lab1 [0:MAXL+MAXD-1];     // part 1: REOC out_lab, every cycle
  reg [CB-1:0] lab2 [0:MAXL+MAXD-1];     // part 2: REOC out_lab, every cycle
  reg [15:0]   tim  [0:3];               // timing file from fft_fixed.py
  reg [8*64-1:0] fin, fy, fr, ftim;
  integer lines, n_in, n_y, n_h, n_tw, cyc, t_fft, t_reoc;
  integer c, d1, g1, d2, g2, lbad1, lbad2;

  // ---------------- part 1 DUT: REOC alone, inputs driven by the testbench
  reg  [CB-1:0]       m1;
  reg  signed [W-1:0] xt_re, xt_im, xb_re, xb_im;
  wire [CB-1:0]       j1;
  wire signed [W-1:0] r1t_re, r1t_im, r1b_re, r1b_im;
  reoc #(.N(N), .W(W)) dut1 (
    .clk(clk), .m(m1),
    .in_top_re(xt_re),   .in_top_im(xt_im),   .in_bot_re(xb_re),   .in_bot_im(xb_im),
    .out_lab(j1),
    .out_top_re(r1t_re), .out_top_im(r1t_im), .out_bot_re(r1b_re), .out_bot_im(r1b_im));

  // ---------------- part 2 DUT: fft.v -> hmul.v -> reoc.v
  reg  signed [15:0]  it_re, it_im, ib_re, ib_im;
  wire                fv;
  wire [CB-1:0]       lab, j2;
  wire signed [W-1:0] ft_re, ft_im, fb_re, fb_im;
  wire signed [W-1:0] ht_re, ht_im, hb_re, hb_im;
  wire signed [W-1:0] r2t_re, r2t_im, r2b_re, r2b_im;
  fft #(.N(N), .W(W), .TW_FILE(TW_FILE)) f (
    .clk(clk), .rst(rst), .in_valid(in_valid),
    .in_top_re(it_re), .in_top_im(it_im), .in_bot_re(ib_re), .in_bot_im(ib_im),
    .out_valid(fv), .out_lab(lab),
    .out_top_re(ft_re), .out_top_im(ft_im), .out_bot_re(fb_re), .out_bot_im(fb_im));
  hmul #(.N(N), .W(W), .H_FILE(H_FILE)) hm (
    .m(lab),
    .in_top_re(ft_re),  .in_top_im(ft_im),  .in_bot_re(fb_re),  .in_bot_im(fb_im),
    .out_top_re(ht_re), .out_top_im(ht_im), .out_bot_re(hb_re), .out_bot_im(hb_im));
  reoc #(.N(N), .W(W)) dut2 (
    .clk(clk), .m(lab),
    .in_top_re(ht_re),   .in_top_im(ht_im),   .in_bot_re(hb_re),   .in_bot_im(hb_im),
    .out_lab(j2),
    .out_top_re(r2t_re), .out_top_im(r2t_im), .out_bot_re(r2b_re), .out_bot_im(r2b_im));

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

  // does recorded cycle cy hold expected reoc_out line ln?  sel = 0: part 1, 1: part 2
  function match(input sel, input integer cy, input integer ln);
    begin
      if (sel) match = (cap2[4*cy]   === vr[4*ln])   && (cap2[4*cy+1] === vr[4*ln+1]) &&
                       (cap2[4*cy+2] === vr[4*ln+2]) && (cap2[4*cy+3] === vr[4*ln+3]);
      else     match = (cap1[4*cy]   === vr[4*ln])   && (cap1[4*cy+1] === vr[4*ln+1]) &&
                       (cap1[4*cy+2] === vr[4*ln+2]) && (cap1[4*cy+3] === vr[4*ln+3]);
    end
  endfunction

  // slide the expected lines over the recording, return the best offset
  task find_offset(input sel, output integer bd, output integer bg);
    integer d, gd, k;
    begin
      bd = 0; bg = -1;
      for (d = 0; d < MAXD; d = d + 1) begin
        gd = 0;
        for (k = 0; k < lines; k = k + 1) if (match(sel, d + k, k)) gd = gd + 1;
        if (gd > bg) begin bg = gd; bd = d; end
      end
    end
  endtask

  // out_lab on output line k (cycle d + k) must be k mod P
  task check_lab(input sel, input integer d, output integer bad);
    integer k;
    begin
      bad = 0;
      for (k = 0; k < lines; k = k + 1)
        if ((sel ? lab2[d + k] : lab1[d + k]) !== k % P) bad = bad + 1;
    end
  endtask

  // print the first 5 wrong lines
  task show_mismatch(input sel, input integer d);
    integer k, s;
    begin
      s = 0;
      for (k = 0; k < lines && s < 5; k = k + 1)
        if (!match(sel, d + k, k)) begin
          $display("PART %0d MISMATCH line %0d (frame %0d, pair %0d)", sel + 1, k, k / P, k % P);
          if (sel) $display("   got  %h %h %h %h", cap2[4*(d+k)], cap2[4*(d+k)+1], cap2[4*(d+k)+2], cap2[4*(d+k)+3]);
          else     $display("   got  %h %h %h %h", cap1[4*(d+k)], cap1[4*(d+k)+1], cap1[4*(d+k)+2], cap1[4*(d+k)+3]);
          $display("   want %h %h %h %h", vr[4*k], vr[4*k+1], vr[4*k+2], vr[4*k+3]);
          s = s + 1;
        end
    end
  endtask

  initial begin
    // ---- 0. read the vectors, sizes taken from the files themselves
    $sformat(fin,  "vectors/fft_in_N%0d.hex",   N);
    $sformat(fy,   "vectors/hmul_out_N%0d.hex", N);
    $sformat(fr,   "vectors/reoc_out_N%0d.hex", N);
    $sformat(ftim, "vectors/timing_N%0d.hex",   N);
    count_lines(fin, n_in); count_lines(fy, n_y); count_lines(fr, lines);
    count_lines(H_FILE, n_h); count_lines(TW_FILE, n_tw);
    $display("vectors: %0d lines (%0d frames of %0d), h_rom %0d lines, twiddles %0d lines",
             lines, lines / P, P, n_h, n_tw);
    if (n_in != lines || n_y != lines || lines % P != 0 || lines > MAXL || n_h != P || n_tw != P) begin
      $display("FAIL: vector files don't fit N = %0d (rerun fft_fixed.py, or fix H_FILE / TW_FILE)", N);
      $finish;
    end
    $readmemh(fin, vin, 0, 4*lines-1);
    $readmemh(fy,  vy,  0, 4*lines-1);
    $readmemh(fr,  vr,  0, 4*lines-1);
    $readmemh(ftim, tim);
    t_fft = tim[0]; t_reoc = tim[1];
    cyc = lines + MAXD;
    $display("REOC as built: C = %0d cycles, chain of %0d lines (%0d bits each)", dut1.C, dut1.DMAX, 4*W);

    // ---- part 1: REOC alone (fft stays in reset meanwhile)
    m1 = 0; xt_re = 0; xt_im = 0; xb_re = 0; xb_im = 0;
    it_re = 0; it_im = 0; ib_re = 0; ib_im = 0;
    @(negedge clk);
    for (c = 0; c < cyc; c = c + 1) begin
      m1 = c % P;                              // stage D label of hmul_out line c
      if (c < lines) begin
        xt_re = vy[4*c];   xt_im = vy[4*c+1];
        xb_re = vy[4*c+2]; xb_im = vy[4*c+3];
      end else begin
        xt_re = 0; xt_im = 0; xb_re = 0; xb_im = 0;
      end
      #1;
      cap1[4*c] = r1t_re; cap1[4*c+1] = r1t_im; cap1[4*c+2] = r1b_re; cap1[4*c+3] = r1b_im;
      lab1[c] = j1;
      @(negedge clk);
    end

    // ---- part 2: fft -> hmul -> reoc, same timing as tb_fft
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
      cap2[4*c] = r2t_re; cap2[4*c+1] = r2t_im; cap2[4*c+2] = r2b_re; cap2[4*c+3] = r2b_im;
      lab2[c] = j2;
      @(negedge clk);
    end

    // ---- results
    find_offset(0, d1, g1); check_lab(0, d1, lbad1);
    find_offset(1, d2, g2); check_lab(1, d2, lbad2);

    $display("PART 1 REOC alone:      offset %0d cycles (model: %0d), %0d of %0d lines bit-exact, out_lab wrong on %0d",
             d1, t_reoc - t_fft, g1, lines, lbad1);
    if (g1 < lines) show_mismatch(0, d1);
    $display("PART 2 fft->hmul->reoc: offset %0d cycles (model: %0d), %0d of %0d lines bit-exact, out_lab wrong on %0d",
             d2, t_reoc, g2, lines, lbad2);
    if (g2 < lines) show_mismatch(1, d2);

    if (g1 == lines && d1 == t_reoc - t_fft && lbad1 == 0 &&
        g2 == lines && d2 == t_reoc && lbad2 == 0)
      $display("PASS: REOC bit-exact alone and in the chain, %0d frames, pair 0 out at cycle %0d = model",
               lines / P, d2);
    else
      $display("FAIL");
    $finish;
  end
endmodule
