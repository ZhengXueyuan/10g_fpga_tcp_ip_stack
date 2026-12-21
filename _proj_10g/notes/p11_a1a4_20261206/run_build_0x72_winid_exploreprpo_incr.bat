@echo off
REM run_build_0x72_winid_exploreprpo.bat -- A13-FIX-WINID + Performance_ExplorePostRoutePhysOpt strategy arm (BID 0x72)
REM   (tcp_tx_frame OVL branch: win_id_d == s_axis_tid; start_data/tready/stat_winstall), product 0x5C base
REM   (product WIN_CAP_5 = 0x8000), BID 0x72.
REM   Single variable vs 0x5C: A13-FIX-WINID. Gate: same as 0x5C (P11_STA_MIN_NS=0.049 family).
REM   Build gate (pre-registered, A3_FIX_F7_V2_DESIGN section 5): WNS>0,
REM   setup/hold/PW endpoints 0/0/0, P11_STA_MIN_NS=0.049 (TCB family MIN).
REM   THIS SCRIPT DOES NOT PROGRAM THE BOARD (no program_hw_devices, no QSPI).
set P11_CFG=c4
set P11_APP8=1
set P11_APP8_OCC=1
set P11_APP8_CDC=1
set P11_HLS_VARIANT=p11fix_fin_r1_r3b2
set P11_IMPL_STRATEGY=Performance_ExplorePostRoutePhysOpt
set P11_INIT_LIVE=1
set P11_DIAG_TX=1
set P11_SYNTH_STRATEGY=Flow_PerfOptimized_high
set P11_STA_MIN_NS=0.049
set P11_INCR_DCP=D:\p11_isolated\ref_0x63_routed.dcp
call "%~dp0..\..\..\board\run_build_p7b_ku5p.bat"
exit /b %ERRORLEVEL%
