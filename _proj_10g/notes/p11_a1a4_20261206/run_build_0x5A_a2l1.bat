@echo off
REM run_build_0x5A_a2l1.bat -- A2 L1-1 (2026-12-06): DP-cluster pblock on the 0x59 tree
REM   (product WIN_CAP_5 = 0x8000), BID 0x5A.
REM   Single variable vs 0x59: A2-L1-1 DP pblock (same tree/RTL, only the pblock XDC).
REM   Expect URAM 17 / BRAM 109 (product resources). DP group WNS gate >= +0.150.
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
set P11_A2_PBLOCK=1
call "%~dp0..\..\..\board\run_build_p7b_ku5p.bat"
exit /b %ERRORLEVEL%
