# ZedBoard board definition, pushbutton bit 0 and user LEDs 0 and 1.
set_property -dict {PACKAGE_PIN P16 IOSTANDARD LVCMOS25} [get_ports start_btn]
set_property -dict {PACKAGE_PIN T22 IOSTANDARD LVCMOS33} [get_ports pass_led]
set_property -dict {PACKAGE_PIN T21 IOSTANDARD LVCMOS33} [get_ports fail_led]
