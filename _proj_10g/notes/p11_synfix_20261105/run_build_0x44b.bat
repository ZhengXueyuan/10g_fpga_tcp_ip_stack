@echo off
REM run_build_0x44b.bat -- SAME RTL as 0x44 (BID 0x44), retry with Performance_Explore.
REM   auto1 (Performance_Auto_1) = TIMING_FAIL: DP g_hw.clk_out0 WNS -0.478 / 6444 endpoints,
REM   worst family u_tcp_tx2/u_fifo_b/rptr -> u_tcb2/wscale CE (0x31 fixed the same family
REM   with Performance_Explore: -0.418 -> +0.031).
REM   0x43 inputs + DIAG_PORT mapping (u_tcb2 all-slot state, both cfg adp add/del counts,
REM   demux oor/mismatch) + the rtl/slow_cfg_adp.v field-presentation hold fix
REM   (unit gate tb_cfg_field_hold: pre-fix FAIL / post-fix PASS).
set P11_CFG=c4
set P11_APP8=1
set P11_APP8_OCC=0
set P11_APP8_CDC=1
set P11_HLS_VARIANT=p11fix_fin_r1
set P11_IMPL_STRATEGY=Performance_Explore
set P11_INIT_LIVE=1
set P11_DIAG_TX=1
set P11_DIAG_SLOT=1
call "%~dp0..\..\..\board\run_build_p7b_ku5p.bat"
exit /b %ERRORLEVEL%
