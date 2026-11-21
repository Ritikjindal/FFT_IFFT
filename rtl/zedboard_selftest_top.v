// LED-only build of zedboard_capture_top (no AXI GPIO readout).
module zedboard_selftest_top #(parameter N = 16, parameter USE_ASAP = 1) (
    input clk, start_btn,
    output pass_led, fail_led
);
    localparam CTRL = $clog2(N/2) + 4;
    zedboard_capture_top #(.N(N), .USE_ASAP(USE_ASAP)) selftest (
        .clk(clk), .start_btn(start_btn), .pass_led(pass_led), .fail_led(fail_led),
        .read_control({1'b1, {(CTRL-1){1'b0}}}), .read_data());
endmodule
