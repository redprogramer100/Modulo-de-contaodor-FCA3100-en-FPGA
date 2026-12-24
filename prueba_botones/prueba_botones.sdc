create_clock -name clk50 -period 20.000 [get_ports clk50_i]
set_false_path -from [get_ports {btn_* sw_selector_i}]
set_false_path -to [get_ports {led_*}]
