// One FFT/IFFT stage: butterfly, then the bottom output times W^k.
// The twiddle ROM holds W^0 .. W^(N/2-1); every stage picks from it with k.
module stage #(
    parameter W       = 17,
    parameter SHIFT   = 1,                            // 1 = FFT, 0 = IFFT
    parameter INV     = 0,                            // 1 = conjugate twiddles (IFFT)
    parameter N       = 16,
    parameter TW_W    = 16,                           // twiddle width, Q1.15
    parameter TW_FILE = "vectors/twiddle_A_N16.mem"
) (
    input  signed [W-1:0]          a_re, a_im, b_re, b_im,
    input         [$clog2(N/2)-1:0] k,
    output signed [W-1:0]          top_re, top_im, bot_re, bot_im
);
    localparam NT = N / 2;

    // line k of the file is "wr wi": wr at 2k, wi at 2k+1
    reg signed [TW_W-1:0] tw [0:2*NT-1];
    // Empty TW_FILE picks the ROM for N. One literal per size: a ?: chain pads
    // shorter names with zero bytes, which Icarus rejects.
    generate
        if (TW_FILE != "")  begin : rom_file initial $readmemh(TW_FILE, tw); end
        else if (N == 16)   begin : rom_16   initial $readmemh("vectors/twiddle_A_N16.mem", tw); end
        else if (N == 32)   begin : rom_32   initial $readmemh("vectors/twiddle_A_N32.mem", tw); end
        else if (N == 64)   begin : rom_64   initial $readmemh("vectors/twiddle_A_N64.mem", tw); end
        else if (N == 128)  begin : rom_128  initial $readmemh("vectors/twiddle_A_N128.mem", tw); end
        else if (N == 256)  begin : rom_256  initial $readmemh("vectors/twiddle_A_N256.mem", tw); end
        else if (N == 512)  begin : rom_512  initial $readmemh("vectors/twiddle_A_N512.mem", tw); end
        else if (N == 1024) begin : rom_1024 initial $readmemh("vectors/twiddle_A_N1024.mem", tw); end
        else begin : rom_none initial $fatal(1, "stage: no twiddle ROM for N=%0d, pass TW_FILE", N); end
    endgenerate

    wire signed [W-1:0] d_re, d_im;
    butterfly #(.W(W), .SHIFT(SHIFT)) bf (
        .a_re(a_re), .a_im(a_im), .b_re(b_re), .b_im(b_im),
        .top_re(top_re), .top_im(top_im), .bot_re(d_re), .bot_im(d_im));

    // IFFT uses the conjugate twiddle
    wire signed [TW_W-1:0] w_re = tw[2*k];
    wire signed [TW_W-1:0] w_im = INV ? -tw[2*k+1] : tw[2*k+1];

    wire signed [W-1:0] m_re, m_im;
    cmult #(.W(W), .CW(TW_W)) mul (
        .a_re(d_re), .a_im(d_im), .w_re(w_re), .w_im(w_im),
        .p_re(m_re), .p_im(m_im));

    // W^0 = 1: skip the multiply so the result stays exact (matches the model)
    assign bot_re = (k == 0) ? d_re : m_re;
    assign bot_im = (k == 0) ? d_im : m_im;
endmodule
