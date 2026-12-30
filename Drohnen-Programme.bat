@echo off
rem Startet das Installationsprogramm mit Administratorrechten. Drohnen-Programme.ps1 muss im selben Ordner liegen.
setlocal
if not exist "%~dp0Drohnen-Programme.ps1" (
    echo Bitte zuerst die ZIP-Datei ganz entpacken und dann den entpackten Ordner oeffnen.
    pause
    exit /b 1
)
"%SystemRoot%\System32\fltmc.exe" >nul 2>&1
if not errorlevel 1 goto start
if "%~1"=="erhoeht" (
    echo Ohne Administratorrechte geht es nicht.
    pause
    exit /b 1
)
set "DP_BAT=%~f0"
set "DP_WORTE=erhoeht %*"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -Command "try { Start-Process -Verb RunAs -FilePath $env:ComSpec -ArgumentList ('/d /s /c \"\"' + $env:DP_BAT + '\" ' + $env:DP_WORTE + '\"') } catch { exit 1 }"
if errorlevel 1 (
    echo Ohne Administratorrechte geht es nicht. Es ist nichts geaendert.
    pause
)
exit /b

:start
set "WORTE="
:wort
if "%~1"=="" goto los
if not "%~1"=="erhoeht" set "WORTE=%WORTE% %~1"
shift /1
goto wort
:los
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0Drohnen-Programme.ps1"%WORTE%
set "ERGEBNIS=%ERRORLEVEL%"
if not defined DP_OHNE_PAUSE pause
exit /b %ERGEBNIS%
