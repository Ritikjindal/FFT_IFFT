// Reorder circuit for the naive cascade. Line m from the FFT holds pair j = bitrev(m);
// pairs leave in order j = 0, 1, 2, ... on consecutive cycles. out_lab = j.
// One delay chain; the output mux picks the tap equal to the leaving pair's hold.
// C and the holds are computed at elaboration. Needs N >= 8.
module reoc #(
    parameter N = 16,
    parameter W = 17
) (
    input                    clk,
    input  [$clog2(N/2)-1:0] m,                     // fft.v out_lab
    input  signed [W-1:0]    in_top_re, in_top_im, in_bot_re, in_bot_im,
    output [$clog2(N/2)-1:0] out_lab,
    output signed [W-1:0]    out_top_re, out_top_im, out_bot_re, out_bot_im
);
    localparam P = N / 2;
    localparam B = $clog2(P);

    // reverse the low b bits of x
    function integer brev(input integer x, input integer b);
        integer i;
        begin
            brev = 0;
            for (i = 0; i < b; i = i + 1)
                if (x & (1 << i)) brev = brev | (1 << (b - 1 - i));
        end
    endfunction

    // Pair j arrives at offset brev(j) and leaves at C + j, so C = max(brev(j) - j).
    function integer start_c(input integer p, input integer b);
        integer j;
        begin
            start_c = 0;
            for (j = 0; j < p; j = j + 1)
                if (brev(j, b) - j > start_c) start_c = brev(j, b) - j;
        end
    endfunction

    // longest hold = chain length
    function integer max_hold(input integer p, input integer b, input integer c);
        integer j;
        begin
            max_hold = 0;
            for (j = 0; j < p; j = j + 1)
                if (c + j - brev(j, b) > max_hold) max_hold = c + j - brev(j, b);
        end
    endfunction

    localparam integer C    = start_c(P, B);       // REOC latency
    localparam integer DMAX = max_hold(P, B, C);
    localparam integer SB   = $clog2(DMAX + 1);

    // pair leaving now: j = m - C (mod P)
    wire [B-1:0] j_out = m - C;

    wire [B-1:0] j_rev;
    genvar g;
    generate
        for (g = 0; g < B; g = g + 1) begin : rv
            assign j_rev[g] = j_out[B-1-g];
        end
    endgenerate

    wire [31:0]   hold_w = C + j_out - j_rev;      // hold(j) = C + j - bitrev(j)
    wire [SB-1:0] sel    = hold_w[SB-1:0];

    // tap d = the line that arrived d cycles ago
    wire [4*W-1:0] in_line = {in_top_re, in_top_im, in_bot_re, in_bot_im};
    reg  [4*W-1:0] r [1:DMAX];                      // no reset needed, data only
    integer i;
    always @(posedge clk) begin
        r[1] <= in_line;
        for (i = 2; i <= DMAX; i = i + 1) r[i] <= r[i-1];
    end

    wire [4*W-1:0] tap [0:DMAX];
    assign tap[0] = in_line;
    generate
        for (g = 1; g <= DMAX; g = g + 1) begin : tp
            assign tap[g] = r[g];
        end
    endgenerate

    assign {out_top_re, out_top_im, out_bot_re, out_bot_im} = tap[sel];
    assign out_lab = j_out;
endmodule