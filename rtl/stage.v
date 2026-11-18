// rtl/stage.v
// One FFT (or IFFT) stage: butterfly, then the twiddle multiply on the
// bottom output. One twiddle table holds W^0 .. W^(N/2-1) for every stage;
// the controller tells the stage which one to use with k.
module stage #(
    parameter W       = 17,                           // data width
    parameter SHIFT   = 1,                            // 1 = FFT, 0 = IFFT
    parameter INV     = 0,                            // 1 = conjugate twiddles (IFFT)
    parameter N       = 16,                           // FFT size
    parameter TW_W    = 16,                           // twiddle width, Q1.15
    parameter TW_FILE = "vectors/twiddle_A_N16.mem"   // the full twiddle table
) (
    input  signed [W-1:0]          a_re, a_im, b_re, b_im,
    input         [$clog2(N/2)-1:0] k,               // bottom output uses W^k
    output signed [W-1:0]          top_re, top_im, bot_re, bot_im
);
    localparam NT = N / 2;                            // number of twiddles

    // twiddle ROM: line k of the file is "wr wi", so wr at 2k and wi at 2k+1
    reg signed [TW_W-1:0] tw [0:2*NT-1];
    // An empty TW_FILE selects the project ROM for N. Each name is its own
    // literal: a ?: chain of strings is as wide as its longest name, so shorter
    // names get leading zero bytes, which Icarus rejects (Vivado ignores them).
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

    // the butterfly: a + b on top, a - b on the bottom (before the multiply)
    wire signed [W-1:0] d_re, d_im;
    butterfly #(.W(W), .SHIFT(SHIFT)) bf (
        .a_re(a_re), .a_im(a_im), .b_re(b_re), .b_im(b_im),
        .top_re(top_re), .top_im(top_im), .bot_re(d_re), .bot_im(d_im));

    // look up W^k. For the IFFT, flip the sign of the imaginary part (conjugate).
    wire signed [TW_W-1:0] w_re = tw[2*k];
    wire signed [TW_W-1:0] w_im = INV ? -tw[2*k+1] : tw[2*k+1];

    // multiply the bottom output by W^k
    wire signed [W-1:0] m_re, m_im;
    cmult #(.W(W), .CW(TW_W)) mul (
        .a_re(d_re), .a_im(d_im), .w_re(w_re), .w_im(w_im),
        .p_re(m_re), .p_im(m_im));

    // W^0 = 1: skip the multiply (exact, and matches the model)
    assign bot_re = (k == 0) ? d_re : m_re;
    assign bot_im = (k == 0) ? d_im : m_im;
endmodule
