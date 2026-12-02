@echo off
setlocal
rem Prefer the windowless launcher (no console window). Fall back to PowerShell
rem with a visible console when the launcher has not been built yet.
if exist "%~dp0PC Control Center.exe" (
    start "" "%~dp0PC Control Center.exe"
    exit /b 0
)
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0Dashboard.ps1"
if errorlevel 1 pause
