// Standalone LED build. Use zedboard_capture_top with AXI GPIO for UART readout.
module zedboard_selftest_top #(parameter USE_ASAP = 1) (
    input clk, start_btn,
    output pass_led, fail_led
);
    zedboard_capture_top #(.USE_ASAP(USE_ASAP)) selftest (
        .clk(clk), .start_btn(start_btn), .pass_led(pass_led), .fail_led(fail_led),
        .read_control(7'b1000000), .read_data());
endmodule
