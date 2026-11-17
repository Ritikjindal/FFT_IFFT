// ASAP test tops use the same FFT stimulus, multiplier and output checks.
// Run from the repository root. Select N=16 (default) or N=64.
`timescale 1ns/1ps
module tb_ifft_asap_ab #(parameter N = 16);
    tb_ifft_asap_path #(.N(N), .CHECK_C(0)) test();
endmodule

module tb_ifft_asap_path;
    parameter N = 16;
    parameter CHECK_C = 0;
    parameter [7:0] STAGE_NAME = CHECK_C ? "C" : "B";
    localparam P = N/2;
    localparam W = 17;
    localparam [15:0] SIZE_TAG = (N == 64) ? "64" : "16";
    localparam TW_FILE = {"vectors/twiddle_A_N", SIZE_TAG, ".mem"};
    localparam H_FILE = {"vectors/h_rom_N", SIZE_TAG, ".hex"};

    reg clk = 0, rst = 1, in_valid = 0;
    always #5 clk = ~clk;
    reg signed [15:0] it_re = 0, it_im = 0, ib_re = 0, ib_im = 0;
    wire fft_valid, out_valid;
    wire [$clog2(P)-1:0] slot;
    wire [$clog2(P)-1:0] out_slot;
    wire signed [W-1:0] ft_re, ft_im, fb_re, fb_im;
    wire signed [W-1:0] ht_re, ht_im, hb_re, hb_im;
    wire signed [W-1:0] ot_re, ot_im, ob_re, ob_im;

    fft #(.N(N), .W(W), .TW_FILE(TW_FILE)) forward (
        .clk(clk), .rst(rst), .in_valid(in_valid), .out_valid(fft_valid), .out_lab(slot),
        .in_top_re(it_re), .in_top_im(it_im), .in_bot_re(ib_re), .in_bot_im(ib_im),
        .out_top_re(ft_re), .out_top_im(ft_im), .out_bot_re(fb_re), .out_bot_im(fb_im));
    hmul #(.N(N), .W(W), .H_FILE(H_FILE)) filter_mul (
        .m(slot), .in_top_re(ft_re), .in_top_im(ft_im), .in_bot_re(fb_re), .in_bot_im(fb_im),
        .out_top_re(ht_re), .out_top_im(ht_im), .out_bot_re(hb_re), .out_bot_im(hb_im));
    generate
        if (STAGE_NAME == "E") begin : check_abcde
            ifft_asap_abcde #(.W(W), .TW_FILE(TW_FILE)) dut (
                .clk(clk), .rst(rst), .in_valid(fft_valid), .m(slot),
                .in_top_re(ht_re), .in_top_im(ht_im), .in_bot_re(hb_re), .in_bot_im(hb_im),
                .out_valid(out_valid), .out_slot(out_slot), .out_top_re(ot_re), .out_top_im(ot_im),
                .out_bot_re(ob_re), .out_bot_im(ob_im));
        end else if (STAGE_NAME == "D") begin : check_abcd
            ifft_asap_abcd #(.N(N), .W(W), .TW_FILE(TW_FILE)) dut (
                .clk(clk), .rst(rst), .in_valid(fft_valid), .m(slot),
                .in_top_re(ht_re), .in_top_im(ht_im), .in_bot_re(hb_re), .in_bot_im(hb_im),
                .out_valid(out_valid), .out_slot(out_slot), .out_top_re(ot_re), .out_top_im(ot_im),
                .out_bot_re(ob_re), .out_bot_im(ob_im));
        end else if (STAGE_NAME == "C") begin : check_abc
            ifft_asap_abc #(.N(N), .W(W), .TW_FILE(TW_FILE)) dut (
                .clk(clk), .rst(rst), .in_valid(fft_valid), .m(slot),
                .in_top_re(ht_re), .in_top_im(ht_im), .in_bot_re(hb_re), .in_bot_im(hb_im),
                .out_valid(out_valid), .out_top_re(ot_re), .out_top_im(ot_im),
                .out_bot_re(ob_re), .out_bot_im(ob_im));
        end else begin : check_ab
            ifft_asap_ab #(.N(N), .W(W), .TW_FILE(TW_FILE)) dut (
                .clk(clk), .rst(rst), .in_valid(fft_valid), .m(slot),
                .in_top_re(ht_re), .in_top_im(ht_im), .in_bot_re(hb_re), .in_bot_im(hb_im),
                .out_valid(out_valid), .out_top_re(ot_re), .out_top_im(ot_im),
                .out_bot_re(ob_re), .out_bot_im(ob_im));
        end
    endgenerate

    reg [15:0] timing [0:3];
    reg [W-1:0] tr, ti, br, bi;
    integer fd_in, fd_ref, fields, cycle, sent, checked, first_out;
    reg expected_valid;
    initial begin
        fd_in = $fopen({"vectors/fft_in_N", SIZE_TAG, ".hex"}, "r");
        fd_ref = $fopen({"vectors/asap_stage", STAGE_NAME, "_out_N", SIZE_TAG, ".hex"}, "r");
        if (!fd_in || !fd_ref) $fatal(1, "Missing vector file for stage %s, N=%0d", STAGE_NAME, N);
        $readmemh({"vectors/timing_N", SIZE_TAG, ".hex"}, timing);
        if ((^timing[0]) === 1'bx) $fatal(1, "Missing FFT timing");
        case (STAGE_NAME)  // cumulative delays from A, which shares FFT valid
            "B": first_out = timing[0] + 1;
            "C": first_out = timing[0] + 3;
            "D": first_out = timing[0] + 7;
            "E": first_out = timing[0] + 15;
            default: $fatal(1, "Unknown stage %s", STAGE_NAME);
        endcase

        repeat (2) @(negedge clk);
        if (out_valid !== 1'b0) $fatal(1, "Reset did not clear stage %s valid", STAGE_NAME);
        rst = 0;
        cycle = 0; sent = 0; checked = 0;
        while (cycle <= sent + first_out) begin
            fields = $fscanf(fd_in, "%h %h %h %h", it_re, it_im, ib_re, ib_im);
            in_valid = (fields == 4);
            if (in_valid) sent = sent + 1;
            else if (fields > 0 || !$feof(fd_in)) $fatal(1, "Malformed FFT input row %0d", sent);
            #1;
            expected_valid = (cycle >= first_out && cycle < first_out + sent);
            if (out_valid !== expected_valid) $fatal(1, "Wrong stage %s valid at cycle %0d", STAGE_NAME, cycle);
            if (out_valid) begin
                if ((STAGE_NAME == "D" || STAGE_NAME == "E") && out_slot !== checked % P)
                    $fatal(1, "Wrong stage %s slot at cycle %0d: got %0d expected %0d",
                           STAGE_NAME, cycle, out_slot, checked % P);
                fields = $fscanf(fd_ref, "%h %h %h %h", tr, ti, br, bi);
                if (fields != 4 || (^{tr,ti,br,bi}) === 1'bx)
                    $fatal(1, "Invalid stage %s reference at row %0d", STAGE_NAME, checked);
                if ({ot_re,ot_im,ob_re,ob_im} !== {tr,ti,br,bi})
                    $fatal(1, "Stage %s frame %0d slot %0d: got %h %h %h %h, want %h %h %h %h",
                           STAGE_NAME, checked/P, checked%P, ot_re,ot_im,ob_re,ob_im, tr,ti,br,bi);
                checked = checked + 1;
            end
            @(negedge clk);
            cycle = cycle + 1;
        end
        if (!checked || checked != sent || checked % P != 0) $fatal(1, "Incomplete frame stream");
        fields = $fscanf(fd_ref, "%h", tr);
        if (fields > 0 || !$feof(fd_ref)) $fatal(1, "Extra stage %s reference data", STAGE_NAME);
        $fclose(fd_in); $fclose(fd_ref);
        $display("PASS N=%0d: %0d frames, %0d bit-exact stage %s pairs, first valid cycle %0d",
                 N, checked/P, checked, STAGE_NAME, first_out);
        $finish;
    end
endmodule
