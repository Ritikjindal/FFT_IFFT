// Verify the FFT -> hmul -> ASAP stage A boundary, including the first valid cycle.
// Run from the repository root with tb_ifft_asap_stage_a as the simulation top.
`timescale 1ns/1ps
module tb_ifft_asap_stage_a;
    parameter N = 16;
    localparam [15:0] SIZE_TAG = (N == 64) ? "64" : "16";
    parameter TW_FILE = {"vectors/twiddle_A_N", SIZE_TAG, ".mem"};
    parameter H_FILE  = {"vectors/h_rom_N", SIZE_TAG, ".hex"};
    localparam W = 17;
    localparam P = N/2;

    reg clk = 0, rst = 1, in_valid = 0;
    always #5 clk = ~clk;
    reg signed [15:0] it_re = 0, it_im = 0, ib_re = 0, ib_im = 0;
    wire valid;
    wire [$clog2(P)-1:0] slot;
    wire signed [W-1:0] ft_re, ft_im, fb_re, fb_im;
    wire signed [W-1:0] ht_re, ht_im, hb_re, hb_im;
    wire signed [W-1:0] at_re, at_im, ab_re, ab_im;

    fft #(.N(N), .W(W), .TW_FILE(TW_FILE)) forward (
        .clk(clk), .rst(rst), .in_valid(in_valid), .out_valid(valid), .out_lab(slot),
        .in_top_re(it_re), .in_top_im(it_im), .in_bot_re(ib_re), .in_bot_im(ib_im),
        .out_top_re(ft_re), .out_top_im(ft_im), .out_bot_re(fb_re), .out_bot_im(fb_im));
    hmul #(.N(N), .W(W), .H_FILE(H_FILE)) filter_mul (
        .m(slot), .in_top_re(ft_re), .in_top_im(ft_im), .in_bot_re(fb_re), .in_bot_im(fb_im),
        .out_top_re(ht_re), .out_top_im(ht_im), .out_bot_re(hb_re), .out_bot_im(hb_im));
    ifft_asap_core #(.N(N), .W(W), .TW_FILE(TW_FILE)) dut (
        .clk(clk), .rst(rst), .in_valid(valid), .m(slot),
        .in_top_re(ht_re), .in_top_im(ht_im), .in_bot_re(hb_re), .in_bot_im(hb_im),
        .out_valid(), .out_top_re(), .out_top_im(), .out_bot_re(), .out_bot_im());
    assign {at_re, at_im, ab_re, ab_im} = {dut.g[0].folded.yt_re, dut.g[0].folded.yt_im,
                                           dut.g[0].folded.yb_re, dut.g[0].folded.yb_im};

    // Read reference rows as the stream runs. Both intermediate streams are W bits per field.
    task check_pair(input integer fd, input integer row, input [4*W-1:0] got,
                    input [8*16-1:0] tap);
        reg [W-1:0] tr, ti, br, bi;
        begin
            if ($fscanf(fd, "%h %h %h %h", tr, ti, br, bi) != 4)
                $fatal(1, "%0s reference missing at row %0d", tap, row);
            if ((^{tr, ti, br, bi}) === 1'bx || got !== {tr, ti, br, bi})
                $fatal(1, "%0s frame %0d slot %0d: got %h expected %h",
                       tap, row/P, row%P, got, {tr, ti, br, bi});
        end
    endtask

    reg [8*128-1:0] name;
    reg [15:0] timing [0:3];
    integer fd_in, fd_h, fd_a, fields, extra, first, cycle, sent, checked;
    reg expected_valid;
    initial begin
        $sformat(name, "vectors/fft_in_N%0d.hex", N); fd_in = $fopen(name, "r");
        $sformat(name, "vectors/hmul_out_N%0d.hex", N); fd_h = $fopen(name, "r");
        $sformat(name, "vectors/asap_stageA_out_N%0d.hex", N); fd_a = $fopen(name, "r");
        if (!fd_in || !fd_h || !fd_a) $fatal(1, "Cannot open test vectors for N=%0d", N);
        $sformat(name, "vectors/timing_N%0d.hex", N); $readmemh(name, timing);
        first = timing[0];  // same cycle as hmul output
        if ((^timing[0]) === 1'bx) $fatal(1, "Missing first valid cycle");

        repeat (2) @(negedge clk);
        rst = 0;
        cycle = 0; sent = 0; checked = 0;
        // Drain the FFT, then check the first idle cycle after the last frame.
        while (cycle <= sent + first) begin
            fields = $fscanf(fd_in, "%h %h %h %h", it_re, it_im, ib_re, ib_im);
            in_valid = (fields == 4);
            if (in_valid) sent = sent + 1;
            else if (fields > 0 || !$feof(fd_in)) $fatal(1, "Malformed FFT input row %0d", sent);
            #1;
            expected_valid = (cycle >= first && cycle < first + sent);
            if (valid !== expected_valid) $fatal(1, "Wrong valid at cycle %0d", cycle);
            if (valid) begin
                if (slot !== checked % P) $fatal(1, "Wrong slot at cycle %0d", cycle);
                check_pair(fd_h, checked, {ht_re, ht_im, hb_re, hb_im}, "hmul");
                check_pair(fd_a, checked, {at_re, at_im, ab_re, ab_im}, "ASAP stage A");
                checked = checked + 1;
            end
            @(negedge clk);
            cycle = cycle + 1;
        end
        if (!checked || checked != sent || checked % P != 0)
            $fatal(1, "Incomplete stream: %0d sent, %0d checked", sent, checked);
        fields = $fscanf(fd_h, "%h", extra);
        if (fields > 0 || !$feof(fd_h)) $fatal(1, "Extra multiplier reference data");
        fields = $fscanf(fd_a, "%h", extra);
        if (fields > 0 || !$feof(fd_a)) $fatal(1, "Extra stage A reference data");
        $fclose(fd_in); $fclose(fd_h); $fclose(fd_a);
        $display("PASS N=%0d: %0d frames, %0d bit-exact stage A pairs, first valid cycle %0d",
                 N, checked/P, checked, first);
        $finish;
    end
endmodule
