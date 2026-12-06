# sta_l2_probe_0x5C.tcl -- 0x5C routed dcp: family-C detail + high-fanout nets (zero build)
if {![info exists ::env(P11_STA_DCP)]} { puts P11_STA_DCP_MISSING; exit 2 }
open_checkpoint $::env(P11_STA_DCP)
report_timing -from [get_pins -hier -quiet -regexp {u_tcp_tx/u_fifo_b/rptr_reg\[.*\]/C}] -to [get_pins -hier -quiet -regexp {u_tcb/snd_una_r_reg\[.*\]\[.*\]/CE}] -max_paths 1 -delay_type max -file _proj_10g/notes/p11_a1a4_20261206/sta0x5C_path_C.rpt
report_timing -from [get_pins -hier -quiet -regexp {u_tcp_tx/u_fifo_b/wptr_reg\[.*\]/C}] -to [get_pins -hier -quiet -regexp {u_tcb/snd_wnd_r_reg\[.*\]\[.*\]/CE}] -max_paths 1 -delay_type max -file _proj_10g/notes/p11_a1a4_20261206/sta0x5C_path_E.rpt
report_high_fanout_nets -max_nets 60 -fanout_greater_than 40 -file _proj_10g/notes/p11_a1a4_20261206/sta0x5C_hifanout.rpt
puts P11_STA_L2_DONE
