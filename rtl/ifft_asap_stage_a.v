// First inverse DIF stage, driven directly by hmul's two output lanes.
// m is fft.out_lab for the same pair. The FFT emits bins (j, j+N/2),
// where j = bit_reverse(m). Stage A uses twiddle exponent j.
// Combinational: the upstream valid applies to the outputs in the same cycle.
module ifft_asap_stage_a #(
    parameter N       = 16,      // power of two, N >= 4
    parameter W       = 17,
    parameter TW_W    = 16,
    parameter TW_FILE = "vectors/twiddle_A_N16.mem"
) (
    input  [$clog2(N/2)-1:0] m,
    input  signed [W-1:0] in_top_re, in_top_im, in_bot_re, in_bot_im,
    output signed [W-1:0] out_top_re, out_top_im, out_bot_re, out_bot_im
);
    localparam CB = $clog2(N/2);
    wire [CB-1:0] k;
    genvar i;
    generate
        for (i = 0; i < CB; i = i + 1) begin : reverse_slot
            assign k[i] = m[CB-1-i];
        end
    endgenerate

    stage #(.N(N), .W(W), .TW_W(TW_W), .TW_FILE(TW_FILE), .SHIFT(0), .INV(1)) st (
        .k(k), .a_re(in_top_re), .a_im(in_top_im),
        .b_re(in_bot_re), .b_im(in_bot_im),
        .top_re(out_top_re), .top_im(out_top_im),
        .bot_re(out_bot_re), .bot_im(out_bot_im));
endmodule
