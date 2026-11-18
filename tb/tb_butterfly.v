// Testbench for rtl/butterfly.v
// Run from the repo root:
//   iverilog -g2012 -o sim_bf tb/tb_butterfly.v rtl/butterfly.v && vvp sim_bf
`timescale 1ns/1ps
module tb_butterfly;
  localparam W     = 17;            // inside width (conventions v3)
  localparam N     = 16;
  localparam LINES = 11 * N / 2;    // 11 test frames x 8 butterflies = 88

  // ---------------- part 1: SHIFT = 1 (FFT), checked against the model's files
  reg  signed [W-1:0] a_re, a_im, b_re, b_im;
  wire signed [W-1:0] top_re, top_im, bot_re, bot_im;

  butterfly #(.W(W), .SHIFT(1)) dut (
    .a_re(a_re), .a_im(a_im), .b_re(b_re), .b_im(b_im),
    .top_re(top_re), .top_im(top_im), .bot_re(bot_re), .bot_im(bot_im));

  reg [W-1:0] vin  [0:4*LINES-1];   // flat arrays: line i = words 4i .. 4i+3
  reg [W-1:0] vout [0:4*LINES-1];
  integer i, errors = 0, checked = 0;

  // ---------------- part 2: SHIFT = 0 (IFFT), checked against hand-worked cases
  reg  signed [W-1:0] c_re, c_im, d_re, d_im;
  wire signed [W-1:0] t0_re, t0_im, b0_re, b0_im;

  butterfly #(.W(W), .SHIFT(0)) dut0 (
    .a_re(c_re), .a_im(c_im), .b_re(d_re), .b_im(d_im),
    .top_re(t0_re), .top_im(t0_im), .bot_re(b0_re), .bot_im(b0_im));

  localparam signed [W-1:0] MAX = (1 <<< (W-1)) - 1;   //  65535
  localparam signed [W-1:0] MIN = -(1 <<< (W-1));      // -65536

  task check0(input signed [W-1:0] a, input signed [W-1:0] b,
              input signed [W-1:0] want_sum, input signed [W-1:0] want_diff);
    begin
      c_re = a; d_re = b; c_im = 0; d_im = 0; #1;
      checked = checked + 1;
      if (t0_re !== want_sum || b0_re !== want_diff) begin
        $display("SHIFT=0 MISMATCH: a=%0d b=%0d  got sum %0d diff %0d, want %0d %0d",
                 a, b, t0_re, b0_re, want_sum, want_diff);
        errors = errors + 1;
      end
    end
  endtask

  initial begin
    $readmemh("vectors/stageA_in_N16.hex",  vin);
    $readmemh("vectors/stageA_out_N16.hex", vout);

    for (i = 0; i < 4*LINES; i = i + 1)
      if ((^{vin[i], vout[i]}) === 1'bx)
        $fatal(1, "Missing or unknown stage vector word %0d. Run python model/fft_fixed.py 16 --stage-vectors", i);

    for (i = 0; i < LINES; i = i + 1) begin
      a_re = vin[4*i];   a_im = vin[4*i+1];
      b_re = vin[4*i+2]; b_im = vin[4*i+3];
      #1;                                   // let the logic settle

      // Top output is just (a + b) halved: comparable on every line.
      checked = checked + 1;
      if (top_re !== vout[4*i] || top_im !== vout[4*i+1]) begin
        $display("TOP MISMATCH line %0d (frame %0d, A%0d): got %h %h, want %h %h",
                 i, i / (N/2), i % (N/2), top_re, top_im, vout[4*i], vout[4*i+1]);
        errors = errors + 1;
      end
      // Bottom output: the file has it AFTER the twiddle multiply, which this
      // module doesn't do. Butterfly A0 uses W^0 = 1 (no multiply), so only
      // A0 lines are comparable today. The rest get checked with cmult tomorrow.
      if (i % (N/2) == 0) begin
        checked = checked + 1;
        if (bot_re !== vout[4*i+2] || bot_im !== vout[4*i+3]) begin
          $display("BOTTOM MISMATCH line %0d (frame %0d, A0): got %h %h, want %h %h",
                   i, i / (N/2), bot_re, bot_im, vout[4*i+2], vout[4*i+3]);
          errors = errors + 1;
        end
      end
    end

    //       a       b        a+b (saturated)   a-b (saturated)
    check0(  100,     23,      123,              77);   // normal numbers pass through
    check0(   -5,     -7,      -12,               2);   // negatives
    check0(  MAX,    MAX,      MAX,               0);   // sum too big    -> clamp to MAX
    check0(  MIN,    MIN,      MIN,               0);   // sum too small  -> clamp to MIN
    check0(  MAX,    MIN,       -1,             MAX);   // diff too big   -> clamp to MAX
    check0(  MIN,    MAX,       -1,             MIN);   // diff too small -> clamp to MIN

    if (errors == 0) $display("PASS: %0d checks, 0 errors", checked);
    else             $display("FAIL: %0d errors in %0d checks", errors, checked);
    $finish;
  end
endmodule
