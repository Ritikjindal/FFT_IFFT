// 2-parallel radix-2 DIF FFT (paper Fig. 3): pre-DSD + core.v.
// In: 2 samples/cycle, 16-bit, input order from conventions.md. Out: 17-bit, bit-reversed.
// out_lab = label of the last-stage butterfly on the outputs (H ROM address for hmul.v).
// First input on the first cycle after reset, frames back to back.
module fft #(
    parameter N       = 16,
    parameter W       = 17,
    parameter TW_W    = 16,
    parameter TW_FILE = "vectors/twiddle_A_N16.mem"
) (
    input                 clk,
    input                 rst,
    input                 in_valid,
    input  signed [15:0]  in_top_re, in_top_im, in_bot_re, in_bot_im,
    output                out_valid,
    output [$clog2(N/2)-1:0] out_lab,
    output signed [W-1:0] out_top_re, out_top_im, out_bot_re, out_bot_im
);
    localparam S  = $clog2(N);
    localparam CB = $clog2(N/2);

    // first cycle of stage s: N/4, then + N/8, + N/16, ..., + 1
    function integer start_of(input integer s);
        integer j;
        begin
            start_of = N / 4;
            for (j = 0; j < s; j = j + 1) start_of = start_of + (N >> (j + 2));
        end
    endfunction
    localparam LAT = start_of(S - 1);   // only drives out_valid; tb_fft checks it against the data

    reg [CB-1:0] cnt;
    always @(posedge clk) cnt <= rst ? {CB{1'b0}} : cnt + 1'b1;

    reg [LAT-1:0] vpipe;
    always @(posedge clk) vpipe <= rst ? {LAT{1'b0}} : {vpipe[LAT-2:0], in_valid};
    assign out_valid = vpipe[LAT-1];

    wire signed [W-1:0] prep_top_re, prep_top_im, prep_bot_re, prep_bot_im;
    wire [CB-1:0] stage_a_lab = cnt - start_of(0);

    // 16 -> 17 bits
    wire signed [W-1:0] it_re = {{(W-16){in_top_re[15]}}, in_top_re};
    wire signed [W-1:0] it_im = {{(W-16){in_top_im[15]}}, in_top_im};
    wire signed [W-1:0] ib_re = {{(W-16){in_bot_re[15]}}, in_bot_re};
    wire signed [W-1:0] ib_im = {{(W-16){in_bot_im[15]}}, in_bot_im};

    // pre-DSD (N/4): pairs up (x_i, x_i+N/2) for stage A
    dsd #(.W(W), .D(N/4)) pre (
        .clk(clk), .rst(rst), .swap(cnt[S-2]),
        .in_top_re(it_re), .in_top_im(it_im), .in_bot_re(ib_re), .in_bot_im(ib_im),
        .out_top_re(prep_top_re), .out_top_im(prep_top_im),
        .out_bot_re(prep_bot_re), .out_bot_im(prep_bot_im));

    core #(.N(N), .W(W), .SHIFT(1), .INV(0), .TW_W(TW_W), .TW_FILE(TW_FILE)) datapath (
        .clk(clk), .rst(rst), .in_lab(stage_a_lab),
        .in_top_re(prep_top_re), .in_top_im(prep_top_im),
        .in_bot_re(prep_bot_re), .in_bot_im(prep_bot_im),
        .out_lab(out_lab),
        .out_top_re(out_top_re), .out_top_im(out_top_im),
        .out_bot_re(out_bot_re), .out_bot_im(out_bot_im));
endmodule
