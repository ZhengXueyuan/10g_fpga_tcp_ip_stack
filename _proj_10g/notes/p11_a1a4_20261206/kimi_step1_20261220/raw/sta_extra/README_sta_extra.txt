STA EXTRA EVIDENCE (persisted from TEMP kimi_0x63_margin, read-only DCP analysis of 0x63)
Source DCP: _proj_10g/notes/p7b_build_archive/20261219_205000_0x63/wrapper_p4_routed.dcp
All queries were read-only open_checkpoint in TEMP work dirs; repository DCP and build dirs were not modified.

File map:
- setup_hist.txt / hold_hist.txt : global setup/hold slack histograms and <0.5 ns endpoint breakdown (setup_paths / hold_paths derived).
- tcb_all_reg.txt               : exhaustive TCB /CE and /D setup & hold pin queries (u_tcb* CE n=4384, D n=4384).
- meta.txt                      : run metadata from first read-only pass.
- unsafe_pairs.txt              : Timed (unsafe) / no-common-node clock-pair summary.
- clock_networks.rpt            : clock network summary.
- check_timing_verbose.rpt      : Vivado check_timing -verbose; exact port lists for no_input_delay (3) and no_output_delay (7).
- recovery_removal_exact.txt    : exact get_timing_paths -to ALL /CLR|/PRE pins (CLR_PRE_PINS=64305):
    rec_max min slack = +0.177 ns (user_reset_reg -> u_snap_fe/dout_a_reg CLR, pcie_axi_aclk, async_default group)
    rem_min min slack = +0.103 ns (reg_cold_reset_reg -> reg_state_reg CLR, pcie_axi_aclk)
    rn_max/rn_min/rn_ign_max = -from reset_n paths (all returned slack fields empty -> unclocked input source).
- recovery_worst10_full.rpt     : full_clock_expanded top-10 recovery paths (clock uncertainty 0.046/0.062 etc. visible).
- clocks.rpt                    : report_clocks output.
- lut_trace.txt / lut_summary_9.txt : methodology LUTAR-1 9 self-designed LUT cells: REF, exact INIT, input pins, input net names, and direct segment driver where on same segment. lut_summary_9.txt strips verbose L2 lines for readability.
- reset_n_and_rec_domains.txt   : from out4.
    * rn_max/rn_min summary at top IS authoritative for -from reset_n: total=1743 paths, ALL 1743 have empty_slack (unclocked input source reset_n), 0 numeric slack; per-endpoint-clock counts listed (g_hw.clk_out0 1560, rxoutclk_out[0]_1 112, pcie_axi_aclk 41, g_real.clk_out0 12, txoutclk 5/6, rxoutclk_out[0] 5, pcie_ref_clk 2).
    * CAVEAT on lines starting with "DOM <clk> rec/rem": the Tcl used get_timing_paths -to [get_clocks <clk>] without intersecting CLR/PRE pins, so those DOM lines are the domain's overall max-delay (setup) and min-delay (hold) top-3 paths, NOT recovery/removal! Use them ONLY as independent domain setup/hold cross-check (they match: g_hw 0.046/0.010, g_real 0.588/0.019, pcie_axi 0.158/0.010, rxoutclk0 0.079/0.011, txoutclk0_1 0.122/0.011).
- lut_fanin_clean.txt           : intermediate script output (REF/INIT agrees with lut_summary_9.txt; its FANIN/PATH_IN lines were inconclusive due to all_fanin/-to pin query semantics; superseded by lut_summary_9.txt and net names).
