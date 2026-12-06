# ooc_synth.tcl -- R6' 4-bank retx_ram OOC synthesis (URAM inference probe).
# Criteria: 4 x URAM288 (one per 4096x64 bank), 0 RAMB36, no Synth 8-6793/8-6841
# for retx_ram. Any other outcome = 4-bank option falsified.
read_verilog {D:/repo/XCKU5PMini/udp_hls_10g/rtl/retx_ram.v}
read_verilog {D:/repo/XCKU5PMini/udp_hls_10g/_proj_10g/notes/p11_a1a4_20261206/ooc_retx/ooc_top.v}
synth_design -top retx_ram_ooc_top -part xcku5p-ffvb676-1-e -mode out_of_context
report_utilization -file {D:/repo/XCKU5PMini/udp_hls_10g/_proj_10g/notes/p11_a1a4_20261206/ooc_retx/ooc_util.rpt}
puts "OOC_SYNTH_DONE"
