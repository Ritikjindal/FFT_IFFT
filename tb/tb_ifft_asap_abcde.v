// Simulation top for the 64-point FFT -> hmul -> ASAP A through E path.
`timescale 1ns/1ps
module tb_ifft_asap_abcde;
    tb_ifft_asap_path #(.N(64), .STAGE_NAME("E")) test();
endmodule
