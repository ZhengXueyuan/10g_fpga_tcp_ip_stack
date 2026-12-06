@echo off
REM run_build_0x5D_explore.bat -- A2 family arm (2026-12-07): 0x5C RTL + Performance_Explore
REM   Single variable = implementation strategy (Auto_1 -> Explore); BID 0x5D.
REM   Pre-registered gate (A2_0x5D_EXPLORE_DESIGN_20261207.md): WNS>0,
REM   setup/hold/PW endpoints 0/0/0, P11_STA_TCB_MIN >= 0.049, no family drop >0.10.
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
set P11_STA_MIN_NS=0.049
call "%~dp0..\..\..\board\run_build_p7b_ku5p.bat"
exit /b %ERRORLEVEL%
