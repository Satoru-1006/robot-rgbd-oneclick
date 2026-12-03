@echo off
setlocal
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0Robot_RGBD_Capture.ps1"
set "RC=%ERRORLEVEL%"
echo.
if not "%RC%"=="0" echo Capture incomplete. Check the messages above.
pause
exit /b %RC%
