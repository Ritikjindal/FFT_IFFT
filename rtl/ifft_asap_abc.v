// First three ASAP inverse DIF stages, for power-of-two N >= 8.
// Same continuous stream as ifft_asap_ab: m accompanies the hmul pair and
// advances even while the pipeline drains. Output is internal W-bit data.
module ifft_asap_abc #(
    parameter N = 16,
    parameter W = 17,
    parameter TW_W = 16,
    parameter TW_FILE = "vectors/twiddle_A_N16.mem"
) (
    input clk, rst, in_valid,
    input [$clog2(N/2)-1:0] m,
    input signed [W-1:0] in_top_re, in_top_im, in_bot_re, in_bot_im,
    output out_valid,
    output signed [W-1:0] out_top_re, out_top_im, out_bot_re, out_bot_im,
    output [$clog2(N/2)-1:0] out_slot   // C's slot, aligned with its output
);
    localparam CB = $clog2(N/2);
    wire b_valid;
    wire [CB-1:0] b_slot;
    wire signed [W-1:0] bt_re, bt_im, bb_re, bb_im;
    wire signed [W-1:0] ct_re, ct_im, cb_re, cb_im;

    ifft_asap_ab #(.N(N), .W(W), .TW_W(TW_W), .TW_FILE(TW_FILE)) stages_ab (
        .clk(clk), .rst(rst), .in_valid(in_valid), .m(m),
        .in_top_re(in_top_re), .in_top_im(in_top_im),
        .in_bot_re(in_bot_re), .in_bot_im(in_bot_im),
        .out_valid(b_valid), .out_slot(b_slot),
        .out_top_re(bt_re), .out_top_im(bt_im), .out_bot_re(bb_re), .out_bot_im(bb_im));

    // Two straight slots then two crossed slots bring B's operands together.
    dsd #(.W(W), .D(2)) b_to_c (
        .clk(clk), .rst(rst), .swap(b_slot[1]),
        .in_top_re(bt_re), .in_top_im(bt_im), .in_bot_re(bb_re), .in_bot_im(bb_im),
        .out_top_re(ct_re), .out_top_im(ct_im), .out_bot_re(cb_re), .out_bot_im(cb_im));

    reg [CB-1:0] slot_d1, c_slot;
    reg [1:0] valid_pipe;
    always @(posedge clk) begin
        slot_d1    <= rst ? {CB{1'b0}} : b_slot;
        c_slot     <= rst ? {CB{1'b0}} : slot_d1;
        valid_pipe <= rst ? 2'b00 : {valid_pipe[0], b_valid};
    end
    assign out_valid = valid_pipe[1];
    assign out_slot = c_slot;

    // Stage C uses k = 4 * (label modulo N/8). The CB-bit shift drops
    // the two group-select bits after reversing the slot into a label.
    wire [CB-1:0] c_label;
    genvar i;
    generate
        for (i = 0; i < CB; i = i + 1) begin : reverse_slot
            assign c_label[i] = c_slot[CB-1-i];
        end
    endgenerate
    wire [CB-1:0] c_k = c_label << 2;
    stage #(.N(N), .W(W), .TW_W(TW_W), .TW_FILE(TW_FILE), .SHIFT(0), .INV(1)) stage_c (
        .k(c_k), .a_re(ct_re), .a_im(ct_im), .b_re(cb_re), .b_im(cb_im),
        .top_re(out_top_re), .top_im(out_top_im), .bot_re(out_bot_re), .bot_im(out_bot_im));
endmodule
