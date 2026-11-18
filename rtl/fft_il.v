// rtl/fft_il.v
// Two-channel interleaved FFT (Proposed II front end, Fig. 5 top of the paper).
//
// Input: one sample of each channel per clock.
//   top lane    = channel X sample x_n
//   bottom lane = channel Y sample y_n
// A DSD with N/2 delays (channel interleaving) turns this into stage A pairs:
//   cycles N/2 .. N-1 : (x_j, x_j+N/2), channel X frame
//   cycles N   .. 3N/2-1: (y_j, y_j+N/2), channel Y frame
// and so on, every N cycles. From there it is the same core.v as the
// single-channel FFT; the core never knows which channel a frame belongs to.
//
// Output: pairs in stage-D label order, X frame (N/2 pairs) then Y frame.
// out_phase is the position of the current output pair inside the N-cycle
// period: 0 .. N/2-1 is channel X, N/2 .. N-1 is channel Y, and its low bits
// equal out_lab. Downstream blocks use it to know which channel is passing.
//
// Streaming contract (same as fft.v): x_0 and y_0 arrive on the first clock
// after synchronous reset, then one sample per channel every clock, no stalls.
// in_valid marks the stream and its end; it is not a clock enable.
module fft_il #(
    parameter N       = 16,
    parameter W       = 17,
    parameter TW_W    = 16,
    parameter TW_FILE = ""                            // empty: project ROM for N
) (
    input                    clk,
    input                    rst,                     // synchronous, active high
    input                    in_valid,
    input  signed [15:0]     in_top_re, in_top_im,    // channel X sample
    input  signed [15:0]     in_bot_re, in_bot_im,    // channel Y sample
    output                   out_valid,
    output [$clog2(N/2)-1:0] out_lab,                 // stage D label of the output pair
    output [$clog2(N)-1:0]   out_phase,               // position in the X/Y period
    output signed [W-1:0]    out_top_re, out_top_im, out_bot_re, out_bot_im
);
    localparam S  = $clog2(N);
    localparam CB = $clog2(N/2);

    // core.v's delay from stage A to stage D: N/4 + N/8 + ... + 1
    function integer core_latency(input integer size);
        integer s;
        begin
            core_latency = 0;
            for (s = 0; s < $clog2(size) - 1; s = s + 1)
                core_latency = core_latency + (size >> (s + 2));
        end
    endfunction

    localparam IL_DELAY = N / 2;                      // the interleaving DSD's delay
    localparam LAT      = IL_DELAY + core_latency(N); // first output pair, cycles after x_0

    // cycle counter, one full X/Y period (N cycles)
    reg [S-1:0] cnt;
    always @(posedge clk) cnt <= rst ? {S{1'b0}} : cnt + 1'b1;

    reg [LAT-1:0] vpipe;
    always @(posedge clk) vpipe <= rst ? {LAT{1'b0}} : {vpipe[LAT-2:0], in_valid};
    assign out_valid = vpipe[LAT-1];

    // 16 -> 17 bits, sign extension (conventions.md)
    wire signed [W-1:0] xt_re = {{(W-16){in_top_re[15]}}, in_top_re};
    wire signed [W-1:0] xt_im = {{(W-16){in_top_im[15]}}, in_top_im};
    wire signed [W-1:0] yb_re = {{(W-16){in_bot_re[15]}}, in_bot_re};
    wire signed [W-1:0] yb_im = {{(W-16){in_bot_im[15]}}, in_bot_im};

    // Channel interleaving. Crossed during the second half of each period:
    //  first half : top input goes into the delay bank, bottom output = Y delayed N/2
    //  second half: bottom output = x_n now (pairs with x_n-N/2 leaving the top),
    //               and y_n-N/2 moves into the top bank for the Y frame
    wire signed [W-1:0] at_re, at_im, ab_re, ab_im;
    dsd #(.W(W), .D(IL_DELAY)) interleave (
        .clk(clk), .rst(rst), .swap(cnt[S-1]),
        .in_top_re(xt_re), .in_top_im(xt_im), .in_bot_re(yb_re), .in_bot_im(yb_im),
        .out_top_re(at_re), .out_top_im(at_im), .out_bot_re(ab_re), .out_bot_im(ab_im));

    // stage A's first pair (x_0, x_N/2) is ready N/2 cycles after x_0
    wire [CB-1:0] stage_a_lab = cnt - IL_DELAY;

    core #(.N(N), .W(W), .SHIFT(1), .INV(0), .TW_W(TW_W), .TW_FILE(TW_FILE)) datapath (
        .clk(clk), .rst(rst), .in_lab(stage_a_lab),
        .in_top_re(at_re), .in_top_im(at_im), .in_bot_re(ab_re), .in_bot_im(ab_im),
        .out_lab(out_lab),
        .out_top_re(out_top_re), .out_top_im(out_top_im),
        .out_bot_re(out_bot_re), .out_bot_im(out_bot_im));

    assign out_phase = cnt - LAT;
endmodule
