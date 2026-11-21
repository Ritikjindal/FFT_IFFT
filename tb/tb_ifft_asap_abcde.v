// N = 64: FFT -> hmul -> ASAP stages A to E (testbench in tb_ifft_asap_ab.v).
`timescale 1ns/1ps
module tb_ifft_asap_abcde;
    tb_ifft_asap_path #(.N(64), .STAGE_NAME("E")) test();
endmodule
