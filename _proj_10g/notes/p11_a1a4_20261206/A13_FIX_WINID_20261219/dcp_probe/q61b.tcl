set dcp "D:/repo/XCKU5PMini/udp_hls_10g/_proj_10g/notes/p7b_build_archive/20261219_162102/wrapper_p4_routed.dcp"
open_checkpoint $dcp
puts "TCLVER [info patchlevel] fopc=[info commands foreach_in_coll*]"
set ps [get_timing_paths -group g_hw.clk_out0 -delay_type max -max_paths 12 -sort_by slack]
puts "SLACKS=[get_property SLACK $ps]"
puts "SRCS=[get_property STARTPOINT_PIN $ps]"
puts "DSTS=[get_property ENDPOINT_PIN $ps]"
puts "LVLS=[get_property LOGIC_LEVELS $ps]"
set cs [get_cells -hier -quiet -filter {NAME =~ *win_id_d*}]
set names [get_property NAME $cs]
puts "WIN_ID_D_CELLS=[llength $names]"
foreach nm $names { puts "  WID $nm" }
set nets [get_nets -hier -quiet *wnd_own*]
puts "WND_OWN_NETS=[llength $nets] [get_property NAME $nets]"
set nets2 [get_nets -hier -quiet *wnd_open_ok*]
puts "WND_OPEN_OK_NETS=[llength $nets2]"
close_design
