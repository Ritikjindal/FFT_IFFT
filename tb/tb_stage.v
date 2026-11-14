// Testbench for rtl/stage.v: tests ONE stage of the N = 16 FFT, chosen by STAGE.
// Run from the repo root (STAGE 0 = A, 1 = B, 2 = C, 3 = D):
//   iverilog -g2012 -P tb_stage.STAGE=1 -o sim_stage tb/tb_stage.v rtl/stage.v rtl/butterfly.v rtl/cmult.v && vvp sim_stage
`timescale 1ns/1ps
module tb_stage;
  parameter  STAGE   = 0;                          // which stage to test
  localparam W       = 17;
  localparam N       = 16;
  localparam TW_W    = 16;
  localparam FRAMES  = 11;                         // must match test_frames() in fft_fixed.py
  localparam LINES   = FRAMES * N / 2;             // 88 for N = 16
  localparam SPAN    = N >> (STAGE + 1);           // pair distance: 8, 4, 2, 1
  localparam TW_FILE = "vectors/twiddle_A_N16.mem"; // the full twiddle table (change with N)

  reg  signed [W-1:0]    a_re, a_im, b_re, b_im;
  reg  [$clog2(N/2)-1:0] k;
  wire signed [W-1:0]    top_re, top_im, bot_re, bot_im;

  stage #(.W(W), .SHIFT(1), .INV(0), .N(N), .TW_W(TW_W), .TW_FILE(TW_FILE)) dut (
    .a_re(a_re), .a_im(a_im), .b_re(b_re), .b_im(b_im), .k(k),
    .top_re(top_re), .top_im(top_im), .bot_re(bot_re), .bot_im(bot_im));

  reg [W-1:0] vin  [0:4*LINES-1];
  reg [W-1:0] vout [0:4*LINES-1];
  reg [8*64-1:0] fin, fout;                        // file names, built from STAGE and N
  integer i, label, errors = 0;

  initial begin
    $sformat(fin,  "vectors/stage%c_in_N%0d.hex",  8'd65 + STAGE, N);   // 65 = 'A'
    $sformat(fout, "vectors/stage%c_out_N%0d.hex", 8'd65 + STAGE, N);
    $readmemh(fin,  vin);
    $readmemh(fout, vout);

    for (i = 0; i < LINES; i = i + 1) begin
      a_re = vin[4*i];   a_im = vin[4*i+1];
      b_re = vin[4*i+2]; b_im = vin[4*i+3];
      label = i % (N/2);                           // butterfly number within the frame
      k     = (label % SPAN) << STAGE;             // k = (i mod span) x 2^s
      #1;
      if (top_re !== vout[4*i]   || top_im !== vout[4*i+1] ||
          bot_re !== vout[4*i+2] || bot_im !== vout[4*i+3]) begin
        $display("MISMATCH stage %c line %0d (frame %0d, butterfly %0d, k = %0d)",
                 8'd65 + STAGE, i, i / (N/2), label, k);
        $display("   got  %h %h %h %h", top_re, top_im, bot_re, bot_im);
        $display("   want %h %h %h %h", vout[4*i], vout[4*i+1], vout[4*i+2], vout[4*i+3]);
        errors = errors + 1;
      end
    end

    if (errors == 0) $display("PASS: stage %c, %0d lines, all four outputs bit-exact", 8'd65 + STAGE, LINES);
    else             $display("FAIL: stage %c, %0d of %0d lines wrong", 8'd65 + STAGE, errors, LINES);
    $finish;
  end
endmodule