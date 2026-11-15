// rtl/fft.v
// 2-parallel radix-2 DIF FFT (Parhi / Ayinala folding, Fig. 2(a) and Fig. 3).
// Input: 2 samples per cycle, 16-bit, in the order of conventions.md.
// Output: 2 bins per cycle, 17-bit, bit-reversed order, one butterfly per cycle.
// out_lab: label m of the stage D butterfly whose result is on the outputs now
// (0 .. N/2-1, 0 on the first line of every frame). hmul.v uses it as its ROM address.
// Timing assumption: the first input arrives on the first cycle after reset,
// and frames follow back to back.
// This wrapper prepares the inputs and controls validity. core.v contains
// the processing stages and their interstage DSDs.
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

    // ---------------- stage A inputs and label, supplied to the shared core
    wire signed [W-1:0] prep_top_re, prep_top_im, prep_bot_re, prep_bot_im;
    wire [CB-1:0] stage_a_lab = cnt - start_of(0);

    // ---------------- input port: 16 bits -> 17 bits (sign extension)
    wire signed [W-1:0] it_re = {{(W-16){in_top_re[15]}}, in_top_re};
    wire signed [W-1:0] it_im = {{(W-16){in_top_im[15]}}, in_top_im};
    wire signed [W-1:0] ib_re = {{(W-16){in_bot_re[15]}}, in_bot_re};
    wire signed [W-1:0] ib_im = {{(W-16){in_bot_im[15]}}, in_bot_im};

    // ---------------- preprocessing DSD (N/4): turns arrival order into (x_i, x_i+N/2)
    dsd #(.W(W), .D(N/4)) pre (
        .clk(clk), .rst(rst), .swap(cnt[S-2]),        // crossed while arrival cycle bit is 1
        .in_top_re(it_re), .in_top_im(it_im), .in_bot_re(ib_re), .in_bot_im(ib_im),
        .out_top_re(prep_top_re), .out_top_im(prep_top_im),
        .out_bot_re(prep_bot_re), .out_bot_im(prep_bot_im));

    // ---------------- shared stage chain, configured for the forward FFT
    // core uses offsets from stage A, so its stage labels and output label
    // are identical to the old cnt - start_of(s) calculation.
    core #(.N(N), .W(W), .SHIFT(1), .INV(0), .TW_W(TW_W), .TW_FILE(TW_FILE)) datapath (
        .clk(clk), .rst(rst), .in_lab(stage_a_lab),
        .in_top_re(prep_top_re), .in_top_im(prep_top_im),
        .in_bot_re(prep_bot_re), .in_bot_im(prep_bot_im),
        .out_lab(out_lab),
        .out_top_re(out_top_re), .out_top_im(out_top_im),
        .out_bot_re(out_bot_re), .out_bot_im(out_bot_im));
endmodule
