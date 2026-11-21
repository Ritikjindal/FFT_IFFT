// Complex multiply: data (W bits, Q2.15) times a constant (CW bits, Q1.15).
// Rounds away 15 fraction bits and saturates to W bits, same as cmult_q15 in the model.
module cmult #(
    parameter W  = 17,      // data width
    parameter CW = 16       // constant width (twiddle or H), Q1.15
) (
    input  signed [W-1:0]  a_re, a_im,
    input  signed [CW-1:0] w_re, w_im,
    output signed [W-1:0]  p_re, p_im
);
    localparam FRAC = CW - 1;
    localparam PW = W + CW + 1;
    localparam signed [PW-1:0] MAX  =  (1 <<< (W-1)) - 1;   //  65535
    localparam signed [PW-1:0] MIN  = -(1 <<< (W-1));       // -65536
    localparam signed [PW-1:0] HALF =   1 <<< (FRAC-1);     // 2^14, for rounding

    wire signed [W+CW-1:0] rr = a_re * w_re;
    wire signed [W+CW-1:0] ii = a_im * w_im;
    wire signed [W+CW-1:0] ri = a_re * w_im;
    wire signed [W+CW-1:0] ir = a_im * w_re;

    wire signed [PW-1:0] sum_re = rr - ii;
    wire signed [PW-1:0] sum_im = ri + ir;

    // round half up, then saturate
    wire signed [PW-1:0] sh_re = (sum_re + HALF) >>> FRAC;
    wire signed [PW-1:0] sh_im = (sum_im + HALF) >>> FRAC;

    assign p_re = (sh_re > MAX) ? MAX[W-1:0] : (sh_re < MIN) ? MIN[W-1:0] : sh_re[W-1:0];
    assign p_im = (sh_im > MAX) ? MAX[W-1:0] : (sh_im < MIN) ? MIN[W-1:0] : sh_im[W-1:0];
endmodule