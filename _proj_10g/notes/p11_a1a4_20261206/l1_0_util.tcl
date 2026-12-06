# l1_0_util.tcl -- A2/L1-0 (2026-12-06): hierarchical utilization of the 0x4C
# product routed DCP for the proposed pblock cell set. READ-ONLY query.
open_checkpoint {D:/repo/XCKU5PMini/udp_hls_10g/_proj_10g/notes/p7b_build_archive/20261201_041917/wrapper_p4_routed.dcp}
report_utilization -hierarchical -hierarchical_depth 1 \
  -file {D:/repo/XCKU5PMini/udp_hls_10g/_proj_10g/notes/p11_a1a4_20261206/L1_0_util_hier_0x4C.rpt}
puts "L10_HIER_DONE"
foreach c {u_tcb u_tcb2 u_tcp_tx u_tcp_tx2 u_app_ctrl u_app_ctrl2 u_slow_cfg u_slow_cfg2 u_win_pool u_retx_pool u_app u_app2} {
    set cc [get_cells -quiet $c]
    if {[llength $cc] == 0} { puts "L10_MISSING $c" ; continue }
    set n [llength [get_cells -quiet -hier -filter "NAME =~ \"$c/*\""]]
    puts "L10_CELL $c descendants=$n"
}
puts "L10_DONE"
