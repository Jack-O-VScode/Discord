@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\install-auto-repair.ps1" -Remove
pause
