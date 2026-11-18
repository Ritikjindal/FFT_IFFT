// Complete baseline cascade test. Run from the repository root:
// iverilog -g2012 -s tb_cascade_naive -o sim_cascade tb/tb_cascade_naive.v rtl/cascade_naive.v rtl/fft.v rtl/hmul.v rtl/reoc.v rtl/ifft_naive.v rtl/core.v rtl/stage.v rtl/butterfly.v rtl/cmult.v rtl/dsd.v
// vvp sim_cascade
// Optional +CAPTURE=<file> saves the first run's measured output for software checks.
// All file lengths and expected timings come from vectors, not paper constants.
// Select a project size with e.g. -Ptb_cascade_naive.N=256.
// Optional TW_FILE and H_FILE parameters override the corresponding ROMs.
// The vectors for that N must exist: python3 model/fft_fixed.py 256
// Test twice: cold start, then reset during an active stream and restart with
// the input frames rotated. The latter checks stale REOC data and valid flushing.
`timescale 1ns/1ps
module tb_cascade_naive;
    parameter N       = 16;
    parameter TW_FILE = "";
    parameter H_FILE  = "";
    localparam W = 17;
    localparam P = N/2;
    localparam CB = $clog2(P);
    localparam MAXL = 32*P;                        // array capacity: up to 32 frames (not a test value)
    localparam MAXD = 4*N;                         // latency search window

    reg clk = 0, rst = 1, in_valid = 0;
    always #5 clk = ~clk;
    reg signed [15:0] it_re = 0, it_im = 0, ib_re = 0, ib_im = 0;
    wire signed [15:0] ot_re, ot_im, ob_re, ob_im;
    wire out_valid;
    cascade_naive #(.N(N), .W(W), .TW_FILE(TW_FILE), .H_FILE(H_FILE)) dut (
        .clk(clk), .rst(rst), .in_valid(in_valid),
        .in_top_re(it_re), .in_top_im(it_im), .in_bot_re(ib_re), .in_bot_im(ib_im),
        .out_valid(out_valid),
        .out_top_re(ot_re), .out_top_im(ot_im), .out_bot_re(ob_re), .out_bot_im(ob_im));

    reg [15:0] vin [0:4*MAXL-1], vy [0:4*MAXL-1], timing [0:3];
    reg [W-1:0] vf [0:4*MAXL-1], vh [0:4*MAXL-1], vr [0:4*MAXL-1];
    reg [4*W-1:0] cf [0:MAXL+MAXD-1], ch [0:MAXL+MAXD-1], cr [0:MAXL+MAXD-1];
    reg [63:0] cy [0:MAXL+MAXD-1];
    reg [CB-1:0] lf [0:MAXL+MAXD-1], lr [0:MAXL+MAXD-1], ly [0:MAXL+MAXD-1];
    reg cv [0:MAXL+MAXD-1], fv [0:MAXL+MAXD-1];
    reg [8*128-1:0] fin, ff, fh, fr, fy, ftim;
    reg [8*128-1:0] tw_path, h_path;
    reg [8*512-1:0] capture_name;
    integer capture_fd = 0;
    integer lines, nf, nh, nr, ny, ntw, nrom, i, c;
    integer measured [0:3];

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

    // Select an expected frame without changing its within-frame ordering.
    function integer row(input integer k, input integer first_frame);
        row = (k + first_frame*P) % lines;
    endfunction

    task drive_row(input integer k);
        begin
            it_re = vin[4*k]; it_im = vin[4*k+1];
            ib_re = vin[4*k+2]; ib_im = vin[4*k+3];
        end
    endtask

    function match(input integer tap_no, input integer cycle_no, input integer k);
        case (tap_no)
            0: match = cf[cycle_no] === {vf[4*k], vf[4*k+1], vf[4*k+2], vf[4*k+3]};
            1: match = ch[cycle_no] === {vh[4*k], vh[4*k+1], vh[4*k+2], vh[4*k+3]};
            2: match = cr[cycle_no] === {vr[4*k], vr[4*k+1], vr[4*k+2], vr[4*k+3]};
            3: match = cy[cycle_no] === {vy[4*k], vy[4*k+1], vy[4*k+2], vy[4*k+3]};
            default: match = 0;
        endcase
    endfunction

    task reset_stream;
        begin
            @(negedge clk);
            rst = 1; in_valid = 0;
            it_re = 0; it_im = 0; ib_re = 0; ib_im = 0;
            repeat (2) begin
                @(posedge clk); #1;
                if (out_valid !== 1'b0 || dut.fft_valid !== 1'b0)
                    $fatal(1, "Reset did not clear valid");
            end
            @(negedge clk);
            rst = 0;                            // next task supplies cycle 0 now
        end
    endtask

    task run_stream(input integer run_no, input integer first_frame);
        integer c, k, tap_no, d, good, best_good, best_d, expected_d;
        integer label_errors, valid_errors, valid_count, fft_valid_errors;
        begin
            for (c = 0; c < lines + MAXD; c = c + 1) begin
                in_valid = (c < lines);
                if (c < lines) drive_row(row(c, first_frame));
                else begin it_re = 0; it_im = 0; ib_re = 0; ib_im = 0; end
                #1;
                cf[c] = {dut.ft_re, dut.ft_im, dut.fb_re, dut.fb_im};
                ch[c] = {dut.ht_re, dut.ht_im, dut.hb_re, dut.hb_im};
                cr[c] = {dut.rt_re, dut.rt_im, dut.rb_re, dut.rb_im};
                cy[c] = {ot_re, ot_im, ob_re, ob_im};
                lf[c] = dut.fft_lab; lr[c] = dut.reoc_lab; ly[c] = dut.ifft_lab;
                fv[c] = dut.fft_valid; cv[c] = out_valid;
                @(negedge clk);
            end

            // Locate the data itself; do not use out_valid to decide what to check.
            for (tap_no = 0; tap_no < 4; tap_no = tap_no + 1) begin
                best_good = -1; best_d = 0;
                // Count matching pairs from the start of the stream and stop at the
                // first mismatch: a wrong offset fails within a pair or two, so large N
                // stays fast. best_d is the offset with the longest matching run.
                for (d = 0; d < MAXD; d = d + 1) begin
                    good = 0;
                    for (k = 0; k < lines && good == k; k = k + 1)
                        if (match(tap_no, d+k, row(k, first_frame))) good = good + 1;
                    if (good > best_good) begin best_good = good; best_d = d; end
                end
                measured[tap_no] = best_d;
                expected_d = (tap_no < 2) ? timing[0] : timing[tap_no-1];
                $display("RUN %0d tap %0d (0=FFT 1=H 2=REOC 3=output): %0d/%0d pairs, cycle %0d (model %0d)",
                         run_no, tap_no, best_good, lines, best_d, expected_d);
                if (best_good != lines || best_d != expected_d) begin
                    for (k = 0; k < lines; k = k + 1)
                        if (!match(tap_no, best_d+k, row(k, first_frame))) begin
                            $display("First mismatch: tap %0d, output pair %0d, expected file row %0d",
                                     tap_no, k, row(k, first_frame));
                            $fatal(1, "Data mismatch");
                        end
                    $fatal(1, "Measured latency mismatch");
                end
            end

            label_errors = 0;
            for (k = 0; k < lines; k = k + 1) begin
                if (lf[measured[0]+k] !== k % P) label_errors = label_errors + 1;
                if (lr[measured[2]+k] !== k % P) label_errors = label_errors + 1;
                if (ly[measured[3]+k] !== k % P) label_errors = label_errors + 1;
            end
            valid_errors = 0; valid_count = 0; fft_valid_errors = 0;
            for (c = 0; c < lines + MAXD; c = c + 1) begin
                if (cv[c] === 1'b1) valid_count = valid_count + 1;
                if (cv[c] !== (c >= measured[3] && c < measured[3]+lines)) valid_errors = valid_errors + 1;
                if (fv[c] !== (c >= measured[0] && c < measured[0]+lines)) fft_valid_errors = fft_valid_errors + 1;
            end
            $display("RUN %0d: label errors %0d, out_valid count %0d, valid errors %0d, FFT valid errors %0d",
                     run_no, label_errors, valid_count, valid_errors, fft_valid_errors);
            if (label_errors || valid_errors || fft_valid_errors || valid_count != lines)
                $fatal(1, "Labels or validity differ from measured data timing");
            if (dut.LAT != measured[3] || dut.FFT_LAT != measured[0] ||
                dut.REOC_LAT != measured[2]-measured[1] || dut.IFFT_LAT != measured[3]-measured[2])
                $fatal(1, "RTL latency calculation differs from measured data timing");

            if (run_no == 1 && capture_fd != 0)
                for (k = 0; k < lines; k = k + 1)
                    $fdisplay(capture_fd, "%016h", cy[measured[3]+k]);
        end
    endtask

    initial begin
        $sformat(fin, "vectors/fft_in_N%0d.hex", N);
        $sformat(ff, "vectors/fft_out_N%0d.hex", N);
        $sformat(fh, "vectors/hmul_out_N%0d.hex", N);
        $sformat(fr, "vectors/reoc_out_N%0d.hex", N);
        $sformat(fy, "vectors/naive_out_N%0d.hex", N);
        $sformat(ftim, "vectors/timing_N%0d.hex", N);
        count_lines(fin, lines); count_lines(ff, nf); count_lines(fh, nh);
        count_lines(fr, nr); count_lines(fy, ny);
        $sformat(tw_path, "vectors/twiddle_A_N%0d.mem", N);
        $sformat(h_path, "vectors/h_rom_N%0d.hex", N);
        if (TW_FILE != "") tw_path = TW_FILE;
        if (H_FILE != "") h_path = H_FILE;
        count_lines(tw_path, ntw); count_lines(h_path, nrom);
        if (lines <= 0 || lines % P != 0 || lines > MAXL || nf != lines || nh != lines || nr != lines ||
            ny != lines || ntw != P || nrom != P) $fatal(1, "Vector sizes do not fit N=%0d", N);
        $readmemh(fin, vin, 0, 4*lines-1); $readmemh(ff, vf, 0, 4*lines-1);
        $readmemh(fh, vh, 0, 4*lines-1); $readmemh(fr, vr, 0, 4*lines-1);
        $readmemh(fy, vy, 0, 4*lines-1); $readmemh(ftim, timing);
        for (i = 0; i < 4*lines; i = i + 1)
            if ((^vin[i] === 1'bx) || (^vf[i] === 1'bx) || (^vh[i] === 1'bx) ||
                (^vr[i] === 1'bx) || (^vy[i] === 1'bx)) $fatal(1, "Unknown/missing vector word %0d", i);
        for (i = 0; i < 4; i = i + 1)
            if ((^timing[i] === 1'bx) || timing[i] >= MAXD) $fatal(1, "Invalid timing word %0d", i);
        if ($value$plusargs("CAPTURE=%s", capture_name)) begin
            capture_fd = $fopen(capture_name, "w");
            if (capture_fd == 0) $fatal(1, "Cannot open capture file %0s", capture_name);
        end
        $display("Baseline N=%0d: %0d frames, calculated latency %0d = FFT %0d + REOC %0d + IFFT %0d",
                 N, lines/P, dut.LAT, dut.FFT_LAT, dut.REOC_LAT, dut.IFFT_LAT);
        reset_stream;
        run_stream(1, 0);

        // Put new data in flight, then reset before draining it. The subsequent
        // full run starts with a different frame, exposing stale-data mistakes.
        reset_stream;
        for (c = 0; c < MAXD; c = c + 1) begin
            in_valid = 1; drive_row(c % lines);
            #1;
            if (c == MAXD-1 && out_valid !== 1'b1) $fatal(1, "Reset test did not reach an active output");
            @(negedge clk);
        end
        reset_stream;
        run_stream(2, 1);
        if (capture_fd != 0) $fclose(capture_fd);
        $display("PASS: naive cascade N=%0d, %0d frames per run, latency %0d, data/labels/valid/reset checked",
                 N, lines/P, measured[3]);
        $finish;
    end
endmodule
