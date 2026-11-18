// tb/tb_cascade_il.v
// Two-channel interleaved cascades: Proposed II (ASAP = 1) and the naive baseline (ASAP = 0).
// Run from the repo root, after  python3 model/fft_fixed.py N  and  python3 model/fft_interleaved.py N:
//   iverilog -g2012 -s tb_cascade_il -o sim_il tb/tb_cascade_il.v rtl/cascade_il_asap.v \
//     rtl/cascade_il_naive.v rtl/fft_il.v rtl/core.v rtl/stage.v rtl/butterfly.v rtl/cmult.v \
//     rtl/dsd.v rtl/hmul.v rtl/reoc.v rtl/ifft_naive.v rtl/ifft_asap.v rtl/ifft_asap_core.v
//   vvp sim_il
// Other designs and sizes: add  -Ptb_cascade_il.ASAP=0  and/or  -Ptb_cascade_il.N=256
//
// Three streams are checked on every clock, each against its own vector file:
//   FFT output (17 bits), IFFT output before de-interleaving, and the output port.
// Each stream's valid must rise exactly on the cycle in vectors/il_timing_N<N>.hex
// (from the model's schedule, not the paper), stay high for exactly as many lines
// as were sent, and every line must match bit for bit.
// Before the real run, the testbench resets in the middle of an active stream
// and checks that all three valids drop at once.
`timescale 1ns/1ps
module tb_cascade_il #(parameter N = 16, parameter ASAP = 1);
    localparam W = 17;
    reg clk = 0, rst = 1, in_valid = 0;
    always #5 clk = ~clk;
    reg signed [15:0] it_re = 0, it_im = 0, ib_re = 0, ib_im = 0;
    wire out_valid, fft_valid, ifft_valid;
    wire signed [15:0] ot_re, ot_im, ob_re, ob_im;
    wire [4*W-1:0] fft_pair;
    wire [63:0] ifft_pair;

    generate
        if (ASAP) begin : dut_asap
            cascade_il_asap #(.N(N), .W(W)) dut (
                .clk(clk), .rst(rst), .in_valid(in_valid),
                .in_top_re(it_re), .in_top_im(it_im), .in_bot_re(ib_re), .in_bot_im(ib_im),
                .out_valid(out_valid), .out_top_re(ot_re), .out_top_im(ot_im),
                .out_bot_re(ob_re), .out_bot_im(ob_im),
                .fft_valid(fft_valid), .fft_pair(fft_pair),
                .ifft_valid(ifft_valid), .ifft_pair(ifft_pair));
        end else begin : dut_naive
            cascade_il_naive #(.N(N), .W(W)) dut (
                .clk(clk), .rst(rst), .in_valid(in_valid),
                .in_top_re(it_re), .in_top_im(it_im), .in_bot_re(ib_re), .in_bot_im(ib_im),
                .out_valid(out_valid), .out_top_re(ot_re), .out_top_im(ot_im),
                .out_bot_re(ob_re), .out_bot_im(ob_im),
                .fft_valid(fft_valid), .fft_pair(fft_pair),
                .ifft_valid(ifft_valid), .ifft_pair(ifft_pair));
        end
    endgenerate

    reg [15:0] timing [0:4];
    reg [W-1:0] fr, fi, gr, gi;                    // expected FFT pair, 17-bit fields
    reg [15:0]  ar, ai, br, bi;                    // expected IFFT pair
    reg [15:0]  pr, pi, qr, qi;                    // expected port pair
    integer first_fft, first_ifft, first_out;
    integer fd_in, fd_fft, fd_ifft, fd_out, fields;
    integer cycle, sent, n_fft, n_ifft, n_out;
    reg [8*80-1:0] path;

    task open_or_die(output integer fd, input [8*80-1:0] name);
        begin
            fd = $fopen(name, "r");
            if (fd == 0) $fatal(1, "Cannot open %0s (run the model for N = %0d)", name, N);
        end
    endtask

    initial begin
        $sformat(path, "vectors/il_timing_N%0d.hex", N);
        $readmemh(path, timing);
        if ((^{timing[0], timing[1], timing[2], timing[3], timing[4]}) === 1'bx)
            $fatal(1, "Missing or invalid %0s", path);
        first_fft  = timing[0];
        first_ifft = ASAP ? timing[2] : timing[1];
        first_out  = ASAP ? timing[4] : timing[3];

        $sformat(path, "vectors/il_in_N%0d.hex", N);      open_or_die(fd_in, path);
        $sformat(path, "vectors/il_fft_out_N%0d.hex", N); open_or_die(fd_fft, path);
        if (ASAP) begin
            $sformat(path, "vectors/il_asap_ifft_N%0d.hex", N); open_or_die(fd_ifft, path);
            $sformat(path, "vectors/il_asap_out_N%0d.hex", N);  open_or_die(fd_out, path);
        end else begin
            $sformat(path, "vectors/il_naive_ifft_N%0d.hex", N); open_or_die(fd_ifft, path);
            $sformat(path, "vectors/il_naive_out_N%0d.hex", N);  open_or_die(fd_out, path);
        end

        // ---- reset in the middle of an active stream
        repeat (2) @(negedge clk);
        rst = 0; in_valid = 1; it_re = 123; ib_im = -456;
        repeat (first_out + 3) @(negedge clk);
        if ({out_valid, ifft_valid, fft_valid} !== 3'b111) $fatal(1, "Expected all streams active before reset");
        rst = 1; in_valid = 0;
        @(negedge clk);
        if ({out_valid, ifft_valid, fft_valid} !== 3'b000) $fatal(1, "Reset did not flush the valids");
        rst = 0;

        // ---- the real run: one input line per clock, three streams checked every clock
        cycle = 0; sent = 0; n_fft = 0; n_ifft = 0; n_out = 0;
        while (cycle <= sent + first_out) begin
            fields = $fscanf(fd_in, "%h %h %h %h", it_re, it_im, ib_re, ib_im);
            in_valid = (fields == 4);
            if (in_valid) sent = sent + 1;
            else if (fields > 0 || !$feof(fd_in)) $fatal(1, "Invalid input row %0d", sent);
            #1;
            if (fft_valid !== (cycle >= first_fft && cycle < first_fft + sent))
                $fatal(1, "Wrong FFT valid at cycle %0d (model: first pair at %0d)", cycle, first_fft);
            if (ifft_valid !== (cycle >= first_ifft && cycle < first_ifft + sent))
                $fatal(1, "Wrong IFFT valid at cycle %0d (model: first pair at %0d)", cycle, first_ifft);
            if (out_valid !== (cycle >= first_out && cycle < first_out + sent))
                $fatal(1, "Wrong port valid at cycle %0d (model: first sample at %0d)", cycle, first_out);
            if (fft_valid) begin
                if ($fscanf(fd_fft, "%h %h %h %h", fr, fi, gr, gi) != 4) $fatal(1, "Short il_fft_out file");
                if (fft_pair !== {fr, fi, gr, gi})
                    $fatal(1, "FFT line %0d (frame %0d, channel %s): got %h, want %h",
                           n_fft, n_fft / N, ((n_fft % N) < N/2) ? "X" : "Y", fft_pair, {fr, fi, gr, gi});
                n_fft = n_fft + 1;
            end
            if (ifft_valid) begin
                if ($fscanf(fd_ifft, "%h %h %h %h", ar, ai, br, bi) != 4) $fatal(1, "Short IFFT file");
                if (ifft_pair !== {ar, ai, br, bi})
                    $fatal(1, "IFFT line %0d (frame %0d, channel %s): got %h, want %h",
                           n_ifft, n_ifft / N, ((n_ifft % N) < N/2) ? "X" : "Y", ifft_pair, {ar, ai, br, bi});
                n_ifft = n_ifft + 1;
            end
            if (out_valid) begin
                if ($fscanf(fd_out, "%h %h %h %h", pr, pi, qr, qi) != 4) $fatal(1, "Short port file");
                if ({ot_re, ot_im, ob_re, ob_im} !== {pr, pi, qr, qi})
                    $fatal(1, "Port line %0d (frame %0d, sample %0d): got X %h %h Y %h %h, want X %h %h Y %h %h",
                           n_out, n_out / N, n_out % N, ot_re, ot_im, ob_re, ob_im, pr, pi, qr, qi);
                n_out = n_out + 1;
            end
            @(negedge clk);
            cycle = cycle + 1;
        end
        if (sent == 0 || sent % N != 0 || n_fft != sent || n_ifft != sent || n_out != sent)
            $fatal(1, "Incomplete streams: sent %0d, FFT %0d, IFFT %0d, port %0d", sent, n_fft, n_ifft, n_out);
        if ($fscanf(fd_out, "%h", pr) > 0 || !$feof(fd_out)) $fatal(1, "Extra port reference data");
        $fclose(fd_in); $fclose(fd_fft); $fclose(fd_ifft); $fclose(fd_out);
        if (ASAP) $display("PASS Proposed II (ASAP) interleaved cascade, N = %0d: %0d frame pairs, %0d bit-exact lines per stream",
                           N, sent / N, sent);
        else      $display("PASS naive interleaved cascade, N = %0d: %0d frame pairs, %0d bit-exact lines per stream",
                           N, sent / N, sent);
        $display("     first FFT pair at cycle %0d, first IFFT pair at %0d, first port sample at %0d",
                 first_fft, first_ifft, first_out);
        $finish;
    end
endmodule
