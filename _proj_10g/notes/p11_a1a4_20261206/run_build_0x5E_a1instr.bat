@echo off
REM run_build_0x5E_a1instr.bat -- A1 TXRING-ALIAS **measurement-only** build (2026-12-08).
REM   Tree = 0x5C product + tcp_tx_frame o_meas_* instruments wired to W57..W60;
REM   WIN_CAP_5 stays product 0x8000 (the A13 trigger regime); BID 0x5E.
REM   Gate: global timing only (P11_STA_MIN_NS=0.0) -- the 0x5C family-C 0.032<0.049
REM   registered deviation is unchanged and the family table is still printed.
REM   MEASUREMENT BUILD: never product, never ship; revert the tree after use.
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
set P11_STA_MIN_NS=0.0
call "%~dp0..\..\..\board\run_build_p7b_ku5p.bat"
exit /b %ERRORLEVEL%
