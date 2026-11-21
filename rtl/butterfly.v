// Radix-2 butterfly without the twiddle: top = a + b, bottom = a - b.
// SHIFT = 1 (FFT): halve with round half up. SHIFT = 0 (IFFT): saturate to W bits.
module butterfly #(
    parameter W     = 17,   // data width inside the cascade (conventions v3)
    parameter SHIFT = 1     // 1 = FFT, 0 = IFFT
) (
    input  signed [W-1:0] a_re, a_im,
    input  signed [W-1:0] b_re, b_im,
    output signed [W-1:0] top_re, top_im,
    output signed [W-1:0] bot_re, bot_im
);
    localparam signed [W:0] MAX =  (1 <<< (W-1)) - 1;   //  65535 for W = 17
    localparam signed [W:0] MIN = -(1 <<< (W-1));       // -65536

    // one bit wider so the sum can't overflow
    wire signed [W:0] s_re = a_re + b_re;
    wire signed [W:0] s_im = a_im + b_im;
    wire signed [W:0] d_re = a_re - b_re;
    wire signed [W:0] d_im = a_im - b_im;

    function signed [W-1:0] fix(input signed [W:0] v);
        reg signed [W:0] r;
        begin
            if (SHIFT) begin
                r   = (v + 1) >>> 1;   // halve, round half up
                fix = r[W-1:0];
            end else begin
                if      (v > MAX) fix = MAX[W-1:0];
                else if (v < MIN) fix = MIN[W-1:0];
                else              fix = v[W-1:0];
            end
        end
    endfunction

    assign top_re = fix(s_re);
    assign top_im = fix(s_im);
    assign bot_re = fix(d_re);
    assign bot_im = fix(d_im);
endmodule