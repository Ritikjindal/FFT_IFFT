// FFT -> hmul -> ASAP stages A to D, before saturation (testbench in tb_ifft_asap_ab.v).
`timescale 1ns/1ps
module tb_ifft_asap_abcd #(parameter N = 64);
    tb_ifft_asap_path #(.N(N), .STAGE_NAME("D")) test();
endmodule
