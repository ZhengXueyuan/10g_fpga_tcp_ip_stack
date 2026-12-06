@echo off
REM run_build_0x5C_a3ep.bat -- A3-F7-v2 (2026-12-06): per-slot session epoch
REM   (app_multi8 epoch -> CDC 78b -> tcp_tx_frame EPOCH_EN=1), product 0x4C base
REM   (product WIN_CAP_5 = 0x8000), BID 0x5C.
REM   Single variable vs 0x4C: A3-F7-v2 (epoch carry + per-word drop + cfg_up flush).
REM   Build gate (pre-registered, A3_FIX_F7_V2_DESIGN section 5): WNS>0,
REM   setup/hold/PW endpoints 0/0/0, P11_STA_MIN_NS=0.049 (TCB family MIN).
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
