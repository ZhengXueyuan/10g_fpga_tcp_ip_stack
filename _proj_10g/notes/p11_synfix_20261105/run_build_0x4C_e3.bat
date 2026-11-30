@echo off
REM run_build_0x4C_e3.bat -- P11 TX-ring-alias fix, ladder rung 3 (last): WIN_CAP_5 = 0x8000.
REM   Rung 1 (C000) = -0.958 / 10,226 endpoints; rung 2 (A000) = -0.469 (family fails).
REM   Ladder (pre-registered): C000 -> A000 -> 8000; take the first WNS>0 with 0/0/0.
REM   If this rung also fails, STOP the ladder and move to the root fix (user ruling).
REM   Ring budget: 8000 => 32,767 + 2x4,095 = 40,957 < 65,536 (margin 24,579 B).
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
