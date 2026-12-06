@echo off
REM l1_0_util.bat -- A2/L1-0 read-only hierarchical utilization query (0x4C routed DCP).
call C:\AMDDesignTools\2025.2\Vivado\bin\vivado.bat -mode batch -source "%~dp0l1_0_util.tcl" -nojournal -nolog > "%~dp0l1_0_util.log" 2>&1
echo L10_EXIT=%ERRORLEVEL%
