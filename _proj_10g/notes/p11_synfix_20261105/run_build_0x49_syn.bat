@echo off
REM run_build_0x49_syn.bat -- SAME RTL as 0x49, synth strategy Flow_PerfOptimized_high.
REM   default-strategy arm failed: WNS -0.527 (build_fail_0x49_def/). 0x48 proved this lever.
REM   R3 batch (BID 0x49, 2026-11-29): 0x46 product RTL +
REM   HLS variant p11fix_fin_r1_r3b (2-deep TCP pending queue R3-1a + pending
REM   serve-ahead/mutex R3-1b). csim gate = Arm B2 1/2 -> 2/2.
REM   Production mapping (NO P11_DIAG_SLOT); strategy = Performance_Auto_1.
set P11_CFG=c4
set P11_APP8=1
set P11_APP8_OCC=0
set P11_APP8_CDC=1
set P11_HLS_VARIANT=p11fix_fin_r1_r3b
set P11_IMPL_STRATEGY=Performance_Auto_1
set P11_INIT_LIVE=1
set P11_DIAG_TX=1
set P11_SYNTH_STRATEGY=Flow_PerfOptimized_high
call "%~dp0..\..\..\board\run_build_p7b_ku5p.bat"
exit /b %ERRORLEVEL%
