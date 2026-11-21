// The paper's ASAP IFFT (Eq. 3): every stage runs its butterflies in bit-reversed
// order, DSD sizes 1, 2, ..., N/4. m is fft.v's out_lab. Not normalised.
module ifft_asap_core #(
    parameter N = 16,
    parameter W = 17,
    parameter TW_W = 16,
    parameter TW_FILE = ""
) (
    input clk, rst, in_valid,
    input [$clog2(N/2)-1:0] m,
    input signed [W-1:0] in_top_re, in_top_im, in_bot_re, in_bot_im,
    output out_valid,
    output signed [W-1:0] out_top_re, out_top_im, out_bot_re, out_bot_im
);
    localparam STAGES = $clog2(N);
    localparam SLOT_BITS = $clog2(N/2);
    localparam LATENCY = N/2 - 1;  // 1 + 2 + 4 + ... + N/4
    wire signed [W-1:0] top_re [0:STAGES-1], top_im [0:STAGES-1];
    wire signed [W-1:0] bot_re [0:STAGES-1], bot_im [0:STAGES-1];
    assign top_re[0] = in_top_re; assign top_im[0] = in_top_im;
    assign bot_re[0] = in_bot_re; assign bot_im[0] = in_bot_im;

    reg [LATENCY-1:0] valid_pipe;
    always @(posedge clk)
        valid_pipe <= rst ? {LATENCY{1'b0}} : {valid_pipe[LATENCY-2:0], in_valid};
    assign out_valid = valid_pipe[LATENCY-1];

    genvar s, i;
    generate
        if (N < 16 || N > 1024 || (N & (N - 1)) != 0) begin : unsupported_size
            initial $fatal(1, "N=%0d must be a power of two from 16 through 1024", N);
        end
        for (s = 0; s < STAGES; s = s + 1) begin : g
            if (s == STAGES-1) begin : last
                // twiddle is always W^0 here, so no multiplier
                butterfly #(.W(W), .SHIFT(0)) bf (
                    .a_re(top_re[s]), .a_im(top_im[s]), .b_re(bot_re[s]), .b_im(bot_im[s]),
                    .top_re(out_top_re), .top_im(out_top_im), .bot_re(out_bot_re), .bot_im(out_bot_im));
            end else begin : folded
                localparam D = 1 << s;
                // delays before this stage add up to D-1; slot t runs butterfly bitrev(t)
                wire [SLOT_BITS-1:0] slot = m - (D-1);
                wire [SLOT_BITS-1:0] label;
                for (i = 0; i < SLOT_BITS; i = i + 1) begin : reverse_slot
                    assign label[i] = slot[SLOT_BITS-1-i];
                end
                wire [SLOT_BITS-1:0] k = label << s;
                wire signed [W-1:0] yt_re, yt_im, yb_re, yb_im;
                stage #(.W(W), .SHIFT(0), .INV(1), .N(N), .TW_W(TW_W), .TW_FILE(TW_FILE)) st (
                    .k(k), .a_re(top_re[s]), .a_im(top_im[s]), .b_re(bot_re[s]), .b_im(bot_im[s]),
                    .top_re(yt_re), .top_im(yt_im), .bot_re(yb_re), .bot_im(yb_im));
                dsd #(.W(W), .D(D)) link (
                    .clk(clk), .rst(rst), .swap(slot[s]),
                    .in_top_re(yt_re), .in_top_im(yt_im), .in_bot_re(yb_re), .in_bot_im(yb_im),
                    .out_top_re(top_re[s+1]), .out_top_im(top_im[s+1]),
                    .out_bot_re(bot_re[s+1]), .out_bot_im(bot_im[s+1]));
            end
        end
    endgenerate
endmodule
