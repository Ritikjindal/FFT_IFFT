// Standalone shared-core test; no change to fft.v is needed to run it.
// INV=0: stageA_in -> core(SHIFT=1, INV=0) -> fft_out (17 bits).
// INV=1: reoc_out  -> core(SHIFT=0, INV=1) -> sat16 -> naive_out.
// sat16 below is ONLY a test adapter for the existing 16-bit inverse vectors;
// core.v itself keeps 17-bit outputs. No IFFT wrapper is implemented here.
// Measure the data offset first, then compare to the model timing file.
// Run from the repo root (append -P tb_core.INV=1 for the inverse test):
//  iverilog -g2012 -s tb_core -o sim_core tb/tb_core.v rtl/core.v rtl/stage.v rtl/butterfly.v rtl/cmult.v rtl/dsd.v
//  vvp sim_core
`timescale 1ns/1ps
module tb_core;
    parameter N       = 16;
    parameter INV     = 0;
    parameter TW_FILE = "vectors/twiddle_A_N16.mem"; // change with N
    localparam W      = 17;
    localparam P      = N / 2;
    localparam CB     = $clog2(P);
    localparam MAXL   = 4096;
    localparam MAXD   = 2 * N;

    reg clk = 0, rst = 1;
    always #5 clk = ~clk;
    reg [CB-1:0] in_lab;
    wire [CB-1:0] out_lab;
    reg signed [W-1:0] it_re, it_im, ib_re, ib_im;
    wire signed [W-1:0] ot_re, ot_im, ob_re, ob_im;

    core #(.N(N), .W(W), .SHIFT(!INV), .INV(INV), .TW_FILE(TW_FILE)) dut (
        .clk(clk), .rst(rst), .in_lab(in_lab),
        .in_top_re(it_re), .in_top_im(it_im), .in_bot_re(ib_re), .in_bot_im(ib_im),
        .out_lab(out_lab),
        .out_top_re(ot_re), .out_top_im(ot_im), .out_bot_re(ob_re), .out_bot_im(ob_im));

    reg [W-1:0] vin [0:4*MAXL-1];
    reg [W-1:0] expected [0:4*MAXL-1];
    reg [W-1:0] captured [0:4*(MAXL+MAXD)-1];
    reg [CB-1:0] labels [0:MAXL+MAXD-1];
    reg [15:0] timing [0:3];
    reg [8*128-1:0] fin, fout, ftim;
    integer lines, n_out, n_tw, model_delay;
    integer c, i, d, good, best_d, best_good, label_errors;

    task count_lines(input [8*128-1:0] name, output integer n);
        integer fd;
        reg [8*256-1:0] line_text;
        begin
            n = 0;
            fd = $fopen(name, "r");
            if (fd == 0) $fatal(1, "Cannot open %0s", name);
            while ($fgets(line_text, fd) > 0) n = n + 1;
            $fclose(fd);
        end
    endtask

    // Return raw 16-bit port encoding, zero-extended to the capture word.
    // Forward-mode comparisons retain all 17 bits instead.
    function [W-1:0] compare_word(input signed [W-1:0] value);
        begin
            if (!INV)             compare_word = value;
            else if (value > 32767)  compare_word = {1'b0, 16'h7fff};
            else if (value < -32768) compare_word = {1'b0, 16'h8000};
            else                    compare_word = {1'b0, value[15:0]};
        end
    endfunction

    function match(input integer cycle_no, input integer line_no);
        match = (captured[4*cycle_no]   === expected[4*line_no]) &&
                (captured[4*cycle_no+1] === expected[4*line_no+1]) &&
                (captured[4*cycle_no+2] === expected[4*line_no+2]) &&
                (captured[4*cycle_no+3] === expected[4*line_no+3]);
    endfunction

    initial begin
        if (INV != 0 && INV != 1) $fatal(1, "INV must be 0 or 1");
        if (INV) begin
            $sformat(fin,  "vectors/reoc_out_N%0d.hex", N);
            $sformat(fout, "vectors/naive_out_N%0d.hex", N);
        end else begin
            $sformat(fin,  "vectors/stageA_in_N%0d.hex", N);
            $sformat(fout, "vectors/fft_out_N%0d.hex", N);
        end
        $sformat(ftim, "vectors/timing_N%0d.hex", N);
        count_lines(fin, lines); count_lines(fout, n_out); count_lines(TW_FILE, n_tw);
        if (lines <= 0 || lines != n_out || lines % P != 0 || lines > MAXL || n_tw != P)
            $fatal(1, "Vector sizes do not fit N=%0d", N);
        $readmemh(fin, vin, 0, 4*lines-1);
        $readmemh(fout, expected, 0, 4*lines-1);
        $readmemh(ftim, timing);
        for (i = 0; i < 4*lines; i = i + 1)
            if ((^vin[i] === 1'bx) || (^expected[i] === 1'bx))
                $fatal(1, "Unknown/missing vector word %0d", i);
        for (i = 0; i < 4; i = i + 1)
            if (^timing[i] === 1'bx) $fatal(1, "Unknown/missing timing word %0d", i);
        // The standalone core starts at stage A, without the front pre-DSD.
        model_delay = INV ? timing[2] - timing[1] : timing[0] - N/4;

        in_lab = 0; it_re = 0; it_im = 0; ib_re = 0; ib_im = 0;
        @(negedge clk); @(negedge clk);
        rst = 0;                              // standalone stage-A cycle 0
        for (c = 0; c < lines + MAXD; c = c + 1) begin
            in_lab = c % P;
            if (c < lines) begin
                it_re = vin[4*c];   it_im = vin[4*c+1];
                ib_re = vin[4*c+2]; ib_im = vin[4*c+3];
            end else begin
                it_re = 0; it_im = 0; ib_re = 0; ib_im = 0;
            end
            #1;
            captured[4*c]   = compare_word(ot_re);
            captured[4*c+1] = compare_word(ot_im);
            captured[4*c+2] = compare_word(ob_re);
            captured[4*c+3] = compare_word(ob_im);
            labels[c] = out_lab;
            @(negedge clk);
        end

        best_d = 0; best_good = -1;
        for (d = 0; d < MAXD; d = d + 1) begin
            good = 0;
            for (i = 0; i < lines; i = i + 1)
                if (match(d + i, i)) good = good + 1;
            if (good > best_good) begin best_good = good; best_d = d; end
        end
        label_errors = 0;
        for (i = 0; i < lines; i = i + 1)
            if (labels[best_d+i] !== i % P) label_errors = label_errors + 1;
        $display("core N=%0d INV=%0d: %0d/%0d pairs, measured delay %0d (model %0d), label errors %0d",
                 N, INV, best_good, lines, best_d, model_delay, label_errors);
        if (best_good != lines || best_d != model_delay || label_errors != 0)
            $fatal(1, "FAIL: core data, timing, or labels differ from the model");
        $display("PASS: core N=%0d INV=%0d, %0d frames%s", N, INV, lines/P,
                 INV ? " (inverse checked after test-only sat16)" : " (17-bit forward output)");
        $finish;
    end
endmodule
