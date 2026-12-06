@echo off
REM ooc_synth.bat -- run the OOC synthesis probe and capture the full log.
call C:\AMDDesignTools\2025.2\Vivado\bin\vivado.bat -mode batch -source "%~dp0ooc_synth.tcl" -nojournal -nolog > "%~dp0ooc_synth.log" 2>&1
echo OOC_EXIT=%ERRORLEVEL%
