// rtl/core.v
// Shared stage chain for the FFT and the naive IFFT (not the ASAP IFFT).
// Input pairs already have the arrangement required by stage A.
// The caller supplies stage A's label in_lab, advancing modulo N/2 every
// clock, including fill/drain cycles. Frames are continuous; there is no stall.
// No input pre-DSD, width conversion, counter, or valid pipeline lives here.
// N is a power of two, N >= 4. W and TW_W follow stage.v and dsd.v.
module core #(
    parameter N       = 16,
    parameter W       = 17,
    parameter SHIFT   = 1,                          // FFT: 1; naive IFFT: 0
    parameter INV     = 0,                          // FFT: 0; naive IFFT: 1
    parameter TW_W    = 16,
    parameter TW_FILE = "vectors/twiddle_A_N16.mem"
) (
    input                    clk,
    input                    rst,                  // synchronous, active high
    input  [$clog2(N/2)-1:0] in_lab,               // stage A label now
    input  signed [W-1:0]    in_top_re, in_top_im, in_bot_re, in_bot_im,
    output [$clog2(N/2)-1:0] out_lab,              // last-stage label now
    output signed [W-1:0]    out_top_re, out_top_im, out_bot_re, out_bot_im
);
    localparam S  = $clog2(N);
    localparam CB = $clog2(N/2);

    // Starts relative to stage A, excluding the FFT's input pre-DSD.
    // Sum the preceding interstage delays: 0, 4, 6, 7 for N = 16.
    function integer offset_of(input integer s);
        integer j;
        begin
            offset_of = 0;
            for (j = 0; j < s; j = j + 1)
                offset_of = offset_of + (N >> (j + 2));
        end
    endfunction
    localparam LAT = offset_of(S - 1);

    // x: stage inputs; y: stage outputs. DSDs connect y[s] to x[s+1].
    wire signed [W-1:0] xt_re [0:S-1];  wire signed [W-1:0] xt_im [0:S-1];
    wire signed [W-1:0] xb_re [0:S-1];  wire signed [W-1:0] xb_im [0:S-1];
    wire signed [W-1:0] yt_re [0:S-1];  wire signed [W-1:0] yt_im [0:S-1];
    wire signed [W-1:0] yb_re [0:S-1];  wire signed [W-1:0] yb_im [0:S-1];

    assign xt_re[0] = in_top_re;  assign xt_im[0] = in_top_im;
    assign xb_re[0] = in_bot_re;  assign xb_im[0] = in_bot_im;

    genvar s;
    generate
        for (s = 0; s < S; s = s + 1) begin : g
            localparam integer OFFSET = offset_of(s);
            localparam integer SPAN   = N >> (s + 1);

            // CB-bit subtraction wraps modulo N/2, just as in fft.v.
            wire [CB-1:0] lab = in_lab - OFFSET;
            wire [CB-1:0] k   = (lab & (SPAN - 1)) << s;

            stage #(.W(W), .SHIFT(SHIFT), .INV(INV), .N(N),
                    .TW_W(TW_W), .TW_FILE(TW_FILE)) st (
                .a_re(xt_re[s]), .a_im(xt_im[s]),
                .b_re(xb_re[s]), .b_im(xb_im[s]), .k(k),
                .top_re(yt_re[s]), .top_im(yt_im[s]),
                .bot_re(yb_re[s]), .bot_im(yb_im[s]));

            if (s < S - 1) begin : link
                localparam integer D = N >> (s + 2); // 4, 2, 1 for N = 16
                dsd #(.W(W), .D(D)) dl (
                    .clk(clk), .rst(rst), .swap(lab[$clog2(D)]),
                    .in_top_re(yt_re[s]), .in_top_im(yt_im[s]),
                    .in_bot_re(yb_re[s]), .in_bot_im(yb_im[s]),
                    .out_top_re(xt_re[s+1]), .out_top_im(xt_im[s+1]),
                    .out_bot_re(xb_re[s+1]), .out_bot_im(xb_im[s+1]));
            end
        end
    endgenerate

    assign out_top_re = yt_re[S-1];  assign out_top_im = yt_im[S-1];
    assign out_bot_re = yb_re[S-1];  assign out_bot_im = yb_im[S-1];
    assign out_lab = in_lab - LAT;
endmodule
