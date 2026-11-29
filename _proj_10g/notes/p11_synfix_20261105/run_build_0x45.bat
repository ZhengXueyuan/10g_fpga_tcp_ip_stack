@echo off
REM run_build_0x45.bat -- P11 LEAN DIAG + slow_cfg_adp FIELD-HOLD fix (BID 0x45, 2026-11-29).
REM   0x43 mapping + W56 := cfg adp0 {add[15:0],del[15:0]} (replaces add_run; ADD-record
REM   landing evidence) + the rtl/slow_cfg_adp.v field-presentation hold fix.
REM   0x44 full DIAG_PORT (u_tcb2 state + adp1 + demux) = TIMING_FAIL twice
REM   (Auto_1 -0.478 / Explore -1.031, DP u_tcp_tx2->u_tcb2 family) => dropped.
REM   Strategy = Performance_Auto_1 (the 0x43-passing strategy).
set P11_CFG=c4
set P11_APP8=1
set P11_APP8_OCC=0
set P11_APP8_CDC=1
set P11_HLS_VARIANT=p11fix_fin_r1
set P11_IMPL_STRATEGY=Performance_Auto_1
set P11_INIT_LIVE=1
set P11_DIAG_TX=1
set P11_DIAG_SLOT=1
call "%~dp0..\..\..\board\run_build_p7b_ku5p.bat"
exit /b %ERRORLEVEL%
