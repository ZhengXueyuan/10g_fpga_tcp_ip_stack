set dcp "D:/repo/XCKU5PMini/udp_hls_10g/_proj_10g/notes/p7b_build_archive/20261207_033029/wrapper_p4_routed.dcp"
open_checkpoint $dcp
report_timing -from [get_pins u_tcp_tx2/FSM_onehot_rx_state_reg[3]/C] -to [get_pins u_app_ctrl2/orph_cnt_reg[2][1]/CE] -delay_type max -max_paths 1 -significant_digits 3 -input_pins -nets
set p [get_timing_paths -from [get_pins u_tcp_tx2/FSM_onehot_rx_state_reg[3]/C] -to [get_pins u_app_ctrl2/orph_cnt_reg[2][1]/CE] -delay_type max -max_paths 1]
puts "0x5C SLACK=[get_property SLACK $p] LVL=[get_property LOGIC_LEVELS $p]"
close_design
