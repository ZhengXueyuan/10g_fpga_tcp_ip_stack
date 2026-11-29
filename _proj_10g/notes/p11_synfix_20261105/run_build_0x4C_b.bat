@echo off
REM run_build_0x4C_b.bat -- P11 data-integrity fix (BID 0x4C), retry arm B.
REM   Arm A (run_build_0x4C.bat): impl Performance_Auto_1 + synth Flow_PerfOptimized_high
REM     => TIMING_FAIL at the zero boundary (WNS = 0.000, 0 failing endpoints,
REM        "All user specified timing constraints are met"; gate requires WNS > 0).
REM   Arm B (this file): ONE variable changed = impl strategy ->
REM     Performance_Explore (a different build INPUT, not a re-run; proven on this
REM     tree at 0x31 = WNS +0.031).  Synth strategy unchanged.
REM   THIS SCRIPT DOES NOT PROGRAM THE BOARD (no program_hw_devices, no QSPI).
set P11_CFG=c4
set P11_APP8=1
set P11_APP8_OCC=1
set P11_APP8_CDC=1
set P11_HLS_VARIANT=p11fix_fin_r1_r3b2
set P11_IMPL_STRATEGY=Performance_Explore
set P11_INIT_LIVE=1
set P11_DIAG_TX=1
set P11_SYNTH_STRATEGY=Flow_PerfOptimized_high
call "%~dp0..\..\..\board\run_build_p7b_ku5p.bat"
exit /b %ERRORLEVEL%
