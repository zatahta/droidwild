@echo off
rem droidwild launcher shim: lets you type "dw" from cmd or PowerShell.
setlocal
set "DROIDWILD_SCRIPT=%~dp0droidwild.ps1"
if not exist "%DROIDWILD_SCRIPT%" (
  echo [ERROR] droidwild.ps1 not found next to dw.cmd
  exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%DROIDWILD_SCRIPT%" %*
exit /b %errorlevel%
