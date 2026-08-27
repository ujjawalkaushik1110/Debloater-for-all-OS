@echo off
title Windows 11 App and System Manager
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0WinAppManager.ps1"
if errorlevel 1 (
  echo.
  echo The tool exited with an error. Press any key to close.
  pause >nul
)
