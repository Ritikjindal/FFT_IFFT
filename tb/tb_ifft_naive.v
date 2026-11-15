// Baseline IFFT wrapper tests (run from the repository root).
// 1. reoc_out vectors -> IFFT alone -> naive_out, all frames.
// 2. hmul_out vectors -> REOC -> IFFT -> naive_out, all frames.
// 3. DC-only spectra: known constant inverse outputs, including clipping.
// Measure output offsets from data; compare them with the model timing file.
// iverilog -g2012 -s tb_ifft_naive -o sim_ifft tb/tb_ifft_naive.v rtl/ifft_naive.v rtl/reoc.v rtl/core.v rtl/stage.v rtl/butterfly.v rtl/cmult.v rtl/dsd.v
// vvp sim_ifft
`timescale 1ns/1ps
module tb_ifft_naive;
    parameter N       = 16;
    parameter TW_FILE = "vectors/twiddle_A_N16.mem"; // change with N
    localparam W = 17;
    localparam P = N/2;
    localparam CB = $clog2(P);
    localparam MAXL = 4096;
    localparam MAXD = 2*N;
    localparam EDGE_FRAMES = 8;                    // explicitly defined stimuli below

    reg clk = 0, rst = 1;
    always #5 clk = ~clk;
    reg [CB-1:0] m;
    reg signed [W-1:0] at_re, at_im, ab_re, ab_im;
    reg signed [W-1:0] ht_re, ht_im, hb_re, hb_im;
    wire signed [W-1:0] rt_re, rt_im, rb_re, rb_im;
    wire [CB-1:0] reoc_lab, lab1, lab2;
    wire signed [15:0] y1t_re, y1t_im, y1b_re, y1b_im;
    wire signed [15:0] y2t_re, y2t_im, y2b_re, y2b_im;

    ifft_naive #(.N(N), .W(W), .TW_FILE(TW_FILE)) alone (
        .clk(clk), .rst(rst), .in_lab(m),
        .in_top_re(at_re), .in_top_im(at_im), .in_bot_re(ab_re), .in_bot_im(ab_im),
        .out_lab(lab1),
        .out_top_re(y1t_re), .out_top_im(y1t_im), .out_bot_re(y1b_re), .out_bot_im(y1b_im));
    reoc #(.N(N), .W(W)) reorder (
        .clk(clk), .m(m),
        .in_top_re(ht_re), .in_top_im(ht_im), .in_bot_re(hb_re), .in_bot_im(hb_im),
        .out_lab(reoc_lab),
        .out_top_re(rt_re), .out_top_im(rt_im), .out_bot_re(rb_re), .out_bot_im(rb_im));
    ifft_naive #(.N(N), .W(W), .TW_FILE(TW_FILE)) chained (
        .clk(clk), .rst(rst), .in_lab(reoc_lab),
        .in_top_re(rt_re), .in_top_im(rt_im), .in_bot_re(rb_re), .in_bot_im(rb_im),
        .out_lab(lab2),
        .out_top_re(y2t_re), .out_top_im(y2t_im), .out_bot_re(y2b_re), .out_bot_im(y2b_im));

    reg [W-1:0] vr [0:4*MAXL-1], vh [0:4*MAXL-1];
    reg [15:0] vy [0:4*MAXL-1], timing [0:3];
    reg [63:0] cap1 [0:MAXL+MAXD-1], cap2 [0:MAXL+MAXD-1];
    reg [CB-1:0] labs1 [0:MAXL+MAXD-1], labs2 [0:MAXL+MAXD-1];
    reg [8*128-1:0] fr, fh, fy, ftim;
    integer lines, nr, nh, ntw, c, i, model1, model2;
    integer d1, d2, good1, good2, badlab1, badlab2;
    integer edge_lines, edge_checked, frame_no;
    reg [63:0] want;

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

    function match(input sel, input integer cy, input integer ln);
        match = (sel ? cap2[cy] : cap1[cy]) === {vy[4*ln], vy[4*ln+1], vy[4*ln+2], vy[4*ln+3]};
    endfunction

    task find_offset(input sel, output integer best_d, output integer best_good);
        integer d, k, good;
        begin
            best_d = 0; best_good = -1;
            for (d = 0; d < MAXD; d = d + 1) begin
                good = 0;
                for (k = 0; k < lines; k = k + 1)
                    if (match(sel, d+k, k)) good = good + 1;
                if (good > best_good) begin best_d = d; best_good = good; end
            end
        end
    endtask

    // A DC-bin-only spectrum with value A has unnormalized inverse y[n] = A
    // for every n. These cases exercise sign, exact limits, and both clip edges.
    function signed [W-1:0] dc_re(input integer frame);
        case (frame)
            0: dc_re = 12345;  1: dc_re = 0;
            2: dc_re = 32767;  3: dc_re = 32768;  4: dc_re = 65535;
            5: dc_re = -32768; 6: dc_re = -32769; 7: dc_re = -65536;
            default: dc_re = 0;
        endcase
    endfunction
    function signed [W-1:0] dc_im(input integer frame);
        case (frame)
            0: dc_im = -23456; 1: dc_im = 0;
            2: dc_im = -32768; 3: dc_im = -32769; 4: dc_im = -65536;
            5: dc_im = 32767;  6: dc_im = 32768;  7: dc_im = 65535;
            default: dc_im = 0;
        endcase
    endfunction
    function [31:0] dc_expected(input integer frame);
        case (frame)
            0: dc_expected = {16'd12345, -16'sd23456};
            1: dc_expected = 32'b0;
            2, 3, 4: dc_expected = {16'h7fff, 16'h8000};
            5, 6, 7: dc_expected = {16'h8000, 16'h7fff};
            default: dc_expected = 32'bx;
        endcase
    endfunction

    initial begin
        $sformat(fr, "vectors/reoc_out_N%0d.hex", N);
        $sformat(fh, "vectors/hmul_out_N%0d.hex", N);
        $sformat(fy, "vectors/naive_out_N%0d.hex", N);
        $sformat(ftim, "vectors/timing_N%0d.hex", N);
        count_lines(fr, nr); count_lines(fh, nh); count_lines(fy, lines); count_lines(TW_FILE, ntw);
        if (lines <= 0 || nr != lines || nh != lines || lines % P != 0 || lines > MAXL || ntw != P)
            $fatal(1, "Vector sizes do not fit N=%0d", N);
        $readmemh(fr, vr, 0, 4*lines-1); $readmemh(fh, vh, 0, 4*lines-1);
        $readmemh(fy, vy, 0, 4*lines-1); $readmemh(ftim, timing);
        for (i = 0; i < 4*lines; i = i + 1)
            if ((^vr[i] === 1'bx) || (^vh[i] === 1'bx) || (^vy[i] === 1'bx))
                $fatal(1, "Unknown/missing vector word %0d", i);
        for (i = 0; i < 4; i = i + 1)
            if (^timing[i] === 1'bx) $fatal(1, "Unknown/missing timing word %0d", i);
        model1 = timing[2] - timing[1]; // IFFT alone, relative to its own input
        model2 = timing[2] - timing[0]; // REOC + IFFT, relative to H-multiply output

        m = 0; at_re = 0; at_im = 0; ab_re = 0; ab_im = 0;
        ht_re = 0; ht_im = 0; hb_re = 0; hb_im = 0;
        @(negedge clk); @(negedge clk);
        rst = 0;
        for (c = 0; c < lines + MAXD; c = c + 1) begin
            m = c % P;
            if (c < lines) begin
                at_re = vr[4*c]; at_im = vr[4*c+1]; ab_re = vr[4*c+2]; ab_im = vr[4*c+3];
                ht_re = vh[4*c]; ht_im = vh[4*c+1]; hb_re = vh[4*c+2]; hb_im = vh[4*c+3];
            end else begin
                at_re = 0; at_im = 0; ab_re = 0; ab_im = 0;
                ht_re = 0; ht_im = 0; hb_re = 0; hb_im = 0;
            end
            #1;
            cap1[c] = {y1t_re, y1t_im, y1b_re, y1b_im}; labs1[c] = lab1;
            cap2[c] = {y2t_re, y2t_im, y2b_re, y2b_im}; labs2[c] = lab2;
            @(negedge clk);
        end
        find_offset(0, d1, good1); find_offset(1, d2, good2);
        badlab1 = 0; badlab2 = 0;
        for (i = 0; i < lines; i = i + 1) begin
            if (labs1[d1+i] !== i % P) badlab1 = badlab1 + 1;
            if (labs2[d2+i] !== i % P) badlab2 = badlab2 + 1;
        end
        $display("PART 1 IFFT alone: %0d/%0d pairs, delay %0d (model %0d), label errors %0d",
                 good1, lines, d1, model1, badlab1);
        $display("PART 2 REOC->IFFT: %0d/%0d pairs, delay %0d (model %0d), label errors %0d",
                 good2, lines, d2, model2, badlab2);
        if (good1 != lines || good2 != lines || d1 != model1 || d2 != model2 || badlab1 != 0 || badlab2 != 0)
            $fatal(1, "FAIL: IFFT data, timing, or labels differ from model");

        // Reset and restart the standalone DUT with directed spectra.
        rst = 1;
        @(negedge clk); @(negedge clk);
        rst = 0;
        edge_lines = EDGE_FRAMES * P; edge_checked = 0;
        for (c = 0; c < edge_lines + d1; c = c + 1) begin
            m = c % P;
            at_re = 0; at_im = 0; ab_re = 0; ab_im = 0;
            if (c < edge_lines && m == 0) begin
                at_re = dc_re(c/P); at_im = dc_im(c/P);
            end
            #1;
            if (c >= d1) begin
                frame_no = (c - d1) / P;
                want = {dc_expected(frame_no), dc_expected(frame_no)};
                if ({y1t_re, y1t_im, y1b_re, y1b_im} !== want || lab1 !== (c-d1) % P)
                    $fatal(1, "FAIL: directed DC/saturation frame %0d pair %0d: got %h, want %h",
                           frame_no, (c-d1) % P, {y1t_re, y1t_im, y1b_re, y1b_im}, want);
                edge_checked = edge_checked + 1;
            end
            @(negedge clk);
        end
        $display("PART 3: %0d directed pairs passed (DC, signed limits, clipping, restart)", edge_checked);
        $display("PASS: naive IFFT N=%0d, %0d model frames alone and behind REOC", N, lines/P);
        $finish;
    end
endmodule
