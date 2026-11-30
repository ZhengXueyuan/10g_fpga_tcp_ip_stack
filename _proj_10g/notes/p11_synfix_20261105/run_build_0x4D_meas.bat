@echo off
REM run_build_0x4D_meas.bat -- P11 TX-ring alias MEASUREMENT build (2026-12-01).
REM   NOT a product build. WIN_CAP_5 = 0xF000 (old cap) to reproduce the alias;
REM   W57..W60 repurposed as: span_max / whi_skip / ringovf_count / inflight_max.
REM   P11_DIAG_SLOT must stay OFF (otherwise W57..W60 are the TCB-state bundle).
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
