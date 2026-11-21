// FFT -> hmul -> ASAP stages A to C (testbench in tb_ifft_asap_ab.v).
`timescale 1ns/1ps
module tb_ifft_asap_abc #(parameter N = 16);
    tb_ifft_asap_path #(.N(N), .CHECK_C(1)) test();
endmodule
