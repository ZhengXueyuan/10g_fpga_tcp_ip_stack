@echo off
setlocal
REM run_a13_crawl.bat -- A13 crawl quantitative repro (tb_a13_crawl, -d TCP_TX_OVL)
set "HERE=%~dp0"
if "%HERE:~-1%"=="\" set "HERE=%HERE:~0,-1%"
set "ROOT=%HERE%\..\.."
for %%I in ("%ROOT%") do set "ROOT=%%~fI"
set "XV=C:\AMDDesignTools\2025.2\Vivado\bin"
cd /d "%HERE%"
if exist xsim.dir rmdir /s /q xsim.dir
if exist xs.log del /q xs.log
call "%XV%\xvlog.bat" -work xil_defaultlib -d TCP_TX_OVL "..\..\tb\tb_a13_crawl.v" "..\..\rtl\tcp_tx_frame.v" "..\..\rtl\tcb.v" "..\..\rtl\fifo_sync.v" "..\..\rtl\checksum16.v" "..\..\rtl\retx_ram.v" > xv_out.log 2>&1 || (type xv_out.log & exit /b 1)
findstr /I /C:"ERROR" xv_out.log > NUL
if not errorlevel 1 (type xv_out.log & exit /b 1)
call "%XV%\xelab.bat" -debug typical xil_defaultlib.tb_a13_crawl -s crawl -log xe.log > xe_out.log 2>&1 || (type xe_out.log & exit /b 1)
call "%XV%\xsim.bat" crawl -runall -log xs.log > xs_out.log 2>&1
findstr /C:"A13_CRAWL" xs.log
exit /b 0
