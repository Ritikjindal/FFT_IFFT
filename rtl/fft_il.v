// Two-channel FFT for Proposed II (paper Fig. 5). Top lane = x_n, bottom lane = y_n.
// A DSD of N/2 interleaves them into stage A pairs: an X frame (x_j, x_j+N/2),
// then a Y frame, every N cycles. After that it is the same core.v as fft.v.
// out_phase: 0 .. N/2-1 while X leaves, N/2 .. N-1 while Y leaves.
module fft_il #(
    parameter N       = 16,
    parameter W       = 17,
    parameter TW_W    = 16,
    parameter TW_FILE = ""
) (
    input                    clk,
    input                    rst,
    input                    in_valid,
    input  signed [15:0]     in_top_re, in_top_im,    // channel X sample
    input  signed [15:0]     in_bot_re, in_bot_im,    // channel Y sample
    output                   out_valid,
    output [$clog2(N/2)-1:0] out_lab,
    output [$clog2(N)-1:0]   out_phase,
    output signed [W-1:0]    out_top_re, out_top_im, out_bot_re, out_bot_im
);
    localparam S  = $clog2(N);
    localparam CB = $clog2(N/2);

    // N/4 + N/8 + ... + 1
    function integer core_latency(input integer size);
        integer s;
        begin
            core_latency = 0;
            for (s = 0; s < $clog2(size) - 1; s = s + 1)
                core_latency = core_latency + (size >> (s + 2));
        end
    endfunction

    localparam IL_DELAY = N / 2;
    localparam LAT      = IL_DELAY + core_latency(N);

    // counts one X/Y period (N cycles)
    reg [S-1:0] cnt;
    always @(posedge clk) cnt <= rst ? {S{1'b0}} : cnt + 1'b1;

    reg [LAT-1:0] vpipe;
    always @(posedge clk) vpipe <= rst ? {LAT{1'b0}} : {vpipe[LAT-2:0], in_valid};
    assign out_valid = vpipe[LAT-1];

    // 16 -> 17 bits
    wire signed [W-1:0] xt_re = {{(W-16){in_top_re[15]}}, in_top_re};
    wire signed [W-1:0] xt_im = {{(W-16){in_top_im[15]}}, in_top_im};
    wire signed [W-1:0] yb_re = {{(W-16){in_bot_re[15]}}, in_bot_re};
    wire signed [W-1:0] yb_im = {{(W-16){in_bot_im[15]}}, in_bot_im};

    // interleaving DSD, crossed in the second half of each period
    wire signed [W-1:0] at_re, at_im, ab_re, ab_im;
    dsd #(.W(W), .D(IL_DELAY)) interleave (
        .clk(clk), .rst(rst), .swap(cnt[S-1]),
        .in_top_re(xt_re), .in_top_im(xt_im), .in_bot_re(yb_re), .in_bot_im(yb_im),
        .out_top_re(at_re), .out_top_im(at_im), .out_bot_re(ab_re), .out_bot_im(ab_im));

    wire [CB-1:0] stage_a_lab = cnt - IL_DELAY;

    core #(.N(N), .W(W), .SHIFT(1), .INV(0), .TW_W(TW_W), .TW_FILE(TW_FILE)) datapath (
        .clk(clk), .rst(rst), .in_lab(stage_a_lab),
        .in_top_re(at_re), .in_top_im(at_im), .in_bot_re(ab_re), .in_bot_im(ab_im),
        .out_lab(out_lab),
        .out_top_re(out_top_re), .out_top_im(out_top_im),
        .out_bot_re(out_bot_re), .out_bot_im(out_bot_im));

    assign out_phase = cnt - LAT;
endmodule
