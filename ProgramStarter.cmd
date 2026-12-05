@echo off
setlocal
set "restartArg="
if "%~1"=="" set "restartArg=-RestartIfRunning"
powershell.exe -NoLogo -NoProfile -STA -ExecutionPolicy RemoteSigned -File "%~dp0ProgramStarter.ps1" %restartArg% %*
set "rc=%errorlevel%"
if "%~1"=="" if not "%rc%"=="0" pause
exit /b %rc%
