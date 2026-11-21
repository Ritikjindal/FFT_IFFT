// Interleaved baseline: fft_il -> x H -> REOC -> naive IFFT -> de-interleaving DSD (N/2).
// Ports as cascade_il_asap.v. Output order is in vectors/il_naive_out_N<N>.hex.
// No extra DSDs around H (not in Fig. 5, not needed; see docs/interleaved.md).
module cascade_il_naive #(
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
    localparam S  = $clog2(N);
    localparam P  = N / 2;
    localparam CB = $clog2(P);

    // N/4 + N/8 + ... + 1
    function integer core_latency(input integer size);
        integer s;
        begin
            core_latency = 0;
            for (s = 0; s < $clog2(size) - 1; s = s + 1)
                core_latency = core_latency + (size >> (s + 2));
        end
    endfunction

    function integer brev(input integer x);
        integer b;
        begin
            brev = 0;
            for (b = 0; b < CB; b = b + 1)
                if (x & (1 << b)) brev = brev | (1 << (CB - 1 - b));
        end
    endfunction

    // same C as reoc.v
    function integer reorder_latency(input integer pairs);
        integer j;
        begin
            reorder_latency = 0;
            for (j = 0; j < pairs; j = j + 1)
                if (brev(j) - j > reorder_latency) reorder_latency = brev(j) - j;
        end
    endfunction

    localparam REOC_LAT      = reorder_latency(P);
    localparam IFFT_LAT      = core_latency(N);
    localparam AFTER_FFT_LAT = REOC_LAT + IFFT_LAT;

    wire [CB-1:0]       fft_lab, reoc_lab, ifft_lab;
    wire [S-1:0]        fft_phase;
    wire signed [W-1:0] ft_re, ft_im, fb_re, fb_im;
    assign fft_pair = {ft_re, ft_im, fb_re, fb_im};

    fft_il #(.N(N), .W(W), .TW_W(TW_W), .TW_FILE(TW_FILE)) forward (
        .clk(clk), .rst(rst), .in_valid(in_valid),
        .in_top_re(in_top_re), .in_top_im(in_top_im), .in_bot_re(in_bot_re), .in_bot_im(in_bot_im),
        .out_valid(fft_valid), .out_lab(fft_lab), .out_phase(fft_phase),
        .out_top_re(ft_re), .out_top_im(ft_im), .out_bot_re(fb_re), .out_bot_im(fb_im));

    wire signed [W-1:0] ht_re, ht_im, hb_re, hb_im;
    hmul #(.N(N), .W(W), .HW(HW), .H_FILE(H_FILE)) filter_mul (
        .m(fft_lab), .in_top_re(ft_re), .in_top_im(ft_im), .in_bot_re(fb_re), .in_bot_im(fb_im),
        .out_top_re(ht_re), .out_top_im(ht_im), .out_bot_re(hb_re), .out_bot_im(hb_im));

    wire signed [W-1:0] rt_re, rt_im, rb_re, rb_im;
    reoc #(.N(N), .W(W)) reorder (
        .clk(clk), .m(fft_lab),
        .in_top_re(ht_re), .in_top_im(ht_im), .in_bot_re(hb_re), .in_bot_im(hb_im),
        .out_lab(reoc_lab),
        .out_top_re(rt_re), .out_top_im(rt_im), .out_bot_re(rb_re), .out_bot_im(rb_im));

    wire signed [15:0] it_re, it_im, ib_re, ib_im;
    ifft_naive #(.N(N), .W(W), .TW_W(TW_W), .TW_FILE(TW_FILE)) inverse (
        .clk(clk), .rst(rst), .in_lab(reoc_lab),
        .in_top_re(rt_re), .in_top_im(rt_im), .in_bot_re(rb_re), .in_bot_im(rb_im),
        .out_lab(ifft_lab),
        .out_top_re(it_re), .out_top_im(it_im), .out_bot_re(ib_re), .out_bot_im(ib_im));
    assign ifft_pair = {it_re, it_im, ib_re, ib_im};

    reg [AFTER_FFT_LAT-1:0] ipipe;
    always @(posedge clk)
        ipipe <= rst ? {AFTER_FFT_LAT{1'b0}} : {ipipe[AFTER_FFT_LAT-2:0], fft_valid};
    assign ifft_valid = ipipe[AFTER_FFT_LAT-1];

    // de-interleaving, crossed while a Y frame leaves the IFFT
    wire [S-1:0] ifft_phase = fft_phase - AFTER_FFT_LAT;
    dsd #(.W(16), .D(P)) deinterleave (
        .clk(clk), .rst(rst), .swap(ifft_phase[S-1]),
        .in_top_re(it_re), .in_top_im(it_im), .in_bot_re(ib_re), .in_bot_im(ib_im),
        .out_top_re(out_top_re), .out_top_im(out_top_im),
        .out_bot_re(out_bot_re), .out_bot_im(out_bot_im));

    reg [P-1:0] vpipe;
    always @(posedge clk) vpipe <= rst ? {P{1'b0}} : {vpipe[P-2:0], ifft_valid};
    assign out_valid = vpipe[P-1];
endmodule
