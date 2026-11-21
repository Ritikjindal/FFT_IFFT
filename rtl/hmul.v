// Multiplies each FFT output pair by H. The H ROM is stored in FFT output order,
// so it is addressed directly by fft.v's out_lab. Combinational (no added cycle).
module hmul #(
    parameter N      = 16,
    parameter W      = 17,
    parameter HW     = 16,                          // H width, Q1.15
    parameter H_FILE = "vectors/h_rom_N16.hex"      // H in FFT output order
) (
    input         [$clog2(N/2)-1:0] m,              // fft.v out_lab
    input  signed [W-1:0]  in_top_re, in_top_im, in_bot_re, in_bot_im,
    output signed [W-1:0]  out_top_re, out_top_im, out_bot_re, out_bot_im
);
    localparam LINES = N / 2;

    // line m is "top_re top_im bot_re bot_im"
    reg signed [HW-1:0] h [0:4*LINES-1];
    // empty H_FILE picks the ROM for N (see stage.v)
    generate
        if (H_FILE != "")   begin : rom_file initial $readmemh(H_FILE, h); end
        else if (N == 16)   begin : rom_16   initial $readmemh("vectors/h_rom_N16.hex", h); end
        else if (N == 32)   begin : rom_32   initial $readmemh("vectors/h_rom_N32.hex", h); end
        else if (N == 64)   begin : rom_64   initial $readmemh("vectors/h_rom_N64.hex", h); end
        else if (N == 128)  begin : rom_128  initial $readmemh("vectors/h_rom_N128.hex", h); end
        else if (N == 256)  begin : rom_256  initial $readmemh("vectors/h_rom_N256.hex", h); end
        else if (N == 512)  begin : rom_512  initial $readmemh("vectors/h_rom_N512.hex", h); end
        else if (N == 1024) begin : rom_1024 initial $readmemh("vectors/h_rom_N1024.hex", h); end
        else begin : rom_none initial $fatal(1, "hmul: no H ROM for N=%0d, pass H_FILE", N); end
    endgenerate

    wire signed [HW-1:0] ht_re = h[4*m];
    wire signed [HW-1:0] ht_im = h[4*m+1];
    wire signed [HW-1:0] hb_re = h[4*m+2];
    wire signed [HW-1:0] hb_im = h[4*m+3];

    cmult #(.W(W), .CW(HW)) mul_top (
        .a_re(in_top_re), .a_im(in_top_im), .w_re(ht_re), .w_im(ht_im),
        .p_re(out_top_re), .p_im(out_top_im));

    cmult #(.W(W), .CW(HW)) mul_bot (
        .a_re(in_bot_re), .a_im(in_bot_im), .w_re(hb_re), .w_im(hb_im),
        .p_re(out_bot_re), .p_im(out_bot_im));
endmodule