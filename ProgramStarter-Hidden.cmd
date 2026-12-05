@echo off
setlocal
set "restartArg="
if "%~1"=="" set "restartArg=-RestartIfRunning"
start "" powershell.exe -NoLogo -NoProfile -STA -ExecutionPolicy RemoteSigned -WindowStyle Hidden -File "%~dp0ProgramStarter.ps1" %restartArg% %*
exit /b
