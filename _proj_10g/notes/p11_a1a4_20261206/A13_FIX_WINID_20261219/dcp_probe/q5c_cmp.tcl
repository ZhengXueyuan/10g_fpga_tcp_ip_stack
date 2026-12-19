set dcp "D:/repo/XCKU5PMini/udp_hls_10g/_proj_10g/notes/p7b_build_archive/20261207_033029/wrapper_p4_routed.dcp"
open_checkpoint $dcp
puts "GLOBAL_WNS=[get_property SLACK [get_timing_paths -delay_type max]]"
set ps [get_timing_paths -group g_hw.clk_out0 -delay_type max -max_paths 10 -sort_by slack]
puts "SLACKS=[get_property SLACK $ps]"
puts "SRCS=[get_property STARTPOINT_PIN $ps]"
puts "DSTS=[get_property ENDPOINT_PIN $ps]"
set p1 [get_timing_paths -from [get_pins u_tcp_tx2/FSM_onehot_rx_state_reg[3]/C] -to [get_pins u_app_ctrl2/orph_cnt_reg[2][1]/CE] -delay_type max -max_paths 1]
puts "PATH_ORPH=[get_property SLACK $p1]"
set p2 [get_timing_paths -from [get_pins u_tcp_tx/FSM_onehot_rx_state_reg[0]/C] -to [get_pins u_tcb/rcv_nxt_r_reg[6][26]/CE] -delay_type max -max_paths 1]
puts "PATH_RCVNXT=[get_property SLACK $p2]"
close_design
