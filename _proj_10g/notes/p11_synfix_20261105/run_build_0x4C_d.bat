@echo off
REM run_build_0x4C_d.bat -- P11 data-integrity fix (BID 0x4C), retry arm D.
REM   Arm A (0xD000, Auto_1) = WNS 0.000 (0 failing endpoints, gate wants >0);
REM   B (Explore) = -0.239; C (ExtraTimingOpt) = -0.175.  Arm D = constant 0xE000
REM   with the proven Auto_1 + Flow_PerfOptimized_high combo (different INPUT).
REM   Evidence = p11_synfix_20261105/occ_ab_20261130/TX_RING_ALIAS_20261130.md
REM   (retx ring 65,536 B aliasing: old cap + one 4,096 B frame == ring size).
REM   Same build inputs as 0x4B otherwise (OCC=1, CDC=1, HLS r3b2, proven strategies).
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
