// Testbench for rtl/dsd.v. Run from the repo root:
//  iverilog -g2012 -o sim_dsd tb/tb_dsd.v rtl/dsd.v && vvp sim_dsd
// Other sizes:  iverilog -g2012 -P tb_dsd.D=2 -o sim_dsd tb/tb_dsd.v rtl/dsd.v
`timescale 1ns/1ps
module tb_dsd;
  parameter D = 4;
  localparam W = 17;
  localparam CYCLES = 6 * D + 4;

  reg clk = 0, rst = 1, swap = 0;
  always #5 clk = ~clk;

  reg  signed [W-1:0] in_top, in_bot;
  wire signed [W-1:0] out_top_re, out_top_im, out_bot_re, out_bot_im;

  // imaginary inputs = -real, so both parts are checked
  dsd #(.W(W), .D(D)) dut (
    .clk(clk), .rst(rst), .swap(swap),
    .in_top_re(in_top), .in_top_im(-in_top),
    .in_bot_re(in_bot), .in_bot_im(-in_bot),
    .out_top_re(out_top_re), .out_top_im(out_top_im),
    .out_bot_re(out_bot_re), .out_bot_im(out_bot_im));

  // input history, to work out the expected outputs
  reg signed [W-1:0] top_hist [0:CYCLES-1];
  reg signed [W-1:0] bot_hist [0:CYCLES-1];
  reg                crs_hist [0:CYCLES-1];
  reg signed [W-1:0] want_top, want_bot;
  integer t, errors = 0;

  initial begin
    in_top = 0; in_bot = 0;
    @(negedge clk); @(negedge clk);
    rst = 0;
    $display(" cyc swap  in_top in_bot | out_top out_bot");
    for (t = 0; t < CYCLES; t = t + 1) begin
      in_top = 1000 + t;                       // tags the cycle it entered
      in_bot = 2000 + t;
      swap  = (t / D) % 2;                    // D cycles straight, D crossed
      top_hist[t] = in_top; bot_hist[t] = in_bot; crs_hist[t] = swap;
      #1;
      // bottom out: crossed = top input now, straight = bottom input D cycles ago
      if (swap)        want_bot = in_top;
      else if (t >= D)  want_bot = bot_hist[t-D];
      else              want_bot = 0;
      // top out: whatever the switch sent up D cycles ago
      if (t < D)                 want_top = 0;
      else if (!crs_hist[t-D])   want_top = top_hist[t-D];
      else if (t >= 2*D)         want_top = bot_hist[t-2*D];
      else                       want_top = 0;
      $display("%4d   %0d    %5d  %5d  |  %5d   %5d",
               t, swap, in_top, in_bot, out_top_re, out_bot_re);
      if (out_top_re !== want_top || out_bot_re !== want_bot ||
          out_top_im !== -want_top || out_bot_im !== -want_bot) begin
        $display("      MISMATCH: want top %0d, bottom %0d", want_top, want_bot);
        errors = errors + 1;
      end
      @(negedge clk);
    end
    if (errors == 0) $display("PASS: D = %0d, %0d cycles, 0 errors", D, CYCLES);
    else             $display("FAIL: D = %0d, %0d errors", D, errors);
    $finish;
  end
endmodule