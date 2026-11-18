// rtl/cascade_il_asap.v
// Proposed II: two-channel interleaved FFT-IFFT cascade with the ASAP IFFT
// (Fig. 5, top + bottom of the paper). No REOC, no extra DSDs around H.
//
//   x_n, y_n -> fft_il (interleave DSD N/2 + FFT core) -> x H
//            -> ifft_asap (DSDs 1, 2, ..., N/4) -> de-interleave DSD N/2 -> x lane, y lane
//
// Ports, 16-bit Q1.15:
//   in_top  = channel X sample, in_bot  = channel Y sample, one each per clock
//   out_top = channel X result, out_bot = channel Y result, natural order y_0 .. y_N-1
// Both channels use the same H. Output scale is the H ROM's scale, as in cascade_asap.
// Debug ports: fft_pair (17-bit FFT output) and ifft_pair (16-bit IFFT output
// before de-interleaving), each with its valid, for the testbench.
// Streaming contract as fft_il.v: first samples on the first clock after reset.
module cascade_il_asap #(
    parameter N       = 16,
    parameter W       = 17,
    parameter TW_W    = 16,
    parameter HW      = 16,
    parameter TW_FILE = "",
    parameter H_FILE  = ""
) (
    input                clk,
    input                rst,
    input                in_valid,
    input  signed [15:0] in_top_re, in_top_im, in_bot_re, in_bot_im,
    output               out_valid,
    output signed [15:0] out_top_re, out_top_im, out_bot_re, out_bot_im,
    output               fft_valid,
    output [4*W-1:0]     fft_pair,
    output               ifft_valid,
    output [63:0]        ifft_pair
);
    localparam S = $clog2(N);
    localparam P = N / 2;

    // ifft_asap_core's delay from stage A to stage D: 1 + 2 + ... + N/4
    function integer asap_latency(input integer size);
        integer s;
        begin
            asap_latency = 0;
            for (s = 0; s < $clog2(size) - 1; s = s + 1)
                asap_latency = asap_latency + (1 << s);
        end
    endfunction
    localparam IFFT_LAT = asap_latency(N);

    wire [$clog2(P)-1:0] fft_lab;
    wire [S-1:0]         fft_phase;
    wire signed [W-1:0]  ft_re, ft_im, fb_re, fb_im;
    assign fft_pair = {ft_re, ft_im, fb_re, fb_im};

    fft_il #(.N(N), .W(W), .TW_W(TW_W), .TW_FILE(TW_FILE)) forward (
        .clk(clk), .rst(rst), .in_valid(in_valid),
        .in_top_re(in_top_re), .in_top_im(in_top_im), .in_bot_re(in_bot_re), .in_bot_im(in_bot_im),
        .out_valid(fft_valid), .out_lab(fft_lab), .out_phase(fft_phase),
        .out_top_re(ft_re), .out_top_im(ft_im), .out_bot_re(fb_re), .out_bot_im(fb_im));

    // H depends only on the bin, so both channels share one ROM and one label
    wire signed [W-1:0] ht_re, ht_im, hb_re, hb_im;
    hmul #(.N(N), .W(W), .HW(HW), .H_FILE(H_FILE)) filter_mul (
        .m(fft_lab), .in_top_re(ft_re), .in_top_im(ft_im), .in_bot_re(fb_re), .in_bot_im(fb_im),
        .out_top_re(ht_re), .out_top_im(ht_im), .out_bot_re(hb_re), .out_bot_im(hb_im));

    // the ASAP IFFT takes the FFT's output order directly (Eq. 6)
    wire signed [15:0] it_re, it_im, ib_re, ib_im;
    ifft_asap #(.N(N), .W(W), .TW_W(TW_W), .TW_FILE(TW_FILE)) inverse (
        .clk(clk), .rst(rst), .in_valid(fft_valid), .m(fft_lab),
        .in_top_re(ht_re), .in_top_im(ht_im), .in_bot_re(hb_re), .in_bot_im(hb_im),
        .out_valid(ifft_valid), .out_top_re(it_re), .out_top_im(it_im),
        .out_bot_re(ib_re), .out_bot_im(ib_im));
    assign ifft_pair = {it_re, it_im, ib_re, ib_im};

    // Channel de-interleaving: the IFFT gives (y_j, y_j+N/2) pairs, X frame then
    // Y frame. Crossed while a Y frame passes: x_j leaves the top N/2 cycles later
    // together with y_j on the bottom, then x_j+N/2 with y_j+N/2.
    wire [S-1:0] ifft_phase = fft_phase - IFFT_LAT;   // phase of the pair leaving the IFFT
    dsd #(.W(16), .D(P)) deinterleave (
        .clk(clk), .rst(rst), .swap(ifft_phase[S-1]),
        .in_top_re(it_re), .in_top_im(it_im), .in_bot_re(ib_re), .in_bot_im(ib_im),
        .out_top_re(out_top_re), .out_top_im(out_top_im),
        .out_bot_re(out_bot_re), .out_bot_im(out_bot_im));

    reg [P-1:0] vpipe;
    always @(posedge clk) vpipe <= rst ? {P{1'b0}} : {vpipe[P-2:0], ifft_valid};
    assign out_valid = vpipe[P-1];
endmodule
