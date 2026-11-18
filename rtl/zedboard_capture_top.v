// ZedBoard single-frame self-test. USE_ASAP is selected at elaboration.
// LED results remain latched until a new debounced press. Active-high button/LEDs.
// ILA: trigger on in_valid and capture cycle, fft_valid/fft_pair, out_valid/ifft_pair.
module zedboard_capture_top #(
    parameter USE_ASAP = 1,
    parameter DEBOUNCE_BITS = 20
) (
    input clk,
    input start_btn,
    input [6:0] read_control, // AXI GPIO channel 1: {ack, stream, pair, component}
    output [31:0] read_data, // AXI GPIO channel 2; both channels use clk
    output reg pass_led = 0,
    output reg fail_led = 0
);
    localparam FFT_FIRST = 11;
    localparam IFFT_FIRST = USE_ASAP ? 18 : 21;

    (* ASYNC_REG = "TRUE" *) reg [1:0] button_sync = 0;
    reg button_down = 0;
    reg [DEBOUNCE_BITS-1:0] debounce_count = 0;
    wire start = !button_down && button_sync[1] && (&debounce_count);
    always @(posedge clk) begin
        button_sync <= {button_sync[0], start_btn};
        if (button_sync[1] == button_down)
            debounce_count <= 0;
        else if (&debounce_count) begin
            button_down <= button_sync[1];
            debounce_count <= 0;
        end else
            debounce_count <= debounce_count + 1'b1;
    end

    reg [63:0] stimulus [0:7];
    reg [67:0] fft_reference [0:7];
    reg [63:0] ifft_reference [0:7];
    initial $readmemh("vectors/fpga_input_N16.mem", stimulus);
    initial $readmemh("vectors/fpga_fft_out_N16.mem", fft_reference);

    reg running = 0;
    reg [4:0] cycle = 0;
    // The cascade is held in synchronous reset while idle. Cycle 0 is
    // the first input immediately after the start edge releases that reset.
    wire in_valid = running && cycle < 8;
    wire [63:0] input_pair = in_valid ? stimulus[cycle[2:0]] : 64'd0;
    wire fft_valid, out_valid;
    wire [67:0] fft_pair;
    wire [63:0] ifft_pair;

    generate
        if (USE_ASAP) begin : asap
            initial $readmemh("vectors/fpga_asap_out_N16.mem", ifft_reference);
            cascade_asap #(.N(16), .TW_FILE(""), .H_FILE("")) dut (
                .clk(clk), .rst(!running), .in_valid(in_valid),
                .in_top_re(input_pair[63:48]), .in_top_im(input_pair[47:32]),
                .in_bot_re(input_pair[31:16]), .in_bot_im(input_pair[15:0]),
                .fft_valid(fft_valid), .fft_pair(fft_pair), .out_valid(out_valid),
                .out_top_re(ifft_pair[63:48]), .out_top_im(ifft_pair[47:32]),
                .out_bot_re(ifft_pair[31:16]), .out_bot_im(ifft_pair[15:0]));
        end else begin : naive
            initial $readmemh("vectors/fpga_naive_out_N16.mem", ifft_reference);
            cascade_naive #(.N(16), .TW_FILE(""), .H_FILE("")) dut (
                .clk(clk), .rst(!running), .in_valid(in_valid),
                .in_top_re(input_pair[63:48]), .in_top_im(input_pair[47:32]),
                .in_bot_re(input_pair[31:16]), .in_bot_im(input_pair[15:0]),
                .fft_valid(fft_valid), .fft_pair(fft_pair), .out_valid(out_valid),
                .out_top_re(ifft_pair[63:48]), .out_top_im(ifft_pair[47:32]),
                .out_bot_re(ifft_pair[31:16]), .out_bot_im(ifft_pair[15:0]));
        end
    endgenerate

    wire expect_fft = cycle >= FFT_FIRST && cycle < FFT_FIRST + 8;
    wire expect_ifft = cycle >= IFFT_FIRST && cycle < IFFT_FIRST + 8;
    wire [2:0] fft_row = cycle - FFT_FIRST;
    wire [2:0] ifft_row = cycle - IFFT_FIRST;
    wire mismatch = (fft_valid != expect_fft) || (out_valid != expect_ifft) ||
                    (expect_fft && fft_pair != fft_reference[fft_row]) ||
                    (expect_ifft && ifft_pair != ifft_reference[ifft_row]);

    // Independent writes allow the final FFT pair and first IFFT pair to
    // arrive together. Only measured DUT data enters the capture memories.
    reg [67:0] fft_capture [0:7];
    reg [63:0] ifft_capture [0:7];
    reg [3:0] fft_count = 0, ifft_count = 0;
    reg ready = 0;
    wire [2:0] read_row = read_control[4:2];
    wire [1:0] field = 2'd3 - read_control[1:0]; // top real is the MSB field
    wire [67:0] fft_word = fft_capture[read_row];
    wire [63:0] ifft_word = ifft_capture[read_row];
    wire [16:0] sample = read_control[5] ? {1'b0, ifft_word[field*16 +: 16]}
                                         : fft_word[field*17 +: 17];
    wire complete_frame = fft_count == 8 && ifft_count == 8;
    assign read_data = {11'd0, complete_frame, (USE_ASAP != 0), pass_led, ready, sample};

    always @(posedge clk) begin
        if (!running) begin
            if (read_control[6])
                ready <= 0;
            if (start && !ready) begin
                running <= 1;
                fft_count <= 0;
                ifft_count <= 0;
                cycle <= 0;
                pass_led <= 0;
                fail_led <= 0;
            end
        end else begin
            if (fft_valid && fft_count < 8) begin
                fft_capture[fft_count[2:0]] <= fft_pair;
                fft_count <= fft_count + 1'b1;
            end
            if (out_valid && ifft_count < 8) begin
                ifft_capture[ifft_count[2:0]] <= ifft_pair;
                ifft_count <= ifft_count + 1'b1;
            end
            if (mismatch)
                fail_led <= 1;
            // Include the first drain cycle: both valid signals should be low.
            if (cycle == IFFT_FIRST + 8) begin
                ready <= 1;
                pass_led <= !fail_led && !mismatch;
                running <= 0;
            end else
                cycle <= cycle + 1'b1;
        end
    end
endmodule
