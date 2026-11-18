// Complete ASAP inverse for N=16 or N=64. The hmul slot m advances
// modulo N/2 every clock, including drain. Output slot j carries
// y[j] and y[j+N/2], both signed Q1.15.
module ifft_asap #(
    parameter W = 17,               // internal width, W >= 16
    parameter TW_W = 16,
    parameter TW_FILE = "",         // empty selects the matching project ROM
    parameter N = 16
) (
    input clk, rst, in_valid,
    input [$clog2(N/2)-1:0] m,
    input signed [W-1:0] in_top_re, in_top_im, in_bot_re, in_bot_im,
    output out_valid,
    output signed [15:0] out_top_re, out_top_im, out_bot_re, out_bot_im
);
    wire signed [W-1:0] yt_re, yt_im, yb_re, yb_im;

    localparam TW_ROM = TW_FILE != "" ? TW_FILE :
                        (N == 64 ? "vectors/twiddle_A_N64.mem" : "vectors/twiddle_A_N16.mem");
    ifft_asap_core #(.N(N), .W(W), .TW_W(TW_W), .TW_FILE(TW_ROM)) datapath (
        .clk(clk), .rst(rst), .in_valid(in_valid), .m(m),
        .in_top_re(in_top_re), .in_top_im(in_top_im), .in_bot_re(in_bot_re), .in_bot_im(in_bot_im),
        .out_valid(out_valid), .out_top_re(yt_re), .out_top_im(yt_im),
        .out_bot_re(yb_re), .out_bot_im(yb_im));

    // Same Q1.15 port conversion as ifft_naive. Keep the fractional bits.
    function signed [15:0] sat16(input signed [W-1:0] value);
        begin
            if      (value > 32767)  sat16 = 16'sh7fff;
            else if (value < -32768) sat16 = 16'sh8000;
            else                     sat16 = value[15:0];
        end
    endfunction
    assign out_top_re = sat16(yt_re);  assign out_top_im = sat16(yt_im);
    assign out_bot_re = sat16(yb_re);  assign out_bot_im = sat16(yb_im);
endmodule
