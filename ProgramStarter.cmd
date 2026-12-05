@echo off
setlocal
powershell.exe -NoLogo -NoProfile -STA -ExecutionPolicy RemoteSigned -File "%~dp0ProgramStarter.ps1"
if errorlevel 1 pause
