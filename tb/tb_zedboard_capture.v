`timescale 1ns/1ps
// Simulation-only file writer, using the same read addresses as the ARM application.
module tb_zedboard_capture #(parameter USE_ASAP = 1, N = 16, INTERLEAVED = 0);
    localparam CAPTURE_ROWS = INTERLEAVED ? N : N / 2;
    localparam STREAM_FIELDS = 4 * CAPTURE_ROWS;
    localparam CONTROL_WIDTH = $clog2(CAPTURE_ROWS) + 4;
    reg clk = 0, start_btn = 0;
    always #5 clk = ~clk;
    reg [CONTROL_WIDTH-1:0] control = 0;
    wire [31:0] data;
    wire pass_led, fail_led;
    zedboard_capture_top #(.N(N), .USE_ASAP(USE_ASAP), .DEBOUNCE_BITS(2), .INTERLEAVED(INTERLEAVED)) dut (
        .clk(clk), .start_btn(start_btn), .read_control(control), .read_data(data),
        .pass_led(pass_led), .fail_led(fail_led));

    task press;
        begin
            @(negedge clk); start_btn = 1;
            repeat (10) @(negedge clk);
            start_btn = 0;
            repeat (10) @(negedge clk);
        end
    endtask

    integer fd, addr, run;
    reg [16:0] first_word;
    initial begin
        for (run = 0; run < 2; run = run + 1) begin
            press;
            wait (data[17] === 1'b1);
            @(negedge clk);
            if ({data[20],data[19],data[18],pass_led,fail_led} !==
                {1'b1,(USE_ASAP != 0),3'b110}) $fatal(1, "Unexpected completion status");
            first_word = data[16:0];
            press; // unread data must survive another button press
            if (dut.running !== 0 || data[17] !== 1 || data[16:0] !== first_word)
                $fatal(1, "Unread frame was released");
            if (USE_ASAP) fd = $fopen("capture_asap_sim.txt", "w");
            else          fd = $fopen("capture_naive_sim.txt", "w");
            if (!fd) $fatal(1, "Cannot create simulation capture");
            if (USE_ASAP) $fdisplay(fd, "BEGIN ASAP PASS");
            else          $fdisplay(fd, "BEGIN NAIVE PASS");
            for (addr = 0; addr < 2 * STREAM_FIELDS; addr = addr + 1) begin
                if (addr == 0) $fdisplay(fd, "FFT");
                if (addr == STREAM_FIELDS) $fdisplay(fd, "IFFT");
                control = addr;
                @(negedge clk);
                if ((^data) === 1'bx) $fatal(1, "Unknown readout at address %0d", addr);
                if (addr < STREAM_FIELDS) $fwrite(fd, "%05h", data[16:0]);
                else           $fwrite(fd, "%04h", data[15:0]);
                if (addr % 4 == 3) $fwrite(fd, "\n");
                else               $fwrite(fd, " ");
            end
            $fdisplay(fd, "END");
            $fclose(fd);
            control = 1 << (CONTROL_WIDTH - 1);
            @(negedge clk);
            if (data[17] !== 0) $fatal(1, "Frame acknowledgement failed");
            control = 0;
        end
        $display("PASS: captured two frames through the processor readout");
        $finish;
    end
    initial #(800 * N) $fatal(1, "Capture timed out");
endmodule

module tb_zedboard_capture_naive #(parameter N = 16);
    tb_zedboard_capture #(.USE_ASAP(0), .N(N)) test();
endmodule
