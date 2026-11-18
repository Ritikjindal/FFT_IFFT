// Unnormalized two-lane ASAP inverse, before the wrapper's Q1.15 clamp.
// m is fft.out_lab for the current hmul pair. It advances modulo N/2 on
// every clock, including fill and drain; in_valid marks data, not a stall.
module ifft_asap_core #(
    parameter N = 16,
    parameter W = 17,
    parameter TW_W = 16,
    parameter TW_FILE = (N == 64 ? "vectors/twiddle_A_N64.mem" : "vectors/twiddle_A_N16.mem")
) (
    input clk, rst, in_valid,
    input [$clog2(N/2)-1:0] m,
    input signed [W-1:0] in_top_re, in_top_im, in_bot_re, in_bot_im,
    output out_valid,
    output signed [W-1:0] out_top_re, out_top_im, out_bot_re, out_bot_im
);
    localparam STAGES = $clog2(N);
    localparam SLOT_BITS = $clog2(N/2);
    localparam LATENCY = N/2 - 1;  // sum of interstage delays: 1 + 2 + 4 + ...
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
        if (N != 16 && N != 64) begin : unsupported_size
            initial $fatal(1, "ifft_asap_core supports N=16 or N=64");
        end
        for (s = 0; s < STAGES; s = s + 1) begin : g
            if (s == STAGES-1) begin : last
                // Final-stage exponent is always zero, so the difference passes directly.
                butterfly #(.W(W), .SHIFT(0)) bf (
                    .a_re(top_re[s]), .a_im(top_im[s]), .b_re(bot_re[s]), .b_im(bot_im[s]),
                    .top_re(out_top_re), .top_im(out_top_im), .bot_re(out_bot_re), .bot_im(out_bot_im));
            end else begin : folded
                localparam D = 1 << s;
                // All preceding delays add to D-1. Subtraction wraps modulo N/2.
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
