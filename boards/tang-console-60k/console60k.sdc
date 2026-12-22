// console60k.sdc : Timing constraints for Tang Console 60K (50 MHz crystal -> 48 MHz USB/SERV)
create_clock -name sys_clk -period 20.0 [get_ports {sys_clk}]
create_generated_clock -name clk_48m -source [get_ports {sys_clk}] -master_clock sys_clk -multiply_by 24 -divide_by 25 [get_nets {clk_48m}]
set_clock_groups -asynchronous -group [get_clocks {sys_clk}] -group [get_clocks {clk_48m}]
