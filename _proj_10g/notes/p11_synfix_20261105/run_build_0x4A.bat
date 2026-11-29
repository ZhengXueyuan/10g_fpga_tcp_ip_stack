@echo off
REM run_build_0x4A.bat -- R3-2b batch (BID 0x4A): 0x49 + HLS p11fix_fin_r1_r3b2
REM   (FIN exact seq check; mixed-data FIN false-reject has RST fallback per review M-2).
REM   R3 batch (BID 0x49, 2026-11-29): 0x46 product RTL +
REM   HLS variant p11fix_fin_r1_r3b (2-deep TCP pending queue R3-1a + pending
REM   serve-ahead/mutex R3-1b). csim gate = Arm B2 1/2 -> 2/2.
REM   Production mapping (NO P11_DIAG_SLOT); strategy = Performance_Auto_1.
set P11_CFG=c4
set P11_APP8=1
set P11_APP8_OCC=0
set P11_APP8_CDC=1
set P11_HLS_VARIANT=p11fix_fin_r1_r3b2
set P11_IMPL_STRATEGY=Performance_Auto_1
set P11_INIT_LIVE=1
set P11_DIAG_TX=1
set P11_SYNTH_STRATEGY=Flow_PerfOptimized_high
call "%~dp0..\..\..\board\run_build_p7b_ku5p.bat"
exit /b %ERRORLEVEL%
