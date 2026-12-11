@echo off
REM KeepAlive launcher: no arguments opens the GUI; any argument is passed to
REM the command-line version (e.g. KeepAlive.bat -ActiveMinutes 30 -RestMinutes 5).
REM The GUI goes through the .vbs so no console window hangs around.
if "%~1"=="" (
    wscript.exe "%~dp0KeepAlive.vbs"
) else (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0KeepAlive.ps1" %*
)
