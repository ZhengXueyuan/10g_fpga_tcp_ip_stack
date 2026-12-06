@echo off
REM run_tb_a3_noswitch.bat -- A3 zero-build discriminant gate (2026-12-06).
REM   compiles rtl/app_pattern.v + tb_a3_noswitch.v with -d P7B_10G (product path).
setlocal
set XV=C:\AMDDesignTools\2025.2\Vivado\bin
set RTL=D:\repo\XCKU5PMini\udp_hls_10g\rtl\app_pattern.v
set TB=%~dp0tb_a3_noswitch.v
cd /d "%~dp0"
if exist xsim.dir rmdir /s /q xsim.dir
call "%XV%\xvlog.bat" -work xil_defaultlib -d P7B_10G "%RTL%" "%TB%" > xv.log 2>&1 || (type xv.log & exit /b 1)
call "%XV%\xelab.bat" -debug typical xil_defaultlib.tb_a3_noswitch -s a3 -log xe.log > NUL 2>&1 || (type xe.log & exit /b 1)
call "%XV%\xsim.bat" a3 -runall -log xs.log > NUL 2>&1
type xs.log
exit /b 0
