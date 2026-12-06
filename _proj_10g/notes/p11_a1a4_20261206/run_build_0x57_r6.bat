@echo off
REM run_build_0x57_r6.bat -- A1/R6 (2026-12-06): retx ring 64 -> 128 KiB for the
REM   C4 shared pool (retx_pool_shared passes RING_X2=1), WIN_CAP_5 back to 0xF000,
REM   BUILD_ID_V 0x57.  Single variable vs 0x4C: the R6 RTL change + cap restore.
REM   Pre-registered: (a) xsim unit gate (alias negative control = RING_X2=0);
REM   (b) build gate WNS>0, setup/hold/PW endpoints 0/0/0, TCB 12-family MIN not
REM   degraded vs 0x4C (+0.049); (c) board: soak mism=0 (neg ctrl 0x4D-M=1961),
REM   bad_dump >=12 hits=0, 300-round uplink bad=0, agg >= 8.5 Gbps.
REM   Strategy: Performance_Auto_1 first (pre-registered); if the failure is
REM   purely placement-driven, ONE pre-registered re-roll with Performance_Explore.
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
