@echo off
REM run_build_0x4E_rootfix.bat -- P11 TX-ring alias ROOT-FIX experiment (2026-12-01).
REM   = 0x4D-M measurement build + ring_hi span clamp RING_SAFE=61440 (both branches).
REM   WIN_CAP_5 stays 0xF000 (aggressive cap) so the clamp's direct witness is visible:
REM   W57 (span_max) must stay <= 61440, and bad_dump/soak must show 0 mismatches
REM   (0x4D-M negative control = soak mism=1961, span_max=65700).
REM   P11_DIAG_SLOT must stay OFF (W57..W60 = the instruments).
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
