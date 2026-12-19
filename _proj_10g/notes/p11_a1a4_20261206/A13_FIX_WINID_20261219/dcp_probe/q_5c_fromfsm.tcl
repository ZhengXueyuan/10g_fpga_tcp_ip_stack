open_checkpoint "D:/repo/XCKU5PMini/udp_hls_10g/_proj_10g/notes/p7b_build_archive/20261207_033029/wrapper_p4_routed.dcp"
set ps [get_timing_paths -from [get_pins u_tcp_tx2/FSM_onehot_rx_state_reg[3]/C] -delay_type max -max_paths 5 -sort_by slack]
puts "FROMFSM_SLACKS=[get_property SLACK $ps]"
puts "FROMFSM_DSTS=[get_property ENDPOINT_PIN $ps]"
puts "FROMFSM_LVLS=[get_property LOGIC_LEVELS $ps]"
close_design
