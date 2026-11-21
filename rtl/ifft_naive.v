// Naive IFFT: core.v with no halving and conjugate twiddles, then saturation to 16 bits.
// Takes its pairs and in_lab from the REOC. Not normalised (the FFT already divided by N).
// Output pairs stay in bit-reversed order (naive_out vectors).
module ifft_naive #(
    parameter N       = 16,
    parameter W       = 17,
    parameter TW_W    = 16,
    parameter TW_FILE = "vectors/twiddle_A_N16.mem"
) (
    input                    clk,
    input                    rst,
    input  [$clog2(N/2)-1:0] in_lab,               // REOC out_lab
    input  signed [W-1:0]    in_top_re, in_top_im, in_bot_re, in_bot_im,
    output [$clog2(N/2)-1:0] out_lab,
    output signed [15:0]     out_top_re, out_top_im, out_bot_re, out_bot_im
);
    wire signed [W-1:0] yt_re, yt_im, yb_re, yb_im;

    core #(.N(N), .W(W), .SHIFT(0), .INV(1), .TW_W(TW_W), .TW_FILE(TW_FILE)) datapath (
        .clk(clk), .rst(rst), .in_lab(in_lab),
        .in_top_re(in_top_re), .in_top_im(in_top_im),
        .in_bot_re(in_bot_re), .in_bot_im(in_bot_im),
        .out_lab(out_lab),
        .out_top_re(yt_re), .out_top_im(yt_im),
        .out_bot_re(yb_re), .out_bot_im(yb_im));

    // saturate to Q1.15, no rescaling
    localparam signed [W-1:0] PORT_MAX = 32767;
    localparam signed [W-1:0] PORT_MIN = -32768;
    function signed [15:0] sat16(input signed [W-1:0] value);
        begin
            if      (value > PORT_MAX) sat16 = 16'sh7fff;
            else if (value < PORT_MIN) sat16 = 16'sh8000;
            else                      sat16 = value[15:0];
        end
    endfunction

    assign out_top_re = sat16(yt_re);  assign out_top_im = sat16(yt_im);
    assign out_bot_re = sat16(yb_re);  assign out_bot_im = sat16(yb_im);
endmodule
