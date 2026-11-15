// rtl/ifft_naive.v
// Baseline inverse transform: shared DIF core followed by 16-bit saturation.
// REOC already supplies stage A's pairs (Y_j, Y_j+N/2) and in_lab = j.
// No input pre-DSD, sign extension, or independent counter is needed.
// in_lab advances every clock, including fill/drain; no stalls are supported.
// The cascade wrapper owns valid timing. out_lab is a butterfly label, not valid.
// The inverse is UNNORMALIZED: the preceding FFT already supplies the 1/N.
// Output pairs retain the baseline's bit-reversed order (see naive_out vectors).
// N is a power of two >= 4; W >= 16 (the project uses W = 17).
module ifft_naive #(
    parameter N       = 16,
    parameter W       = 17,
    parameter TW_W    = 16,
    parameter TW_FILE = "vectors/twiddle_A_N16.mem"
) (
    input                    clk,
    input                    rst,                  // synchronous, active high
    input  [$clog2(N/2)-1:0] in_lab,               // connect REOC out_lab
    input  signed [W-1:0]    in_top_re, in_top_im, in_bot_re, in_bot_im,
    output [$clog2(N/2)-1:0] out_lab,
    output signed [15:0]     out_top_re, out_top_im, out_bot_re, out_bot_im
);
    wire signed [W-1:0] yt_re, yt_im, yb_re, yb_im;

    // Same stage/DSD schedule as the FFT core, with no halving and inverse twiddles.
    core #(.N(N), .W(W), .SHIFT(0), .INV(1), .TW_W(TW_W), .TW_FILE(TW_FILE)) datapath (
        .clk(clk), .rst(rst), .in_lab(in_lab),
        .in_top_re(in_top_re), .in_top_im(in_top_im),
        .in_bot_re(in_bot_re), .in_bot_im(in_bot_im),
        .out_lab(out_lab),
        .out_top_re(yt_re), .out_top_im(yt_im),
        .out_bot_re(yb_re), .out_bot_im(yb_im));

    // Keep the 15 fractional bits. Clamp the integer range; do not rescale.
    localparam signed [W-1:0] PORT_MAX = 32767;
    localparam signed [W-1:0] PORT_MIN = -32768;
    function signed [15:0] sat16(input signed [W-1:0] value);
        begin
            if      (value > PORT_MAX) sat16 = 16'sh7fff;
            else if (value < PORT_MIN) sat16 = 16'sh8000;
            else                      sat16 = value[15:0];
        end
    endfunction

    // Combinational output conversion: no extra clock cycle.
    assign out_top_re = sat16(yt_re);  assign out_top_im = sat16(yt_im);
    assign out_bot_re = sat16(yb_re);  assign out_bot_im = sat16(yb_im);
endmodule
