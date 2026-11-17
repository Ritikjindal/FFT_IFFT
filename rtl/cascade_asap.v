// 16- or 64-point FFT -> multiply by H -> ASAP IFFT. Same input order and reset
// contract as cascade_naive: first pair on cycle 0 after synchronous reset,
// N/2 pairs per frame, complete frames back to back. Reset for a new stream.
module cascade_asap #(
    parameter W = 17,
    parameter TW_W = 16,
    parameter HW = 16,
    parameter TW_FILE = "",
    parameter H_FILE = "",
    parameter N = 16
) (
    input clk, rst, in_valid,
    input signed [15:0] in_top_re, in_top_im, in_bot_re, in_bot_im,
    output out_valid,
    output signed [15:0] out_top_re, out_top_im, out_bot_re, out_bot_im
);
    wire fft_valid;
    wire [$clog2(N/2)-1:0] slot;
    wire signed [W-1:0] ft_re, ft_im, fb_re, fb_im;
    wire signed [W-1:0] ht_re, ht_im, hb_re, hb_im;

    localparam TW_ROM = TW_FILE != "" ? TW_FILE :
                        (N == 64 ? "vectors/twiddle_A_N64.mem" : "vectors/twiddle_A_N16.mem");
    localparam H_ROM = H_FILE != "" ? H_FILE :
                       (N == 64 ? "vectors/h_rom_N64.hex" : "vectors/h_rom_N16.hex");

    fft #(.N(N), .W(W), .TW_W(TW_W), .TW_FILE(TW_ROM)) forward (
        .clk(clk), .rst(rst), .in_valid(in_valid),
        .in_top_re(in_top_re), .in_top_im(in_top_im), .in_bot_re(in_bot_re), .in_bot_im(in_bot_im),
        .out_valid(fft_valid), .out_lab(slot),
        .out_top_re(ft_re), .out_top_im(ft_im), .out_bot_re(fb_re), .out_bot_im(fb_im));
    hmul #(.N(N), .W(W), .HW(HW), .H_FILE(H_ROM)) filter_mul (
        .m(slot), .in_top_re(ft_re), .in_top_im(ft_im), .in_bot_re(fb_re), .in_bot_im(fb_im),
        .out_top_re(ht_re), .out_top_im(ht_im), .out_bot_re(hb_re), .out_bot_im(hb_im));
    ifft_asap #(.N(N), .W(W), .TW_W(TW_W), .TW_FILE(TW_ROM)) inverse (
        .clk(clk), .rst(rst), .in_valid(fft_valid), .m(slot),
        .in_top_re(ht_re), .in_top_im(ht_im), .in_bot_re(hb_re), .in_bot_im(hb_im),
        .out_valid(out_valid), .out_top_re(out_top_re), .out_top_im(out_top_im),
        .out_bot_re(out_bot_re), .out_bot_im(out_bot_im));
endmodule
