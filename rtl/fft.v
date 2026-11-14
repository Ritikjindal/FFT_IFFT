// rtl/fft.v
// 2-parallel radix-2 DIF FFT (Parhi / Ayinala folding, Fig. 2(a) and Fig. 3).
// Input: 2 samples per cycle, 16-bit, in the order of conventions.md.
// Output: 2 bins per cycle, 17-bit, bit-reversed order, one butterfly per cycle.
// out_lab: label m of the stage D butterfly whose result is on the outputs now
// (0 .. N/2-1, 0 on the first line of every frame). hmul.v uses it as its ROM address.
// Timing assumption: the first input arrives on the first cycle after reset,
// and frames follow back to back.
module fft #(
    parameter N       = 16,                           // FFT size
    parameter W       = 17,                           // inside data width
    parameter TW_W    = 16,                           // twiddle width
    parameter TW_FILE = "vectors/twiddle_A_N16.mem"   // full twiddle table
) (
    input                 clk,
    input                 rst,
    input                 in_valid,
    input  signed [15:0]  in_top_re, in_top_im, in_bot_re, in_bot_im,
    output                out_valid,
    output [$clog2(N/2)-1:0] out_lab,                 // stage D label of the current output
    output signed [W-1:0] out_top_re, out_top_im, out_bot_re, out_bot_im
);
    localparam S  = $clog2(N);                        // number of stages: 4
    localparam CB = $clog2(N/2);                      // counter bits: 3 (counts 0..7)

    // cycle at which stage s runs its butterfly 0: N/4, then + N/8, + N/16, ..., + 1
    function integer start_of(input integer s);
        integer j;
        begin
            start_of = N / 4;
            for (j = 0; j < s; j = j + 1) start_of = start_of + (N >> (j + 2));
        end
    endfunction
    localparam LAT = start_of(S - 1);   // the design's CLAIM for the first output cycle
                                        // (drives out_valid only). tb_fft measures the
                                        // real latency from the data and checks this.

    // ---------------- the controller: one counter for everything
    reg [CB-1:0] cnt;
    always @(posedge clk) cnt <= rst ? {CB{1'b0}} : cnt + 1'b1;

    // ---------------- out_valid: in_valid delayed by LAT cycles
    reg [LAT-1:0] vpipe;
    always @(posedge clk) vpipe <= rst ? {LAT{1'b0}} : {vpipe[LAT-2:0], in_valid};
    assign out_valid = vpipe[LAT-1];

    // ---------------- out_lab: the same label stage D computes (g[S-1].lab), from the same counter
    assign out_lab = cnt - LAT;

    // ---------------- data between blocks: x = into stage s, y = out of stage s
    wire signed [W-1:0] xt_re [0:S-1];  wire signed [W-1:0] xt_im [0:S-1];
    wire signed [W-1:0] xb_re [0:S-1];  wire signed [W-1:0] xb_im [0:S-1];
    wire signed [W-1:0] yt_re [0:S-1];  wire signed [W-1:0] yt_im [0:S-1];
    wire signed [W-1:0] yb_re [0:S-1];  wire signed [W-1:0] yb_im [0:S-1];

    // ---------------- input port: 16 bits -> 17 bits (sign extension)
    wire signed [W-1:0] it_re = {{(W-16){in_top_re[15]}}, in_top_re};
    wire signed [W-1:0] it_im = {{(W-16){in_top_im[15]}}, in_top_im};
    wire signed [W-1:0] ib_re = {{(W-16){in_bot_re[15]}}, in_bot_re};
    wire signed [W-1:0] ib_im = {{(W-16){in_bot_im[15]}}, in_bot_im};

    // ---------------- preprocessing DSD (N/4): turns arrival order into (x_i, x_i+N/2)
    dsd #(.W(W), .D(N/4)) pre (
        .clk(clk), .rst(rst), .swap(cnt[S-2]),        // crossed while arrival cycle bit is 1
        .in_top_re(it_re), .in_top_im(it_im), .in_bot_re(ib_re), .in_bot_im(ib_im),
        .out_top_re(xt_re[0]), .out_top_im(xt_im[0]),
        .out_bot_re(xb_re[0]), .out_bot_im(xb_im[0]));

    // ---------------- the stages, and the DSD after each one
    genvar s;
    generate
        for (s = 0; s < S; s = s + 1) begin : g
            localparam integer ST   = start_of(s);    // 4, 8, 10, 11
            localparam integer SPAN = N >> (s + 1);   // pair distance: 8, 4, 2, 1

            wire [CB-1:0] lab = cnt - ST;             // which butterfly stage s runs now
            wire [CB-1:0] k   = (lab & (SPAN - 1)) << s;   // k = (label mod span) * 2^s

            stage #(.W(W), .SHIFT(1), .INV(0), .N(N), .TW_W(TW_W), .TW_FILE(TW_FILE)) st (
                .a_re(xt_re[s]), .a_im(xt_im[s]), .b_re(xb_re[s]), .b_im(xb_im[s]), .k(k),
                .top_re(yt_re[s]), .top_im(yt_im[s]), .bot_re(yb_re[s]), .bot_im(yb_im[s]));

            if (s < S - 1) begin : link
                localparam integer D = N >> (s + 2);  // DSD sizes: 4, 2, 1
                dsd #(.W(W), .D(D)) dl (
                    .clk(clk), .rst(rst), .swap(lab[$clog2(D)]),   // your Q2 rule
                    .in_top_re(yt_re[s]), .in_top_im(yt_im[s]),
                    .in_bot_re(yb_re[s]), .in_bot_im(yb_im[s]),
                    .out_top_re(xt_re[s+1]), .out_top_im(xt_im[s+1]),
                    .out_bot_re(xb_re[s+1]), .out_bot_im(xb_im[s+1]));
            end
        end
    endgenerate

    // ---------------- output: straight from the last stage
    assign out_top_re = yt_re[S-1];  assign out_top_im = yt_im[S-1];
    assign out_bot_re = yb_re[S-1];  assign out_bot_im = yb_im[S-1];
endmodule