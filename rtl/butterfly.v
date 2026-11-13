// rtl/butterfly.v
// One radix-2 DIF butterfly, without the twiddle multiply (that's cmult.v tomorrow).
//   top    = a + b
//   bottom = a - b
// SHIFT = 1 (FFT):  both results halved with rounding: (v + 1) >>> 1
// SHIFT = 0 (IFFT): no halving, just clamped to W bits
module butterfly #(
    parameter W     = 17,   // data width inside the cascade (conventions v3)
    parameter SHIFT = 1     // 1 = FFT, 0 = IFFT
) (
    input  signed [W-1:0] a_re, a_im,
    input  signed [W-1:0] b_re, b_im,
    output signed [W-1:0] top_re, top_im,
    output signed [W-1:0] bot_re, bot_im
);
    // largest and smallest W-bit values, stored W+1 bits wide
    localparam signed [W:0] MAX =  (1 <<< (W-1)) - 1;   //  65535 for W = 17
    localparam signed [W:0] MIN = -(1 <<< (W-1));       // -65536

    // step 1: add and subtract, W+1 bits wide so nothing is lost
    wire signed [W:0] s_re = a_re + b_re;
    wire signed [W:0] s_im = a_im + b_im;
    wire signed [W:0] d_re = a_re - b_re;
    wire signed [W:0] d_im = a_im - b_im;

    // step 2: bring a W+1-bit result back to W bits
    function signed [W-1:0] fix(input signed [W:0] v);
        reg signed [W:0] r;
        begin
            if (SHIFT) begin
                r   = (v + 1) >>> 1;   // halve, round half up
                fix = r[W-1:0];        // always fits, see note below
            end else begin
                if      (v > MAX) fix = MAX[W-1:0];   // too big: clamp
                else if (v < MIN) fix = MIN[W-1:0];   // too small: clamp
                else              fix = v[W-1:0];     // fits: keep it
            end
        end
    endfunction

    assign top_re = fix(s_re);
    assign top_im = fix(s_im);
    assign bot_re = fix(d_re);
    assign bot_im = fix(d_im);
endmodule