@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\auto-repair.ps1" -Only Spotify
pause
