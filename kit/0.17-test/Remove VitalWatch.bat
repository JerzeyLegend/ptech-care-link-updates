@echo off
if not exist "%~dp0setup.ps1" (
  echo Unzip the whole download first, then start this from the unzipped folder.
  pause
  exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup.ps1" -Remove
pause
