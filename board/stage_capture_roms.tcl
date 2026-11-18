# Global synthesis runs from its own directory. Preserve the RTL's vectors/ paths.
# All of these files are written by model/fft_fixed.py (run it for N = 16 first).
set vector_src [file normalize [file join [file dirname [info script]] .. vectors]]
file mkdir vectors
foreach name {fpga_info_N16.mem fpga_input_N16.mem fpga_fft_out_N16.mem fpga_asap_out_N16.mem
              fpga_naive_out_N16.mem twiddle_A_N16.mem h_rom_N16.hex} {
    file copy -force [file join $vector_src $name] [file join vectors $name]
}
