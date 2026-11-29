@echo off
REM run_build_0x43.bat -- P11 DIAG_INST (BID 0x43, 2026-11-28).
REM   0x42 inputs + per-instance app status (active/fw/closing/act_id) + per-slot add_run.
REM   W56/W60/W73/W74/W75 repurposed; NW 98 / UNIMPL 0x1B8 unchanged.
set P11_CFG=c4
set P11_APP8=1
set P11_APP8_OCC=0
set P11_APP8_CDC=1
set P11_HLS_VARIANT=p11fix_fin_r1
set P11_IMPL_STRATEGY=Performance_Auto_1
set P11_INIT_LIVE=1
set P11_DIAG_TX=1
set P11_DIAG_SLOT=1
call "%~dp0..\..\..\board\run_build_p7b_ku5p.bat"
exit /b %ERRORLEVEL%
