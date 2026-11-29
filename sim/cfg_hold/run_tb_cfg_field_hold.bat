@echo off
REM run_tb_cfg_field_hold.bat -- slow_cfg_adp field-presentation hold gate (2026-11-28).
REM Discipline: every Vivado .bat MUST be invoked via CALL (a bare invocation transfers
REM control away and the script silently dies with RC=0 -- observed 2026-11-28).
setlocal
set ROOT=%~dp0..\..
set XV=C:\AMDDesignTools\2025.2\Vivado\bin
cd /d "%~dp0"
if exist xsim.dir rmdir /s /q xsim.dir
call "%XV%\xvlog.bat" -work xil_defaultlib "%ROOT%\rtl\slow_cfg_adp.v" "%ROOT%\rtl\fifo_sync.v" "%ROOT%\tb\tb_cfg_field_hold.v" > xvlog_out.log 2>&1
if errorlevel 1 goto fail_log
call "%XV%\xelab.bat" -debug typical xil_defaultlib.tb_cfg_field_hold -s tb_cfg_hold > xelab_out.log 2>&1
if errorlevel 1 goto fail_log
call "%XV%\xsim.bat" tb_cfg_hold -runall > xsim_out.log 2>&1
findstr /C:"TB_RESULT PASS" xsim_out.log >NUL || goto fail_sim
echo CFG_HOLD_PASS
exit /b 0
:fail_sim
echo CFG_HOLD_FAIL
findstr /C:"CHECK FAIL" /C:"TB_RESULT" /C:"wr_cnt" xsim_out.log
exit /b 1
:fail_log
echo CFG_HOLD_TOOL_FAIL
type xvlog_out.log
type xelab_out.log
exit /b 1
