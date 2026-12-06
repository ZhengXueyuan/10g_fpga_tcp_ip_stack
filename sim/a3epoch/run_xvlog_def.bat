@echo off
cd /d %~dp0
call C:\AMDDesignTools\2025.2\Vivado\bin\xvlog.bat -d APP_MODE -d DP_156MHZ -d P7B_10G ..\..\rtl\app_multi8.v ..\..\rtl\app_multi8_cdc.v ..\..\rtl\tcp_tx_frame.v
exit /b %ERRORLEVEL%
