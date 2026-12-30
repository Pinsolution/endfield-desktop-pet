@echo off
chcp 65001 >nul
start "" /b powershell.exe -STA -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0EndfieldPet.ps1"
