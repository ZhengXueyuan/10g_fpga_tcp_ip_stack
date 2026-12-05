@echo off
REM run_build_0x55_explore.bat -- P11 TX-ring alias SENDER-SIDE span gate (2026-12-05).
REM   = 0x4C product RTL + tcb.span_ok_r (per-connection, updated on sel1/sel2 writes)
REM     + tcp_tx_frame.SPAN_GUARD_EN (wnd_open = win_open && span_ok)
REM     + W57..W60 measurement instruments + WIN_CAP_5 0xF000 (defect-reproducing cap).
REM   Invariant: ring write pointer H <= snd_nxt + PLEN_MAX <= snd_una + 61440
REM     < snd_una + 65536  => unacked bytes can never be overwritten by ring writes.
REM   Pre-registered: (a) soak mism=0 (neg ctrl 0x4D-M = 1961); (b) bad_dump 12 hits=0;
REM     (c) agg >= 8.5 Gbps, 8/8 conns; (d) W57 span_max <= 61440 (neg ctrl = 65700).
REM   P11_DIAG_SLOT must stay OFF (W57..W60 = the instruments).
REM   THIS SCRIPT DOES NOT PROGRAM THE BOARD (no program_hw_devices, no QSPI).
set P11_CFG=c4
set P11_APP8=1
set P11_APP8_OCC=1
set P11_APP8_CDC=1
set P11_HLS_VARIANT=p11fix_fin_r1_r3b2
set P11_IMPL_STRATEGY=Performance_ExtraTimingOpt
set P11_INIT_LIVE=1
set P11_DIAG_TX=1
set P11_SYNTH_STRATEGY=Flow_PerfOptimized_high
call "%~dp0..\..\..\board\run_build_p7b_ku5p.bat"
exit /b %ERRORLEVEL%
