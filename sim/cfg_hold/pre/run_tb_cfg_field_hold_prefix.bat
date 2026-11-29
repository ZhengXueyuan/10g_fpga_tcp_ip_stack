@echo off
REM Negative control for the cfg field-hold gate (2026-11-28):
REM compiles the PRE-FIX slow_cfg_adp.v (git HEAD) with the same TB.
REM Expected: CFG_HOLD_FAIL  (state field skipped, wscale written twice).
setlocal
set ROOT=%~dp0..\..\..
set XV=C:\AMDDesignTools\2025.2\Vivado\bin
cd /d "%~dp0"
if exist xsim.dir rmdir /s /q xsim.dir
call "%XV%\xvlog.bat" -work xil_defaultlib slow_cfg_adp_prefix.v "%ROOT%\rtl\fifo_sync.v" "%ROOT%\tb\tb_cfg_field_hold.v" > xvlog_out.log 2>&1
if errorlevel 1 goto fail_log
call "%XV%\xelab.bat" -debug typical xil_defaultlib.tb_cfg_field_hold -s tb_cfg_hold_pre > xelab_out.log 2>&1
if errorlevel 1 goto fail_log
call "%XV%\xsim.bat" tb_cfg_hold_pre -runall > xsim_out.log 2>&1
findstr /C:"TB_RESULT FAIL" xsim_out.log >NUL || goto unexpected_pass
echo CFG_HOLD_PREFIX_FAIL_AS_EXPECTED
findstr /C:"CHECK FAIL" /C:"B:" xsim_out.log
exit /b 0
:unexpected_pass
echo CFG_HOLD_PREFIX_UNEXPECTED_PASS
findstr /C:"TB_RESULT" /C:"B:" xsim_out.log
exit /b 1
:fail_log
echo CFG_HOLD_PREFIX_TOOL_FAIL
type xvlog_out.log
type xelab_out.log
exit /b 1
