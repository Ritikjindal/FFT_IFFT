// Simulation top for FFT -> hmul -> ASAP A/B/C. Uses the shared testbench
// in tb_ifft_asap_ab.v and the fixed-point model's stage C output file.
`timescale 1ns/1ps
module tb_ifft_asap_abc #(parameter N = 16);
    tb_ifft_asap_path #(.N(N), .CHECK_C(1)) test();
endmodule
