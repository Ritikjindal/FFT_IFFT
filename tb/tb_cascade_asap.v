// Run from the repo root. Select tb_cascade_asap (16) or tb_cascade_asap_<N> for larger sizes.
`timescale 1ns/1ps
module tb_cascade_asap #(parameter N = 16);
    localparam P = N/2;
    reg clk = 0, rst = 1, in_valid = 0;
    always #5 clk = ~clk;
    reg signed [15:0] it_re = 0, it_im = 0, ib_re = 0, ib_im = 0;
    wire out_valid;
    wire signed [15:0] ot_re, ot_im, ob_re, ob_im;
    cascade_asap #(.N(N)) dut (
        .clk(clk), .rst(rst), .in_valid(in_valid),
        .in_top_re(it_re), .in_top_im(it_im), .in_bot_re(ib_re), .in_bot_im(ib_im),
        .out_valid(out_valid), .out_top_re(ot_re), .out_top_im(ot_im),
        .out_bot_re(ob_re), .out_bot_im(ob_im));

    // Drive the inverse directly for the clamp test. A DC-only spectrum
    // produces the same complex value on every output of an unscaled IFFT.
    reg dc_valid = 0;
    reg [$clog2(P)-1:0] dc_slot = 0;
    reg signed [16:0] dc_re = 0, dc_im = 0;
    wire dc_out_valid;
    wire [63:0] dc_pair;
    ifft_asap #(.N(N)) inverse_dc (
        .clk(clk), .rst(rst), .in_valid(dc_valid), .m(dc_slot),
        .in_top_re(dc_re), .in_top_im(dc_im), .in_bot_re(17'sd0), .in_bot_im(17'sd0),
        .out_valid(dc_out_valid), .out_top_re(dc_pair[63:48]), .out_top_im(dc_pair[47:32]),
        .out_bot_re(dc_pair[31:16]), .out_bot_im(dc_pair[15:0]));

    localparam DC_FRAMES = 6;
    reg signed [16:0] real_dc [0:DC_FRAMES-1], imag_dc [0:DC_FRAMES-1];
    reg [31:0] clipped_dc [0:DC_FRAMES-1];
    reg [15:0] timing [0:3], tr, ti, br, bi;
    integer first, inverse_latency, cycle, sent, checked, fd_in, fd_ref, fields, frame;
    reg expect_valid;
    reg [8*64-1:0] vector_path;
    initial begin
        $sformat(vector_path, "vectors/timing_N%0d.hex", N);
        $readmemh(vector_path, timing);
        if ((^{timing[0], timing[3]}) === 1'bx || timing[3] <= timing[0])
            $fatal(1, "Missing or invalid model timing");
        first = timing[3];
        inverse_latency = first - timing[0];
        $sformat(vector_path, "vectors/fft_in_N%0d.hex", N);
        fd_in = $fopen(vector_path, "r");
        $sformat(vector_path, "vectors/asap_out_N%0d.hex", N);
        fd_ref = $fopen(vector_path, "r");
        if (!fd_in || !fd_ref) $fatal(1, "Cannot open cascade vectors");

        // Interrupt an active stream and restart the vector run at slot zero.
        repeat (2) @(negedge clk);
        rst = 0; in_valid = 1; it_re = 123; ib_im = -456;
        repeat (first + 3) @(negedge clk);
        if (out_valid !== 1) $fatal(1, "Expected active output before reset");
        rst = 1; in_valid = 0;
        @(negedge clk);
        if (out_valid !== 0) $fatal(1, "Reset did not flush the cascade");
        rst = 0;

        cycle = 0; sent = 0; checked = 0;
        while (cycle <= sent + first) begin
            fields = $fscanf(fd_in, "%h %h %h %h", it_re, it_im, ib_re, ib_im);
            in_valid = (fields == 4);
            if (in_valid) sent = sent + 1;
            else if (fields > 0 || !$feof(fd_in)) $fatal(1, "Invalid input row %0d", sent);
            #1;
            expect_valid = cycle >= first && cycle < first + sent;
            if (out_valid !== expect_valid) $fatal(1, "Wrong cascade valid at cycle %0d", cycle);
            if (out_valid) begin
                fields = $fscanf(fd_ref, "%h %h %h %h", tr, ti, br, bi);
                if (fields != 4 || (^{tr,ti,br,bi}) === 1'bx)
                    $fatal(1, "Invalid reference row %0d", checked);
                if ({ot_re,ot_im,ob_re,ob_im} !== {tr,ti,br,bi})
                    $fatal(1, "Frame %0d slot %0d: got %h %h %h %h, want %h %h %h %h",
                           checked/P, checked%P, ot_re,ot_im,ob_re,ob_im, tr,ti,br,bi);
                checked = checked + 1;
            end
            @(negedge clk);
            cycle = cycle + 1;
        end
        if (!checked || checked != sent || checked % P != 0) $fatal(1, "Incomplete frame stream");
        fields = $fscanf(fd_ref, "%h", tr);
        if (fields > 0 || !$feof(fd_ref)) $fatal(1, "Extra cascade reference data");
        $fclose(fd_in); $fclose(fd_ref);
        $display("PASS %0d-point cascade: %0d frames, %0d bit-exact pairs, first cycle %0d",
                 N, checked/P, checked, first);

        real_dc[0] =  32766; imag_dc[0] = -32767; clipped_dc[0] = 32'h7ffe_8001;
        real_dc[1] =  32767; imag_dc[1] = -32768; clipped_dc[1] = 32'h7fff_8000;
        real_dc[2] =  32768; imag_dc[2] = -32769; clipped_dc[2] = 32'h7fff_8000;
        real_dc[3] = -32769; imag_dc[3] =  32768; clipped_dc[3] = 32'h8000_7fff;
        real_dc[4] = -65536; imag_dc[4] =  65535; clipped_dc[4] = 32'h8000_7fff;
        real_dc[5] =      0; imag_dc[5] =     -1; clipped_dc[5] = 32'h0000_ffff;
        rst = 1;
        @(negedge clk);
        rst = 0;
        for (cycle = 0; cycle <= P*DC_FRAMES + inverse_latency; cycle = cycle + 1) begin
            dc_slot = cycle % P;
            dc_valid = cycle < P*DC_FRAMES;
            dc_re = 0; dc_im = 0;
            if (dc_valid && dc_slot == 0) begin
                dc_re = real_dc[cycle/P]; dc_im = imag_dc[cycle/P];
            end
            #1;
            expect_valid = cycle >= inverse_latency && cycle < P*DC_FRAMES + inverse_latency;
            if (dc_out_valid !== expect_valid) $fatal(1, "Wrong inverse valid at cycle %0d", cycle);
            if (dc_out_valid) begin
                frame = (cycle - inverse_latency)/P;
                if (dc_pair !== {clipped_dc[frame], clipped_dc[frame]})
                    $fatal(1, "Clamp frame %0d: got %h, expected both lanes %h", frame, dc_pair, clipped_dc[frame]);
            end
            @(negedge clk);
        end
        $display("PASS Q1.15 output clamp: %0d DC frames, both lanes", DC_FRAMES);
        $finish;
    end
endmodule

module tb_cascade_asap_32;
    tb_cascade_asap #(.N(32)) test();
endmodule

module tb_cascade_asap_64;
    tb_cascade_asap #(.N(64)) test();
endmodule

module tb_cascade_asap_128;
    tb_cascade_asap #(.N(128)) test();
endmodule

module tb_cascade_asap_256;
    tb_cascade_asap #(.N(256)) test();
endmodule

module tb_cascade_asap_512;
    tb_cascade_asap #(.N(512)) test();
endmodule

module tb_cascade_asap_1024;
    tb_cascade_asap #(.N(1024)) test();
endmodule
