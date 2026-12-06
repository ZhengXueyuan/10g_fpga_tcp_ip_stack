@echo off
rem run_tb_a3_epoch.bat -- A3-F7-v2 unit gate (tcp_tx_frame EPOCH_EN)
rem Usage: cmd //c '...\run_tb_a3_epoch.bat' [pos|neg]   (default pos)
rem   pos = EPOCH_EN=1 arm  -> requires 'A3_EPOCH PASS'
rem   neg = EPOCH_EN=0 negctl arm -> requires 'A3_EPOCH_NEGCTL PASS'
setlocal
set "REPO_ROOT=%~dp0..\.."
for %%I in ("%REPO_ROOT%") do set "REPO_ROOT=%%~fI"
if not exist "%REPO_ROOT%\CLAUDE.md" (echo [PATHGUARD FAIL] & exit /b 1)
set VIV_BIN=C:\AMDDesignTools\2025.2\Vivado\bin
set RTL=%REPO_ROOT%\rtl
set T5=%REPO_ROOT%\sim\a3epoch
set ARM=%~1
if "%ARM%"=="" set ARM=pos
cd /d %T5%
rmdir /s /q xsim.dir 2>nul
del /q tb_a3_epoch.wdb 2>nul
set "DEFS=-d TCP_TX_OVL -d APP_MODE -d DP_156MHZ"
if /I "%ARM%"=="neg" set "DEFS=%DEFS% -d A3_NEGCTL"
call "%VIV_BIN%\xvlog.bat" -work xil_defaultlib %DEFS% %RTL%\fifo_sync.v %RTL%\checksum16.v %RTL%\tcp_tx_frame.v %REPO_ROOT%\tb\tb_a3_epoch.v > xvlog_a3ep.log 2>&1
if errorlevel 1 (type xvlog_a3ep.log & exit /b 2)
call "%VIV_BIN%\xelab.bat" -debug typical -timescale 1ns/1ps -L xil_defaultlib xil_defaultlib.tb_a3_epoch -s tb_a3_epoch -log xelab_a3ep.log
if errorlevel 1 (type xelab_a3ep.log & exit /b 2)
call "%VIV_BIN%\xsim.bat" tb_a3_epoch -runall -log xsim_a3ep.log
if errorlevel 1 (type xsim_a3ep.log & exit /b 2)
if /I "%ARM%"=="neg" goto :neg
findstr /c:"A3_EPOCH PASS" xsim_a3ep.log >nul
if not errorlevel 1 (echo A3-EPOCH POS PASS & exit /b 0)
findstr /c:"A3_EPOCH FAIL" xsim_a3ep.log >nul
if not errorlevel 1 (echo A3-EPOCH POS FAIL & findstr /c:"A3_EPOCH" xsim_a3ep.log & exit /b 1)
echo no verdict line & type xsim_a3ep.log & exit /b 2
:neg
findstr /c:"A3_EPOCH_NEGCTL PASS" xsim_a3ep.log >nul
if not errorlevel 1 (echo A3-EPOCH NEGCTL PASS & exit /b 0)
findstr /c:"A3_EPOCH_NEGCTL FAIL" xsim_a3ep.log >nul
if not errorlevel 1 (echo A3-EPOCH NEGCTL FAIL & findstr /c:"A3_EPOCH" xsim_a3ep.log & exit /b 1)
echo no verdict line & type xsim_a3ep.log & exit /b 2
