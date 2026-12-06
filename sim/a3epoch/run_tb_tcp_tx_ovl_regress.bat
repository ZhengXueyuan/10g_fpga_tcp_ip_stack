@echo off
rem run_tb_tcp_tx_ovl_regress.bat -- EPOCH_EN=0 zero-regression arm:
rem   existing tb_tcp_tx_ovl (J1..J10) must stay GREEN with the new port present.
setlocal
set "REPO_ROOT=%~dp0..\.."
for %%I in ("%REPO_ROOT%") do set "REPO_ROOT=%%~fI"
if not exist "%REPO_ROOT%\CLAUDE.md" (echo [PATHGUARD FAIL] & exit /b 1)
set VIV_BIN=C:\AMDDesignTools\2025.2\Vivado\bin
set RTL=%REPO_ROOT%\rtl
set T5=%REPO_ROOT%\sim\a3epoch
cd /d %T5%
rmdir /s /q xsim.dir_ovl 2>nul
del /q tb_tcp_tx_ovl.wdb 2>nul
set "DEFS=-d TCP_TX_OVL -d APP_MODE -d DP_156MHZ"
call "%VIV_BIN%\xvlog.bat" -work xil_defaultlib %DEFS% %RTL%\fifo_sync.v %RTL%\checksum16.v %RTL%\retx_ram.v %RTL%\tcb.v %RTL%\tcp_tx_frame.v %REPO_ROOT%\tb\tb_tcp_tx_ovl.v > xvlog_ovl.log 2>&1
if errorlevel 1 (type xvlog_ovl.log & exit /b 2)
call "%VIV_BIN%\xelab.bat" -debug typical -timescale 1ns/1ps -L xil_defaultlib xil_defaultlib.tb_tcp_tx_ovl -s tb_tcp_tx_ovl -log xelab_ovl.log
if errorlevel 1 (type xelab_ovl.log & exit /b 2)
call "%VIV_BIN%\xsim.bat" tb_tcp_tx_ovl -runall -log xsim_ovl.log
if errorlevel 1 (type xsim_ovl.log & exit /b 2)
findstr /c:"TB_TCP_TX_OVL: OK" xsim_ovl.log >nul
if not errorlevel 1 (echo OVL-REGRESS EPOCH-EN-0 OK & exit /b 0)
findstr /c:"TB_TCP_TX_OVL: FAIL" xsim_ovl.log >nul
if not errorlevel 1 (echo OVL-REGRESS FAIL & findstr /c:"REDS" xsim_ovl.log & exit /b 1)
echo no verdict line & type xsim_ovl.log & exit /b 2
