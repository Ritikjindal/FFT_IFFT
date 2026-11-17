// 17-bit output of FFT -> hmul -> ASAP A/B/C/D, before E or the output port.
// The shared testbench is in tb_ifft_asap_ab.v. Supported vectors: N=16,64.
`timescale 1ns/1ps
module tb_ifft_asap_abcd #(parameter N = 64);
    tb_ifft_asap_path #(.N(N), .STAGE_NAME("D")) test();
endmodule
