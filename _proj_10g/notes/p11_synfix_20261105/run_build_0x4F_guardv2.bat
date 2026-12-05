@echo off
REM run_build_0x4F_guardv2.bat -- P11 TX-ring alias ROOT-FIX v2 (2026-12-05).
REM   = 0x4C product RTL + guard v2 (pipelined ring_hi span clamp, RING_SAFE=61440)
REM     + W57..W60 measurement instruments + WIN_CAP_5 0xF000 (defect-reproducing cap).
REM   Semantics: (1) span safe -> use whi_r as-is; (2) whi<=snd_nxt but span>RING_SAFE
REM     -> ring_hi := snd_una + RING_SAFE (replay safe prefix only); (3) whi>snd_nxt
REM     -> ring_hi := snd_nxt (no replay). Check is reg-to-reg on the cycle after svc;
REM     ring actions yield during the 1-cycle pending check (span_pend).
REM   Pre-registered criteria: W57 (span_max) <= 61440; soak mism=0 (0x4D-M = 1961);
REM     12 bad_dump runs hits=0; agg >= 8.5 Gbps. P11_DIAG_SLOT must stay OFF.
REM   P11_STA_ONLY=1 (from caller env) -> synth checkpoint STA only, no impl.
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
