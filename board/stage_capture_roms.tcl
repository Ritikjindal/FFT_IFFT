# Global synthesis runs from its own directory. Preserve the RTL's vectors/ paths.
# Copy the common coefficient ROMs and stage the selected board test vectors.
if {![info exists capture_n]} {set capture_n 16}
if {![info exists capture_mode]} {set capture_mode asap}
if {![info exists vector_src]} {
    set vector_src [file normalize [file join [file dirname [info script]] .. vectors]]
}
file mkdir vectors
set patterns {twiddle_A_N%d.mem h_rom_N%d.hex}
if {$capture_mode ni {il_asap il_naive}} {
    lappend patterns fpga_info_N%d.mem fpga_input_N%d.mem fpga_fft_out_N%d.mem \
        fpga_asap_out_N%d.mem fpga_naive_out_N%d.mem
}
foreach pattern $patterns {
    set name [format $pattern $capture_n]
    file copy -force [file join $vector_src $name] [file join vectors $name]
}

if {$capture_mode in {il_asap il_naive}} {
    # Interleaved reference rows have four fields. The board ROM needs one word.
    proc pack_interleaved_rom {source destination bits} {
        set input [open $source r]
        set data [read $input]
        close $input
        set words {}
        set limit [expr {1 << $bits}]
        foreach line [split [string trim $data] "\n"] {
            set fields [regexp -all -inline {\S+} $line]
            if {[llength $fields] != 4} {error "$source has an invalid vector row"}
            set packed 0
            foreach field $fields {
                if {![string is xdigit -strict $field] || [scan $field %llx value] != 1 || $value >= $limit} {
                    error "$source has an invalid $bits-bit field: $field"
                }
                set packed [expr {($packed << $bits) | $value}]
            }
            # Four fields of $bits bits need $bits hex digits in total.
            lappend words [format "%0*llx" $bits $packed]
        }
        set output [open $destination w]
        puts $output [join $words "\n"]
        close $output
        return [llength $words]
    }

    set rows [pack_interleaved_rom [file join $vector_src il_in_N${capture_n}.hex] vectors/fpga_il_input.mem 16]
    set fft_rows [pack_interleaved_rom [file join $vector_src il_fft_out_N${capture_n}.hex] vectors/fpga_il_fft_out.mem 17]
    set out_rows [pack_interleaved_rom [file join $vector_src ${capture_mode}_out_N${capture_n}.hex] vectors/fpga_il_out.mem 16]
    if {$rows == 0 || $rows % $capture_n != 0 || $rows != $fft_rows || $rows != $out_rows} {
        error "Interleaved stimulus, FFT and final output must contain the same full frames"
    }
    set timing [open [file join $vector_src il_timing_N${capture_n}.hex] r]
    set cycles [regexp -all -inline -line {^[[:xdigit:]]+} [read $timing]]
    close $timing
    if {[llength $cycles] != 5} {error "Expected five cycles in the interleaved timing reference"}
    set info [open vectors/fpga_il_info.mem w]
    puts $info [format %04x $rows]
    foreach index {0 4 3} {puts $info [lindex $cycles $index]}
    close $info
}
