@echo off
setlocal
powershell.exe -NoLogo -NoProfile -STA -ExecutionPolicy RemoteSigned -File "%~dp0ProgramStarter.ps1" %*
set "rc=%errorlevel%"
if "%~1"=="" if not "%rc%"=="0" pause
exit /b %rc%
