// First five stages of the 64-point ASAP inverse. The two complex inputs
// come from hmul. m advances modulo 32 every clock, including during drain.
module ifft_asap_abcde #(
    parameter W = 17,
    parameter TW_W = 16,
    parameter TW_FILE = "vectors/twiddle_A_N64.mem"
) (
    input clk, rst, in_valid,
    input [4:0] m,
    input signed [W-1:0] in_top_re, in_top_im, in_bot_re, in_bot_im,
    output out_valid,
    output signed [W-1:0] out_top_re, out_top_im, out_bot_re, out_bot_im,
    output [4:0] out_slot
);
    wire d_valid;
    wire [4:0] d_slot;
    wire signed [W-1:0] dt_re, dt_im, db_re, db_im;
    wire signed [W-1:0] et_re, et_im, eb_re, eb_im;

    ifft_asap_abcd #(.N(64), .W(W), .TW_W(TW_W), .TW_FILE(TW_FILE)) stages_abcd (
        .clk(clk), .rst(rst), .in_valid(in_valid), .m(m),
        .in_top_re(in_top_re), .in_top_im(in_top_im), .in_bot_re(in_bot_re), .in_bot_im(in_bot_im),
        .out_valid(d_valid), .out_slot(d_slot),
        .out_top_re(dt_re), .out_top_im(dt_im), .out_bot_re(db_re), .out_bot_im(db_im));

    dsd #(.W(W), .D(8)) d_to_e (
        .clk(clk), .rst(rst), .swap(d_slot[3]),
        .in_top_re(dt_re), .in_top_im(dt_im), .in_bot_re(db_re), .in_bot_im(db_im),
        .out_top_re(et_re), .out_top_im(et_im), .out_bot_re(eb_re), .out_bot_im(eb_im));

    reg [7:0] valid_pipe;
    always @(posedge clk)
        valid_pipe <= rst ? 8'b0 : {valid_pipe[6:0], d_valid};
    assign out_valid = valid_pipe[7];
    assign out_slot = d_slot - 5'd8;  // D-to-E delay, modulo 32

    // k = 16 * (label mod 2). After bit reversal, label[0] is E's slot[4].
    wire [4:0] k = {out_slot[4], 4'b0000};
    stage #(.N(64), .W(W), .TW_W(TW_W), .TW_FILE(TW_FILE), .SHIFT(0), .INV(1)) stage_e (
        .k(k), .a_re(et_re), .a_im(et_im), .b_re(eb_re), .b_im(eb_im),
        .top_re(out_top_re), .top_im(out_top_im), .bot_re(out_bot_re), .bot_im(out_bot_im));
endmodule
