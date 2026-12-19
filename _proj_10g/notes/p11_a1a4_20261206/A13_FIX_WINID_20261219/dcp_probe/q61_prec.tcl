set dcp "D:/repo/XCKU5PMini/udp_hls_10g/_proj_10g/notes/p7b_build_archive/20261219_162102/wrapper_p4_routed.dcp"
open_checkpoint $dcp
set p [get_timing_paths -group g_hw.clk_out0 -delay_type max -max_paths 1]
puts "RAW_SLACK=[get_property SLACK $p]"
report_timing -group g_hw.clk_out0 -delay_type max -max_paths 3 -significant_digits 6 -path_type summary
close_design
