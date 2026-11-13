// rtl/dsd.v
// Delay-switch-delay: D registers on the bottom input, a 2x2 switch,
// D registers on the top output.
// Paths: top->top D, top->bottom 0, bottom->bottom D, bottom->top 2D.
module dsd #(
    parameter W = 17,                  // data width (conventions v3)
    parameter D = 4                    // delay in each register bank
) (
    input                  clk,
    input                  rst,        // synchronous, active high
    input                  swap,      // 0 = straight, 1 = crossed
    input  signed [W-1:0]  in_top_re, in_top_im,
    input  signed [W-1:0]  in_bot_re, in_bot_im,
    output signed [W-1:0]  out_top_re, out_top_im,
    output signed [W-1:0]  out_bot_re, out_bot_im
);
    // bank 1: bottom input, D registers deep
    reg signed [W-1:0] b_re [0:D-1];
    reg signed [W-1:0] b_im [0:D-1];
    // bank 2: top output, D registers deep
    reg signed [W-1:0] t_re [0:D-1];
    reg signed [W-1:0] t_im [0:D-1];

    // the switch: no clock, it just picks
    wire signed [W-1:0] bd_re = b_re[D-1];             // bottom input, D cycles old
    wire signed [W-1:0] bd_im = b_im[D-1];
    wire signed [W-1:0] sw_top_re = swap ? bd_re     : in_top_re;
    wire signed [W-1:0] sw_top_im = swap ? bd_im     : in_top_im;
    wire signed [W-1:0] sw_bot_re = swap ? in_top_re : bd_re;
    wire signed [W-1:0] sw_bot_im = swap ? in_top_im : bd_im;

    integer k;
    always @(posedge clk) begin
        if (rst) begin
            for (k = 0; k < D; k = k + 1) begin
                b_re[k] <= 0; b_im[k] <= 0;
                t_re[k] <= 0; t_im[k] <= 0;
            end
        end else begin
            b_re[0] <= in_bot_re;  b_im[0] <= in_bot_im;    // into bank 1
            t_re[0] <= sw_top_re;  t_im[0] <= sw_top_im;    // into bank 2
            for (k = 1; k < D; k = k + 1) begin             // shift both banks
                b_re[k] <= b_re[k-1]; b_im[k] <= b_im[k-1];
                t_re[k] <= t_re[k-1]; t_im[k] <= t_im[k-1];
            end
        end
    end

    assign out_top_re = t_re[D-1];      // top output: after bank 2
    assign out_top_im = t_im[D-1];
    assign out_bot_re = sw_bot_re;      // bottom output: straight from the switch
    assign out_bot_im = sw_bot_im;
endmodule