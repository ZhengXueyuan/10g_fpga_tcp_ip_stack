@echo off
REM run_build_0x4C_c.bat -- P11 data-integrity fix (BID 0x4C), retry arm C.
REM   Arm A (Auto_1 + Flow_PerfOptimized_high) = TIMING_FAIL at the zero boundary
REM     (WNS 0.000, 0 failing endpoints).  Arm B (Performance_Explore) = WNS -0.239 /
REM     3365 failing endpoints (much worse; archived build_fail_0x4C_b_explore/).
REM   Arm C (this file): ONE variable changed vs arm A = impl strategy ->
REM     Performance_ExtraTimingOpt (0x36 passed with it; a different build INPUT,
REM     not a re-run).  Synth strategy and the 0xD000 cap are unchanged.
REM   THIS SCRIPT DOES NOT PROGRAM THE BOARD (no program_hw_devices, no QSPI).
set P11_CFG=c4
set P11_APP8=1
set P11_APP8_OCC=1
set P11_APP8_CDC=1
set P11_HLS_VARIANT=p11fix_fin_r1_r3b2
set P11_IMPL_STRATEGY=Performance_ExtraTimingOpt
set P11_INIT_LIVE=1
set P11_DIAG_TX=1
set P11_SYNTH_STRATEGY=Flow_PerfOptimized_high
call "%~dp0..\..\..\board\run_build_p7b_ku5p.bat"
exit /b %ERRORLEVEL%
