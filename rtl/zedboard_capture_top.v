// ZedBoard self-test for one cascade; USE_ASAP selects it at elaboration.
// One debounced press plays every model frame back to back into the cascade and
// checks, on every clock, the FFT output and the final output against the model:
// the data, and that each valid is high exactly on the cycles the model predicts.
// No expected number is typed in here. fpga_info_N<N>.mem (from model/fft_fixed.py)
// gives the row count and the model's first-output cycles; the other fpga_*_N<N>.mem
// files give the data. LEDs stay latched until the next accepted press.
// The first frame (N/2 rows, or N rows for two channels) is kept for the processor to read
// over AXI GPIO. ILA: trigger on in_valid; capture cycle, fft_valid/fft_pair,
// out_valid/ifft_pair, mismatch.
module zedboard_capture_top #(
    parameter N = 16,
    parameter USE_ASAP = 1,
    parameter MAX_FRAMES = 16,             // ROM capacity in frames, not a test value
    parameter DEBOUNCE_BITS = 20,
    parameter INTERLEAVED = 0
) (
    input clk,
    input start_btn,
    input [$clog2(INTERLEAVED ? N : N/2)+3:0] read_control, // {ack, stream, row, component}
    output [31:0] read_data,               // AXI GPIO channel 2; both channels use clk
    output reg pass_led = 0,
    output reg fail_led = 0
);
    localparam P     = INTERLEAVED ? N : N / 2; // rows per capture
    localparam B     = $clog2(P);          // pair address bits
    localparam DEPTH = MAX_FRAMES * P;     // ROM rows
    localparam AW    = $clog2(DEPTH);
    localparam CW    = $clog2(DEPTH + 4*N);// cycle counter; info_ok checks the run fits

    // ---------------- start button: synchronize, debounce, one pulse per press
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

    // ---------------- ROMs from the fixed-point reference vectors
    reg [15:0] info [0:3];                 // rows, FFT first, ASAP first, naive first
    reg [63:0] stimulus_rom [0:DEPTH-1];
    reg [67:0] fft_rom      [0:DEPTH-1];
    reg [63:0] ifft_rom     [0:DEPTH-1];
    // One literal file name per size (a ?: chain of names pads the shorter ones).
    generate
        if (INTERLEAVED) begin : roms_interleaved
            initial begin
                $readmemh("vectors/fpga_il_info.mem", info);
                $readmemh("vectors/fpga_il_input.mem", stimulus_rom);
                $readmemh("vectors/fpga_il_fft_out.mem", fft_rom);
                $readmemh("vectors/fpga_il_out.mem", ifft_rom);
            end
        end
        else if (N == 16) begin : roms_16
            initial begin
                $readmemh("vectors/fpga_info_N16.mem", info);
                $readmemh("vectors/fpga_input_N16.mem", stimulus_rom);
                $readmemh("vectors/fpga_fft_out_N16.mem", fft_rom);
                if (USE_ASAP) $readmemh("vectors/fpga_asap_out_N16.mem", ifft_rom);
                else          $readmemh("vectors/fpga_naive_out_N16.mem", ifft_rom);
            end
        end
        else if (N == 32) begin : roms_32
            initial begin
                $readmemh("vectors/fpga_info_N32.mem", info);
                $readmemh("vectors/fpga_input_N32.mem", stimulus_rom);
                $readmemh("vectors/fpga_fft_out_N32.mem", fft_rom);
                if (USE_ASAP) $readmemh("vectors/fpga_asap_out_N32.mem", ifft_rom);
                else          $readmemh("vectors/fpga_naive_out_N32.mem", ifft_rom);
            end
        end
        else if (N == 64) begin : roms_64
            initial begin
                $readmemh("vectors/fpga_info_N64.mem", info);
                $readmemh("vectors/fpga_input_N64.mem", stimulus_rom);
                $readmemh("vectors/fpga_fft_out_N64.mem", fft_rom);
                if (USE_ASAP) $readmemh("vectors/fpga_asap_out_N64.mem", ifft_rom);
                else          $readmemh("vectors/fpga_naive_out_N64.mem", ifft_rom);
            end
        end
        else if (N == 128) begin : roms_128
            initial begin
                $readmemh("vectors/fpga_info_N128.mem", info);
                $readmemh("vectors/fpga_input_N128.mem", stimulus_rom);
                $readmemh("vectors/fpga_fft_out_N128.mem", fft_rom);
                if (USE_ASAP) $readmemh("vectors/fpga_asap_out_N128.mem", ifft_rom);
                else          $readmemh("vectors/fpga_naive_out_N128.mem", ifft_rom);
            end
        end
        else if (N == 256) begin : roms_256
            initial begin
                $readmemh("vectors/fpga_info_N256.mem", info);
                $readmemh("vectors/fpga_input_N256.mem", stimulus_rom);
                $readmemh("vectors/fpga_fft_out_N256.mem", fft_rom);
                if (USE_ASAP) $readmemh("vectors/fpga_asap_out_N256.mem", ifft_rom);
                else          $readmemh("vectors/fpga_naive_out_N256.mem", ifft_rom);
            end
        end
        else if (N == 512) begin : roms_512
            initial begin
                $readmemh("vectors/fpga_info_N512.mem", info);
                $readmemh("vectors/fpga_input_N512.mem", stimulus_rom);
                $readmemh("vectors/fpga_fft_out_N512.mem", fft_rom);
                if (USE_ASAP) $readmemh("vectors/fpga_asap_out_N512.mem", ifft_rom);
                else          $readmemh("vectors/fpga_naive_out_N512.mem", ifft_rom);
            end
        end
        else if (N == 1024) begin : roms_1024
            initial begin
                $readmemh("vectors/fpga_info_N1024.mem", info);
                $readmemh("vectors/fpga_input_N1024.mem", stimulus_rom);
                $readmemh("vectors/fpga_fft_out_N1024.mem", fft_rom);
                if (USE_ASAP) $readmemh("vectors/fpga_asap_out_N1024.mem", ifft_rom);
                else          $readmemh("vectors/fpga_naive_out_N1024.mem", ifft_rom);
            end
        end
        else begin : roms_none
            initial $fatal(1, "zedboard_capture_top: no board ROMs for N=%0d", N);
        end
    endgenerate

    wire [15:0] rows       = info[0];
    wire [15:0] fft_first  = info[1];
    wire [15:0] ifft_first = USE_ASAP ? info[2] : info[3];
    wire [16:0] done_cycle = ifft_first + rows;      // first drain cycle after the last output
    wire info_ok = rows != 0 && rows <= DEPTH && rows[B-1:0] == 0 &&
                   fft_first < ifft_first && done_cycle < (1 << CW);

    // ---------------- run control
    reg running = 0;
    reg [CW-1:0] cycle = 0;
    // The cascade is held in synchronous reset while idle. Cycle 0 is the first
    // input, on the clock right after the start edge releases that reset.
    wire in_valid = running && cycle < rows;

    // ROMs are read one clock ahead (registered read, so they can map to block RAM).
    // While idle the next cycle is 0, so row 0 is waiting when the run starts.
    wire [CW-1:0] next_cycle = running ? cycle + 1'b1 : {CW{1'b0}};
    wire stim_hit = next_cycle < rows;
    wire fft_hit  = next_cycle >= fft_first  && next_cycle - fft_first  < rows;
    wire ifft_hit = next_cycle >= ifft_first && next_cycle - ifft_first < rows;
    wire [AW-1:0] stim_addr = stim_hit ? next_cycle               : {AW{1'b0}};
    wire [AW-1:0] fft_addr  = fft_hit  ? next_cycle - fft_first   : {AW{1'b0}};
    wire [AW-1:0] ifft_addr = ifft_hit ? next_cycle - ifft_first  : {AW{1'b0}};
    reg [63:0] stim_q;
    reg [67:0] fft_expect;
    reg [63:0] ifft_expect;
    always @(posedge clk) begin
        stim_q      <= stimulus_rom[stim_addr];
        fft_expect  <= fft_rom[fft_addr];
        ifft_expect <= ifft_rom[ifft_addr];
    end

    wire [63:0] input_pair = in_valid ? stim_q : 64'd0;
    wire fft_valid, out_valid;
    wire [67:0] fft_pair;
    wire [63:0] ifft_pair;

    generate
        if (INTERLEAVED && USE_ASAP) begin : il_asap
            cascade_il_asap #(.N(N)) dut (
                .clk(clk), .rst(!running), .in_valid(in_valid),
                .in_top_re(input_pair[63:48]), .in_top_im(input_pair[47:32]),
                .in_bot_re(input_pair[31:16]), .in_bot_im(input_pair[15:0]),
                .fft_valid(fft_valid), .fft_pair(fft_pair), .out_valid(out_valid),
                .out_top_re(ifft_pair[63:48]), .out_top_im(ifft_pair[47:32]),
                .out_bot_re(ifft_pair[31:16]), .out_bot_im(ifft_pair[15:0]),
                .ifft_valid(), .ifft_pair());
        end else if (INTERLEAVED) begin : il_naive
            cascade_il_naive #(.N(N)) dut (
                .clk(clk), .rst(!running), .in_valid(in_valid),
                .in_top_re(input_pair[63:48]), .in_top_im(input_pair[47:32]),
                .in_bot_re(input_pair[31:16]), .in_bot_im(input_pair[15:0]),
                .fft_valid(fft_valid), .fft_pair(fft_pair), .out_valid(out_valid),
                .out_top_re(ifft_pair[63:48]), .out_top_im(ifft_pair[47:32]),
                .out_bot_re(ifft_pair[31:16]), .out_bot_im(ifft_pair[15:0]),
                .ifft_valid(), .ifft_pair());
        end else if (USE_ASAP) begin : asap
            cascade_asap #(.N(N), .TW_FILE(""), .H_FILE("")) dut (
                .clk(clk), .rst(!running), .in_valid(in_valid),
                .in_top_re(input_pair[63:48]), .in_top_im(input_pair[47:32]),
                .in_bot_re(input_pair[31:16]), .in_bot_im(input_pair[15:0]),
                .fft_valid(fft_valid), .fft_pair(fft_pair), .out_valid(out_valid),
                .out_top_re(ifft_pair[63:48]), .out_top_im(ifft_pair[47:32]),
                .out_bot_re(ifft_pair[31:16]), .out_bot_im(ifft_pair[15:0]));
        end else begin : naive
            cascade_naive #(.N(N), .TW_FILE(""), .H_FILE("")) dut (
                .clk(clk), .rst(!running), .in_valid(in_valid),
                .in_top_re(input_pair[63:48]), .in_top_im(input_pair[47:32]),
                .in_bot_re(input_pair[31:16]), .in_bot_im(input_pair[15:0]),
                .fft_valid(fft_valid), .fft_pair(fft_pair), .out_valid(out_valid),
                .out_top_re(ifft_pair[63:48]), .out_top_im(ifft_pair[47:32]),
                .out_bot_re(ifft_pair[31:16]), .out_bot_im(ifft_pair[15:0]));
        end
    endgenerate

    // ---------------- checker: every pair of every frame, and valid on every cycle
    wire expect_fft  = running && cycle >= fft_first  && cycle - fft_first  < rows;
    wire expect_ifft = running && cycle >= ifft_first && cycle - ifft_first < rows;
    wire mismatch = (fft_valid != expect_fft) || (out_valid != expect_ifft) ||
                    (expect_fft && fft_pair != fft_expect) ||
                    (expect_ifft && ifft_pair != ifft_expect);

    // ---------------- first frame kept for readout (independent write ports, so the
    // last FFT pair and the first IFFT pair may arrive together)
    reg [67:0] fft_capture  [0:P-1];
    reg [63:0] ifft_capture [0:P-1];
    reg [B:0] fft_count = 0, ifft_count = 0;
    reg ready = 0;
    wire ack = read_control[B+3];
    wire [B-1:0] read_row = read_control[B+1:2];
    wire [1:0] field = 2'd3 - read_control[1:0];    // top real is the MSB field
    wire [67:0] fft_word  = fft_capture[read_row];
    wire [63:0] ifft_word = ifft_capture[read_row];
    wire [16:0] sample = read_control[B+2] ? {1'b0, ifft_word[field*16 +: 16]}
                                           : fft_word[field*17 +: 17];
    wire complete_frame = fft_count == P && ifft_count == P;
    assign read_data = {11'd0, complete_frame, (USE_ASAP != 0), pass_led, ready, sample};

    always @(posedge clk) begin
        if (!running) begin
            if (ack)
                ready <= 0;
            if (start && !ready) begin
                fft_count  <= 0;
                ifft_count <= 0;
                cycle      <= 0;
                pass_led   <= 0;
                fail_led   <= !info_ok;
                running    <= info_ok;       // bad ROM contents: FAIL without running
            end
        end else begin
            if (fft_valid && fft_count < P) begin
                fft_capture[fft_count[B-1:0]] <= fft_pair;
                fft_count <= fft_count + 1'b1;
            end
            if (out_valid && ifft_count < P) begin
                ifft_capture[ifft_count[B-1:0]] <= ifft_pair;
                ifft_count <= ifft_count + 1'b1;
            end
            if (mismatch)
                fail_led <= 1;
            // Include the first drain cycle: both valid signals must be low again.
            if (cycle == done_cycle) begin
                ready    <= 1;
                pass_led <= !fail_led && !mismatch;
                running  <= 0;
            end else
                cycle <= cycle + 1'b1;
        end
    end
endmodule
