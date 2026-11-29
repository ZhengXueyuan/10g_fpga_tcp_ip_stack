@echo off
REM run_build_0x4B.bat -- P11 OCC A/B upper arm (BID 0x4B): 0x4A product RTL + P11_APP8_OCC=1.
REM   New input vs 0x37 (TIMING_FAIL -0.629 / congestion 5): 0x37 used impl
REM   Performance_ExtraTimingOpt with the default synth strategy; this arm uses the
REM   two levers proven on this tree (synth Flow_PerfOptimized_high + impl
REM   Performance_Auto_1). If it still fails, the ONLY allowed retry is
REM   P11_IMPL_STRATEGY=Congestion_SpreadLogic_high (single-variable, L-5 rule).
REM   THIS SCRIPT DOES NOT PROGRAM THE BOARD (no program_hw_devices, no QSPI).
set P11_CFG=c4
set P11_APP8=1
set P11_APP8_OCC=1
set P11_APP8_CDC=1
set P11_HLS_VARIANT=p11fix_fin_r1_r3b2
set P11_IMPL_STRATEGY=Performance_Auto_1
set P11_INIT_LIVE=1
set P11_DIAG_TX=1
set P11_SYNTH_STRATEGY=Flow_PerfOptimized_high
call "%~dp0..\..\..\board\run_build_p7b_ku5p.bat"
exit /b %ERRORLEVEL%
