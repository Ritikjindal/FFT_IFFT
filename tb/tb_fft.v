// Testbench for rtl/fft.v: streams all test frames back to back.
// The latency is MEASURED from the data, not taken from out_valid or a formula,
// and it must equal the cycle our model's schedule gives (vectors/timing_N16.hex,
// written by fft_fixed.py from fft_model.schedule()). The paper's number is only
// printed next to it for comparison. Line counts come from the vector files.
// Run from the repo root:
//   iverilog -g2012 -o sim_fft tb/tb_fft.v rtl/fft.v rtl/core.v rtl/stage.v rtl/butterfly.v rtl/cmult.v rtl/dsd.v && vvp sim_fft
`timescale 1ns/1ps
module tb_fft;
  localparam N       = 16;
  localparam W       = 17;
  // Verilog can't build a parameter string from N, so the twiddle file sits here
  // next to N. The line-count check below fails loudly if they don't match.
  localparam TW_FILE = "vectors/twiddle_A_N16.mem";
  localparam MAXL    = 4096;             // array size limit in lines, not a test value
  localparam MAXD    = 2 * N;            // look for the output anywhere in 0 .. 2N-1 cycles
  localparam PAPER_FIG2A = 11;           // Fig. 2(a), N = 16 only. Printed, never checked.

  reg clk = 0, rst = 1, in_valid = 0;
  always #5 clk = ~clk;

  reg  signed [15:0]  it_re, it_im, ib_re, ib_im;
  wire                out_valid;
  wire signed [W-1:0] ot_re, ot_im, ob_re, ob_im;

  fft #(.N(N), .W(W), .TW_FILE(TW_FILE)) dut (
    .clk(clk), .rst(rst), .in_valid(in_valid),
    .in_top_re(it_re), .in_top_im(it_im), .in_bot_re(ib_re), .in_bot_im(ib_im),
    .out_valid(out_valid), .out_lab(),
    .out_top_re(ot_re), .out_top_im(ot_im), .out_bot_re(ob_re), .out_bot_im(ob_im));

  reg [15:0]  vin  [0:4*MAXL-1];        // 16-bit: the input port
  reg [W-1:0] vout [0:4*MAXL-1];        // 17-bit: expected FFT output
  reg [W-1:0] cap  [0:4*(MAXL+MAXD)-1]; // what actually came out, every cycle
  reg         vcap [0:MAXL+MAXD-1];     // out_valid, every cycle
  reg [15:0]  tim  [0:3];               // timing file: line 0 = FFT first output cycle
  reg [8*64-1:0] fin, fout, ftim;
  integer lines, n_out, n_tw, cyc, expect_first;
  integer c, d, i, good, best_d, best_good, shown, vbad, vcount;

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

  // does recorded cycle cy hold expected line ln?
  function match(input integer cy, input integer ln);
    match = (cap[4*cy]   === vout[4*ln])   && (cap[4*cy+1] === vout[4*ln+1]) &&
            (cap[4*cy+2] === vout[4*ln+2]) && (cap[4*cy+3] === vout[4*ln+3]);
  endfunction

  initial begin
    // ---- 0. read the vectors, sizes taken from the files themselves
    $sformat(fin,  "vectors/fft_in_N%0d.hex",  N);
    $sformat(fout, "vectors/fft_out_N%0d.hex", N);
    $sformat(ftim, "vectors/timing_N%0d.hex",  N);
    count_lines(fin, lines); count_lines(fout, n_out); count_lines(TW_FILE, n_tw);
    $display("vectors: %0d lines (%0d frames of %0d), twiddles %0d lines", lines, lines / (N/2), N/2, n_tw);
    if (n_out != lines || lines % (N/2) != 0 || lines > MAXL || n_tw != N/2) begin
      $display("FAIL: vector files don't fit N = %0d (rerun fft_fixed.py, or fix TW_FILE)", N);
      $finish;
    end
    $readmemh(fin,  vin,  0, 4*lines-1);
    $readmemh(fout, vout, 0, 4*lines-1);
    $readmemh(ftim, tim);
    expect_first = tim[0];
    cyc = lines + MAXD;
    it_re = 0; it_im = 0; ib_re = 0; ib_im = 0;
    @(negedge clk); @(negedge clk);
    rst = 0;                                   // cycle 0 starts now

    // ---- 1. run: feed the inputs, record EVERY output (valid or not)
    for (c = 0; c < cyc; c = c + 1) begin
      if (c < lines) begin
        in_valid = 1;
        it_re = vin[4*c]; it_im = vin[4*c+1]; ib_re = vin[4*c+2]; ib_im = vin[4*c+3];
      end else begin
        in_valid = 0; it_re = 0; it_im = 0; ib_re = 0; ib_im = 0;
      end
      #1;
      cap[4*c] = ot_re; cap[4*c+1] = ot_im; cap[4*c+2] = ob_re; cap[4*c+3] = ob_im;
      vcap[c]  = out_valid;
      @(negedge clk);
    end

    // ---- 2. measure the latency: slide the expected output over the recording
    best_d = 0; best_good = -1;
    for (d = 0; d < MAXD; d = d + 1) begin
      good = 0;
      for (i = 0; i < lines; i = i + 1) if (match(d + i, i)) good = good + 1;
      if (good > best_good) begin best_good = good; best_d = d; end
    end
    $display("best offset %0d cycles: %0d of %0d lines bit-exact", best_d, best_good, lines);

    if (best_good < lines) begin               // show where it went wrong (first 5)
      shown = 0;
      for (i = 0; i < lines && shown < 5; i = i + 1)
        if (!match(best_d + i, i)) begin
          $display("MISMATCH line %0d (frame %0d, D%0d)", i, i / (N/2), i % (N/2));
          $display("   got  %h %h %h %h", cap[4*(best_d+i)], cap[4*(best_d+i)+1],
                                          cap[4*(best_d+i)+2], cap[4*(best_d+i)+3]);
          $display("   want %h %h %h %h", vout[4*i], vout[4*i+1], vout[4*i+2], vout[4*i+3]);
          shown = shown + 1;
        end
    end

    // ---- 3. check out_valid against the MEASURED latency
    vbad = 0; vcount = 0;
    for (c = 0; c < cyc; c = c + 1) begin
      if (vcap[c]) vcount = vcount + 1;
      if (vcap[c] !== (c >= best_d && c < best_d + lines)) vbad = vbad + 1;
    end
    $display("out_valid high on %0d cycles, %0d cycles disagree with the data", vcount, vbad);

    // ---- 4. compare with our model's schedule (checked) and the paper (printed)
    $display("measured first output: cycle %0d   our model's schedule: cycle %0d", best_d, expect_first);
    if (N == 16) $display("(paper Fig. 2(a), for comparison only: cycle %0d)", PAPER_FIG2A);
    if (best_good == lines && best_d == expect_first && vbad == 0)
      $display("PASS: %0d-point FFT bit-exact on %0d frames, latency %0d measured = model",
               N, lines / (N/2), best_d);
    else
      $display("FAIL");
    $finish;
  end
endmodule
