// Complete ASAP inverse for N=16 or N=64. The hmul slot m advances
// modulo N/2 every clock, including drain. Output slot j carries
// y[j] and y[j+N/2], both signed Q1.15.
module ifft_asap #(
    parameter W = 17,               // internal width, W >= 16
    parameter TW_W = 16,
    parameter TW_FILE = "",         // empty selects the matching project ROM
    parameter N = 16
) (
    input clk, rst, in_valid,
    input [$clog2(N/2)-1:0] m,
    input signed [W-1:0] in_top_re, in_top_im, in_bot_re, in_bot_im,
    output out_valid,
    output signed [15:0] out_top_re, out_top_im, out_bot_re, out_bot_im
);
    wire signed [W-1:0] yt_re, yt_im, yb_re, yb_im;

    localparam TW_ROM = TW_FILE != "" ? TW_FILE :
                        (N == 64 ? "vectors/twiddle_A_N64.mem" : "vectors/twiddle_A_N16.mem");
    generate
        if (N == 16) begin : inverse_16
            ifft_asap_abcd #(.N(16), .W(W), .TW_W(TW_W), .TW_FILE(TW_ROM)) stages_abcd (
                .clk(clk), .rst(rst), .in_valid(in_valid), .m(m),
                .in_top_re(in_top_re), .in_top_im(in_top_im), .in_bot_re(in_bot_re), .in_bot_im(in_bot_im),
                .out_valid(out_valid), .out_slot(),
                .out_top_re(yt_re), .out_top_im(yt_im), .out_bot_re(yb_re), .out_bot_im(yb_im));
        end else if (N == 64) begin : inverse_64
            wire e_valid;
            wire [4:0] e_slot;
            wire signed [W-1:0] et_re, et_im, eb_re, eb_im;
            wire signed [W-1:0] ft_re, ft_im, fb_re, fb_im;
            ifft_asap_abcde #(.W(W), .TW_W(TW_W), .TW_FILE(TW_ROM)) stages_abcde (
                .clk(clk), .rst(rst), .in_valid(in_valid), .m(m),
                .in_top_re(in_top_re), .in_top_im(in_top_im), .in_bot_re(in_bot_re), .in_bot_im(in_bot_im),
                .out_valid(e_valid), .out_slot(e_slot),
                .out_top_re(et_re), .out_top_im(et_im), .out_bot_re(eb_re), .out_bot_im(eb_im));
            dsd #(.W(W), .D(16)) e_to_f (
                .clk(clk), .rst(rst), .swap(e_slot[4]),
                .in_top_re(et_re), .in_top_im(et_im), .in_bot_re(eb_re), .in_bot_im(eb_im),
                .out_top_re(ft_re), .out_top_im(ft_im), .out_bot_re(fb_re), .out_bot_im(fb_im));
            reg [15:0] valid_pipe;
            always @(posedge clk)
                valid_pipe <= rst ? 16'b0 : {valid_pipe[14:0], e_valid};
            assign out_valid = valid_pipe[15];

            // Final-stage pairs are adjacent graph positions; every twiddle is unity.
            butterfly #(.W(W), .SHIFT(0)) stage_f (
                .a_re(ft_re), .a_im(ft_im), .b_re(fb_re), .b_im(fb_im),
                .top_re(yt_re), .top_im(yt_im), .bot_re(yb_re), .bot_im(yb_im));
        end else begin : unsupported_size
            initial $fatal(1, "ifft_asap supports N=16 or N=64");
        end
    endgenerate

    // Same Q1.15 port conversion as ifft_naive. Keep the fractional bits.
    function signed [15:0] sat16(input signed [W-1:0] value);
        begin
            if      (value > 32767)  sat16 = 16'sh7fff;
            else if (value < -32768) sat16 = 16'sh8000;
            else                     sat16 = value[15:0];
        end
    endfunction
    assign out_top_re = sat16(yt_re);  assign out_top_im = sat16(yt_im);
    assign out_bot_re = sat16(yb_re);  assign out_bot_im = sat16(yb_im);
endmodule
