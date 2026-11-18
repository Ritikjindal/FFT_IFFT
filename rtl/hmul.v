// rtl/hmul.v
// Multiply the FFT output by the filter spectrum H, one pair of bins per cycle.
//   out_top = in_top * H(top bin),  out_bot = in_bot * H(bottom bin)
// Line m of the H ROM holds the two H values for the pair that stage D makes
// with label m (h_rom is stored in FFT output order), so the ROM address is
// just m, which comes from fft.v's out_lab. No counter of its own.
// Combinational, like stage.v: Y leaves on the same cycle X arrives, so the
// cascade keeps the paper's cycle counts (Fig. 2).
// Same arithmetic as cmult_q15 in model/fft_fixed.py, step 4b.
module hmul #(
    parameter N      = 16,                          // FFT size
    parameter W      = 17,                          // data width, Q2.15
    parameter HW     = 16,                          // H width, Q1.15
    parameter H_FILE = "vectors/h_rom_N16.hex"      // H in FFT output order
) (
    input         [$clog2(N/2)-1:0] m,              // stage D label of the pair on the inputs
    input  signed [W-1:0]  in_top_re, in_top_im, in_bot_re, in_bot_im,
    output signed [W-1:0]  out_top_re, out_top_im, out_bot_re, out_bot_im
);
    localparam LINES = N / 2;                       // one ROM line per stage D butterfly

    // H ROM: line m is "top_re top_im bot_re bot_im", so words 4m .. 4m+3
    reg signed [HW-1:0] h [0:4*LINES-1];
    // An empty H_FILE selects the project ROM for N (each name its own literal,
    // same reason as in stage.v).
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

    wire signed [HW-1:0] ht_re = h[4*m];            // H for the top lane
    wire signed [HW-1:0] ht_im = h[4*m+1];
    wire signed [HW-1:0] hb_re = h[4*m+2];          // H for the bottom lane
    wire signed [HW-1:0] hb_im = h[4*m+3];

    // two lanes, two complex multipliers (4 DSP48 each, 8 in total)
    cmult #(.W(W), .CW(HW)) mul_top (
        .a_re(in_top_re), .a_im(in_top_im), .w_re(ht_re), .w_im(ht_im),
        .p_re(out_top_re), .p_im(out_top_im));

    cmult #(.W(W), .CW(HW)) mul_bot (
        .a_re(in_bot_re), .a_im(in_bot_im), .w_re(hb_re), .w_im(hb_im),
        .p_re(out_bot_re), .p_im(out_bot_im));
endmodule