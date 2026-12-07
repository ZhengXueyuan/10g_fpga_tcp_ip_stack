@echo off
rem run_tb_a3_epoch_app.bat -- A3-F7-v2 directed app-level gate (epoch-vs-reseed skew).
rem   kimi review 2026-12-08 high-1 residual venue: an old-session payload word pending at
rem   the app presentation port while ep_gi has already flipped must NOT reach the framer
rem   carrying the new epoch. Requires 'A3_EPOCH_APP PASS' in the xsim log.
setlocal
set "REPO_ROOT=%~dp0..\.."
for %%I in ("%REPO_ROOT%") do set "REPO_ROOT=%%~fI"
if not exist "%REPO_ROOT%\CLAUDE.md" (echo [PATHGUARD FAIL] & exit /b 1)
set VIV_BIN=C:\AMDDesignTools\2025.2\Vivado\bin
set RTL=%REPO_ROOT%\rtl
set T5=%REPO_ROOT%\sim\a3epoch
cd /d %T5%
rmdir /s /q xsim.dir 2>nul
del /q tb_a3_epoch_app.wdb 2>nul
call "%VIV_BIN%\xvlog.bat" -work xil_defaultlib %RTL%\app_pattern.v %RTL%\axis_frame_mux8.v %RTL%\axis_tid_demux8.v %RTL%\app_close_arb8.v %RTL%\app_multi8.v %REPO_ROOT%\tb\tb_a3_epoch_app.v > xvlog_a3epapp.log 2>&1
if errorlevel 1 (type xvlog_a3epapp.log & exit /b 2)
call "%VIV_BIN%\xelab.bat" -debug typical -timescale 1ns/1ps -L xil_defaultlib xil_defaultlib.tb_a3_epoch_app -s tb_a3_epoch_app -log xelab_a3epapp.log
if errorlevel 1 (type xelab_a3epapp.log & exit /b 2)
call "%VIV_BIN%\xsim.bat" tb_a3_epoch_app -runall -log xsim_a3epapp.log
if errorlevel 1 (type xsim_a3epapp.log & exit /b 2)
findstr /c:"A3_EPOCH_APP PASS" xsim_a3epapp.log >nul
if not errorlevel 1 (echo A3-EPOCH-APP PASS & exit /b 0)
echo A3-EPOCH-APP FAIL
findstr /c:"A3_EPOCH_APP" xsim_a3epapp.log
exit /b 1
