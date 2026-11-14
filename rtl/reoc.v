// rtl/reoc.v
// Reorder circuit (REOC) for the naive cascade.
// In:  one line per cycle in FFT stage D label order m = 0, 1, 2, ...
//      Line m already holds a valid pair (Y_j, Y_j+N/2) with j = bitrev(m)
//      (fft_fixed.py checks this), so REOC only moves whole lines in time.
// Out: the pairs in order j = 0, 1, 2, ... on consecutive cycles, which is
//      what the naive IFFT's stage A needs. out_lab = j, the IFFT's stage A label.
//
// Built as a delay chain (option b): every line enters the same chain of
// registers, and each cycle the output mux picks the tap equal to the hold of
// the pair that has to leave now. Tap 0 is the input itself, so pairs with
// hold 0 pass straight through.
//
// No timing number is typed in. C (how long pair 0 waits) and every hold are
// worked out here at elaboration, with the same rule as schedule() in
// model/fft_model.py: pairs leave in order on consecutive cycles, starting as
// early as the data allows. tb_reoc prints C and the chain length and checks
// them against the model's vectors. Needs N >= 8.
module reoc #(
    parameter N = 16,                               // FFT size
    parameter W = 17                                // data width
) (
    input                    clk,
    input  [$clog2(N/2)-1:0] m,                     // label of the line arriving now (fft.v out_lab)
    input  signed [W-1:0]    in_top_re, in_top_im, in_bot_re, in_bot_im,
    output [$clog2(N/2)-1:0] out_lab,               // pair j leaving now = IFFT stage A label
    output signed [W-1:0]    out_top_re, out_top_im, out_bot_re, out_bot_im
);
    localparam P = N / 2;                           // lines (pairs) per frame
    localparam B = $clog2(P);                       // label bits

    // reverse the low b bits of x
    function integer brev(input integer x, input integer b);
        integer i;
        begin
            brev = 0;
            for (i = 0; i < b; i = i + 1)
                if (x & (1 << i)) brev = brev | (1 << (b - 1 - i));
        end
    endfunction

    // C = cycles from line 0 arriving to pair 0 leaving.
    // Pair j arrives at offset brev(j) (it is made by label m = brev(j)) and
    // leaves at offset C + j. It can't leave before it arrives, so
    // C + j >= brev(j) for every j. C is the smallest value that works.
    function integer start_c(input integer p, input integer b);
        integer j;
        begin
            start_c = 0;
            for (j = 0; j < p; j = j + 1)
                if (brev(j, b) - j > start_c) start_c = brev(j, b) - j;
        end
    endfunction

    // the longest hold, max over j of C + j - brev(j), sets the chain length
    function integer max_hold(input integer p, input integer b, input integer c);
        integer j;
        begin
            max_hold = 0;
            for (j = 0; j < p; j = j + 1)
                if (c + j - brev(j, b) > max_hold) max_hold = c + j - brev(j, b);
        end
    endfunction

    localparam integer C    = start_c(P, B);       // REOC latency in cycles
    localparam integer DMAX = max_hold(P, B, C);   // chain length in lines
    localparam integer SB   = $clog2(DMAX + 1);    // tap select bits

    // ---------------- which pair leaves now, and how long it has waited
    // pair j leaves at offset C + j, when the label arriving is m = j + C (mod P),
    // so j = m - C (mod P). The B-bit subtraction does the mod for free.
    wire [B-1:0] j_out = m - C;

    wire [B-1:0] j_rev;                             // bitrev(j_out): only wiring
    genvar g;
    generate
        for (g = 0; g < B; g = g + 1) begin : rv
            assign j_rev[g] = j_out[B-1-g];
        end
    endgenerate

    wire [31:0]   hold_w = C + j_out - j_rev;      // hold(j) = C + j - bitrev(j), never negative
    wire [SB-1:0] sel    = hold_w[SB-1:0];

    // ---------------- the delay chain: tap d = the line that arrived d cycles ago
    wire [4*W-1:0] in_line = {in_top_re, in_top_im, in_bot_re, in_bot_im};
    reg  [4*W-1:0] r [1:DMAX];                      // no reset: pure data, like a shift register
    integer i;
    always @(posedge clk) begin
        r[1] <= in_line;
        for (i = 2; i <= DMAX; i = i + 1) r[i] <= r[i-1];
    end

    wire [4*W-1:0] tap [0:DMAX];
    assign tap[0] = in_line;                        // hold 0: straight through, no register
    generate
        for (g = 1; g <= DMAX; g = g + 1) begin : tp
            assign tap[g] = r[g];
        end
    endgenerate

    assign {out_top_re, out_top_im, out_bot_re, out_bot_im} = tap[sel];
    assign out_lab = j_out;
endmodule