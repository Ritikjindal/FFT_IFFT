// First four ASAP inverse DIF stages. m advances every clock modulo N/2,
// including during drain. Outputs are internal W-bit values (normally 17).
module ifft_asap_abcd #(
    parameter N = 16,               // power of two, N >= 16
    parameter W = 17,
    parameter TW_W = 16,
    parameter TW_FILE = "vectors/twiddle_A_N16.mem"
) (
    input clk, rst, in_valid,
    input [$clog2(N/2)-1:0] m,
    input signed [W-1:0] in_top_re, in_top_im, in_bot_re, in_bot_im,
    output out_valid,
    output signed [W-1:0] out_top_re, out_top_im, out_bot_re, out_bot_im,
    output [$clog2(N/2)-1:0] out_slot
);
    localparam CB = $clog2(N/2);
    wire c_valid;
    wire [CB-1:0] c_slot;
    wire signed [W-1:0] ct_re, ct_im, cb_re, cb_im;
    wire signed [W-1:0] dt_re, dt_im, db_re, db_im;

    ifft_asap_abc #(.N(N), .W(W), .TW_W(TW_W), .TW_FILE(TW_FILE)) stages_abc (
        .clk(clk), .rst(rst), .in_valid(in_valid), .m(m),
        .in_top_re(in_top_re), .in_top_im(in_top_im), .in_bot_re(in_bot_re), .in_bot_im(in_bot_im),
        .out_valid(c_valid), .out_slot(c_slot),
        .out_top_re(ct_re), .out_top_im(ct_im), .out_bot_re(cb_re), .out_bot_im(cb_im));

    dsd #(.W(W), .D(4)) c_to_d (
        .clk(clk), .rst(rst), .swap(c_slot[2]),
        .in_top_re(ct_re), .in_top_im(ct_im), .in_bot_re(cb_re), .in_bot_im(cb_im),
        .out_top_re(dt_re), .out_top_im(dt_im), .out_bot_re(db_re), .out_bot_im(db_im));
    reg [3:0] valid_pipe;
    always @(posedge clk)
        valid_pipe <= rst ? 4'b0 : {valid_pipe[2:0], c_valid};
    assign out_valid = valid_pipe[3];
    // Slots advance on every clock. D is four slots behind C, modulo N/2.
    assign out_slot = c_slot - 4;

    genvar i;
    generate
        if (N == 16) begin : final_d
            butterfly #(.W(W), .SHIFT(0)) stage_d (
                .a_re(dt_re), .a_im(dt_im), .b_re(db_re), .b_im(db_im),
                .top_re(out_top_re), .top_im(out_top_im), .bot_re(out_bot_re), .bot_im(out_bot_im));
        end else begin : internal_d
            wire [CB-1:0] label;
            for (i = 0; i < CB; i = i + 1) begin : reverse_slot
                assign label[i] = out_slot[CB-1-i];
            end
            // Keep CB bits: k = 8 * (label modulo N/16).
            wire [CB-1:0] k = label << 3;
            stage #(.N(N), .W(W), .TW_W(TW_W), .TW_FILE(TW_FILE), .SHIFT(0), .INV(1)) stage_d (
                .k(k), .a_re(dt_re), .a_im(dt_im), .b_re(db_re), .b_im(db_im),
                .top_re(out_top_re), .top_im(out_top_im), .bot_re(out_bot_re), .bot_im(out_bot_im));
        end
    endgenerate
endmodule
