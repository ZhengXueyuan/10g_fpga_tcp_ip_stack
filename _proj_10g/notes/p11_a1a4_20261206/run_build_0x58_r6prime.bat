@echo off
REM run_build_0x58_r6prime.bat -- A1/R6' (2026-12-06): 4-bank x 4096 retx_ram
REM   (128 KiB ring restored to URAM inference), WIN_CAP_5 = 0xF000, BID 0x58.
REM   Single variable vs 0x4C: R6' (retx ring 128 KiB in the 4x4096 URAM geometry).
REM   OOC probe already green: 4 x URAM288, 0 RAMB36, no Synth 8-6793/8-6841.
REM   Build gate (pre-registered): WNS>0, setup/hold/PW endpoints 0/0/0,
REM   P11_STA_MIN_NS=0.049 (TCB 13-family MIN not below the 0x4C baseline).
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
set P11_STA_MIN_NS=0.049
call "%~dp0..\..\..\board\run_build_p7b_ku5p.bat"
exit /b %ERRORLEVEL%
