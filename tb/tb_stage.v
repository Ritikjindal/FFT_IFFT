// Testbench for rtl/stage.v, as stage A of the N = 16 FFT.
// Run from the repo root:
//   iverilog -g2012 -o sim_stage tb/tb_stage.v rtl/stage.v rtl/butterfly.v rtl/cmult.v && vvp sim_stage
`timescale 1ns/1ps
module tb_stage;
  localparam W      = 17;
  localparam N      = 16;
  localparam TW_W   = 16;
  localparam FRAMES = 11;                    // must match test_frames() in fft_fixed.py
  localparam LINES  = FRAMES * N / 2;        // 88 for N = 16

  reg  signed [W-1:0]      a_re, a_im, b_re, b_im;
  reg  [$clog2(N/2)-1:0]   k;
  wire signed [W-1:0]      top_re, top_im, bot_re, bot_im;

  stage #(.W(W), .SHIFT(1), .INV(0), .N(N), .TW_W(TW_W),
          .TW_FILE("vectors/twiddle_A_N16.mem")) dut (
    .a_re(a_re), .a_im(a_im), .b_re(b_re), .b_im(b_im), .k(k),
    .top_re(top_re), .top_im(top_im), .bot_re(bot_re), .bot_im(bot_im));

  reg [W-1:0] vin  [0:4*LINES-1];
  reg [W-1:0] vout [0:4*LINES-1];
  integer i, errors = 0;

  initial begin
    $readmemh("vectors/stageA_in_N16.hex",  vin);
    $readmemh("vectors/stageA_out_N16.hex", vout);

    for (i = 0; i < LINES; i = i + 1) begin
      a_re = vin[4*i];   a_im = vin[4*i+1];
      b_re = vin[4*i+2]; b_im = vin[4*i+3];
      k    = i % (N/2);                      // stage A: butterfly A_i uses W^i
      #1;
      if (top_re !== vout[4*i]   || top_im !== vout[4*i+1] ||
          bot_re !== vout[4*i+2] || bot_im !== vout[4*i+3]) begin
        $display("MISMATCH line %0d (frame %0d, A%0d, k = %0d)", i, i / (N/2), i % (N/2), k);
        $display("   got  %h %h %h %h", top_re, top_im, bot_re, bot_im);
        $display("   want %h %h %h %h", vout[4*i], vout[4*i+1], vout[4*i+2], vout[4*i+3]);
        errors = errors + 1;
      end
    end

    if (errors == 0) $display("PASS: %0d lines, all four outputs bit-exact", LINES);
    else             $display("FAIL: %0d of %0d lines wrong", errors, LINES);
    $finish;
  end
endmodule