// Testbench for rtl/fft.v: streams all test frames back to back.
// The latency is MEASURED from the data, not taken from out_valid or a formula.
// Run from the repo root:
//   iverilog -g2012 -o sim_fft tb/tb_fft.v rtl/fft.v rtl/stage.v rtl/butterfly.v rtl/cmult.v rtl/dsd.v && vvp sim_fft
`timescale 1ns/1ps
module tb_fft;
  localparam N           = 16;
  localparam W           = 17;
  localparam FRAMES      = 11;               // must match test_frames() in fft_fixed.py
  localparam LINES       = FRAMES * N / 2;   // 88 input lines, 88 output lines
  localparam PAPER_FIRST = 11;               // read off Fig. 2(a): D0 fires at cycle 11
  localparam MAXD        = 2 * N;            // look for the output anywhere in 0 .. 2N-1 cycles
  localparam CYC         = LINES + MAXD;     // cycles we record

  reg clk = 0, rst = 1, in_valid = 0;
  always #5 clk = ~clk;

  reg  signed [15:0]  it_re, it_im, ib_re, ib_im;
  wire                out_valid;
  wire signed [W-1:0] ot_re, ot_im, ob_re, ob_im;

  fft #(.N(N), .W(W), .TW_FILE("vectors/twiddle_A_N16.mem")) dut (
    .clk(clk), .rst(rst), .in_valid(in_valid),
    .in_top_re(it_re), .in_top_im(it_im), .in_bot_re(ib_re), .in_bot_im(ib_im),
    .out_valid(out_valid),
    .out_top_re(ot_re), .out_top_im(ot_im), .out_bot_re(ob_re), .out_bot_im(ob_im));

  reg [15:0]  vin  [0:4*LINES-1];   // 16-bit: the input port
  reg [W-1:0] vout [0:4*LINES-1];   // 17-bit: expected FFT output
  reg [W-1:0] cap  [0:4*CYC-1];     // what actually came out, every cycle
  reg         vcap [0:CYC-1];       // out_valid, every cycle
  reg [8*64-1:0] fin, fout;
  integer c, d, i, good, best_d, best_good, shown, vbad, vcount;

  // does recorded cycle cy hold expected line ln?
  function match(input integer cy, input integer ln);
    match = (cap[4*cy]   === vout[4*ln])   && (cap[4*cy+1] === vout[4*ln+1]) &&
            (cap[4*cy+2] === vout[4*ln+2]) && (cap[4*cy+3] === vout[4*ln+3]);
  endfunction

  initial begin
    $sformat(fin,  "vectors/fft_in_N%0d.hex",  N);
    $sformat(fout, "vectors/fft_out_N%0d.hex", N);
    $readmemh(fin,  vin);
    $readmemh(fout, vout);
    it_re = 0; it_im = 0; ib_re = 0; ib_im = 0;
    @(negedge clk); @(negedge clk);
    rst = 0;                                   // cycle 0 starts now

    // ---- 1. run: feed the inputs, record EVERY output (valid or not)
    for (c = 0; c < CYC; c = c + 1) begin
      if (c < LINES) begin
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
      for (i = 0; i < LINES; i = i + 1) if (match(d + i, i)) good = good + 1;
      if (good > best_good) begin best_good = good; best_d = d; end
    end
    $display("best offset %0d cycles: %0d of %0d lines bit-exact", best_d, best_good, LINES);

    if (best_good < LINES) begin               // show where it went wrong (first 5)
      shown = 0;
      for (i = 0; i < LINES && shown < 5; i = i + 1)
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
    for (c = 0; c < CYC; c = c + 1) begin
      if (vcap[c]) vcount = vcount + 1;
      if (vcap[c] !== (c >= best_d && c < best_d + LINES)) vbad = vbad + 1;
    end
    $display("out_valid high on %0d cycles, %0d cycles disagree with the data", vcount, vbad);

    // ---- 4. compare with the paper
    $display("measured first output: cycle %0d   paper Fig. 2(a): cycle %0d", best_d, PAPER_FIRST);
    if (best_good == LINES && best_d == PAPER_FIRST && vbad == 0)
      $display("PASS: %0d-point FFT bit-exact on %0d frames, latency %0d measured", N, FRAMES, best_d);
    else
      $display("FAIL");
    $finish;
  end
endmodule