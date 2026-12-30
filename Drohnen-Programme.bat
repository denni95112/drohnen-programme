@echo off
rem Startet das Installationsprogramm mit Administratorrechten. Drohnen-Programme.ps1 muss im selben Ordner liegen.
net session >nul 2>&1
if errorlevel 1 (
    powershell -NoProfile -Command "Start-Process -Verb RunAs -FilePath '%~f0'"
    exit /b
)
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Drohnen-Programme.ps1" %*
pause
