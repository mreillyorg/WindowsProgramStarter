@echo off
setlocal
start "" powershell.exe -NoLogo -NoProfile -STA -ExecutionPolicy RemoteSigned -WindowStyle Hidden -File "%~dp0ProgramStarter.ps1" %*
exit /b
