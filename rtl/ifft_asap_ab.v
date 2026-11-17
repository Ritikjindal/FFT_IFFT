// First two ASAP inverse DIF stages. m is the FFT output slot accompanying
// the hmul pair. It advances every clock, including the drain after a frame.
// For continuous frames, stage B produces its first pair one clock after A.
module ifft_asap_ab #(
    parameter N = 16,              // power of two, N >= 4
    parameter W = 17,
    parameter TW_W = 16,
    parameter TW_FILE = "vectors/twiddle_A_N16.mem"
) (
    input clk, rst, in_valid,
    input [$clog2(N/2)-1:0] m,
    input signed [W-1:0] in_top_re, in_top_im, in_bot_re, in_bot_im,
    output reg out_valid,
    output signed [W-1:0] out_top_re, out_top_im, out_bot_re, out_bot_im,
    output [$clog2(N/2)-1:0] out_slot   // B's slot, aligned with the output pair
);
    localparam CB = $clog2(N/2);
    wire signed [W-1:0] at_re, at_im, ab_re, ab_im;
    wire signed [W-1:0] bt_re, bt_im, bb_re, bb_im;

    ifft_asap_stage_a #(.N(N), .W(W), .TW_W(TW_W), .TW_FILE(TW_FILE)) stage_a (
        .m(m), .in_top_re(in_top_re), .in_top_im(in_top_im),
        .in_bot_re(in_bot_re), .in_bot_im(in_bot_im),
        .out_top_re(at_re), .out_top_im(at_im), .out_bot_re(ab_re), .out_bot_im(ab_im));

    // Successive A slots supply the two top values for one B butterfly,
    // then the two bottom values for the next. Switch on odd A slots.
    dsd #(.W(W), .D(1)) a_to_b (
        .clk(clk), .rst(rst), .swap(m[0]),
        .in_top_re(at_re), .in_top_im(at_im), .in_bot_re(ab_re), .in_bot_im(ab_im),
        .out_top_re(bt_re), .out_top_im(bt_im), .out_bot_re(bb_re), .out_bot_im(bb_im));

    reg [CB-1:0] b_slot;
    assign out_slot = b_slot;
    always @(posedge clk) begin
        b_slot    <= rst ? {CB{1'b0}} : m;
        out_valid <= rst ? 1'b0 : in_valid;
    end

    // Stage B exponent = 2 * (butterfly label modulo N/4). Keeping CB
    // bits in the shift discards the label's high (group-select) bit.
    wire [CB-1:0] b_label;
    genvar i;
    generate
        for (i = 0; i < CB; i = i + 1) begin : reverse_slot
            assign b_label[i] = b_slot[CB-1-i];
        end
    endgenerate
    wire [CB-1:0] b_k = b_label << 1;
    stage #(.N(N), .W(W), .TW_W(TW_W), .TW_FILE(TW_FILE), .SHIFT(0), .INV(1)) stage_b (
        .k(b_k), .a_re(bt_re), .a_im(bt_im), .b_re(bb_re), .b_im(bb_im),
        .top_re(out_top_re), .top_im(out_top_im), .bot_re(out_bot_re), .bot_im(out_bot_im));
endmodule
