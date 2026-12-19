proc dump_eps {dcp tag eps} {
  open_checkpoint $dcp
  puts "== $tag GLOBAL=[get_property SLACK [get_timing_paths -delay_type max]]"
  foreach ep $eps {
    set pp [get_pins -quiet $ep]
    if {[llength $pp] == 0} { puts "EP $tag $ep MISSING"; continue }
    set tp [get_timing_paths -to $pp -delay_type max -max_paths 1]
    puts "EP $tag $ep slack=[get_property SLACK $tp] src=[get_property STARTPOINT_PIN $tp] lvl=[get_property LOGIC_LEVELS $tp]"
  }
  close_design
}
set eps61 {
  u_app_ctrl2/orph_cnt_reg[2][1]/CE
  u_tcb/rcv_nxt_r_reg[6][26]/CE
  u_tcb/rcv_nxt_r_reg[2][12]/CE
  u_tcb/rcv_nxt_r_reg[2][23]/CE
  u_tcb/snd_nxt_r_reg[3][1]/CE
  u_tcb/snd_nxt_r_reg[3][29]/CE
  u_tcb/rcv_wnd_r_reg[10][5]/CE
  u_tcb2/snd_una_r_reg[3][19]/CE
  u_tcb2/snd_una_r_reg[3][28]/CE
  u_tcb2/snd_wnd_r_reg[3][15]/CE
  u_tcb2/snd_wnd_r_reg[3][2]/CE
  u_tcb2/snd_wnd_r_reg[3][4]/CE
}
dump_eps "D:/repo/XCKU5PMini/udp_hls_10g/_proj_10g/notes/p7b_build_archive/20261207_033029/wrapper_p4_routed.dcp" 0x5C $eps61
set eps5c {
  u_tcb2/snd_nxt_r_reg[2][24]/D
  u_tcb2/rcv_wnd_r_reg[14][14]/D
  u_tcb2/rcv_nxt_r_reg[15][18]/CE
  u_tcb/snd_nxt_r_reg[3][10]/CE
  u_win_pool/evq_reg[9][5]/CE
}
dump_eps "D:/repo/XCKU5PMini/udp_hls_10g/_proj_10g/notes/p7b_build_archive/20261219_162102/wrapper_p4_routed.dcp" 0x61 $eps5c
