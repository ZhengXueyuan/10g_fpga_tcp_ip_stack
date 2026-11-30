@echo off
REM run_build_0x4C_e1.bat -- P11 TX-ring-alias fix, ladder rung 1: WIN_CAP_5 = 0xC000.
REM   Pre-registered ladder: C000 -> A000 -> 8000 (each a DIFFERENT timing input;
REM   take the first that passes WNS>0 with 0/0/0 endpoints).  Ring budget for all
REM   rungs: cap-1 + 2x4,095 < 65,536 (margins 8,195 / 16,387 / 24,579 B).
REM   Yesterday's arm A (0xD000) = WNS 0.000 / 0 endpoints; B/C/D were family fails.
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
