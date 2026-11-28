@echo off
REM run_build_0x41.bat -- P11 INIT-LIVE (BID 0x41).
REM   0x40 inputs + P11_INIT_LIVE=1 (app_ctrl scan/init decoupling + init wait timeout).
REM   Strategy = the 0x40 passing one (Performance_Auto_1). HLS variant unchanged.
set P11_CFG=c4
set P11_APP8=1
set P11_APP8_OCC=0
set P11_APP8_CDC=1
set P11_HLS_VARIANT=p11fix_fin_r1
set P11_IMPL_STRATEGY=Performance_Auto_1
set P11_INIT_LIVE=1
call "%~dp0..\..\..\board\run_build_p7b_ku5p.bat"
exit /b %ERRORLEVEL%
