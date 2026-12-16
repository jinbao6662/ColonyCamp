@echo off
setlocal
cd /d "%~dp0"
title ColonyCamp Launcher

rem ---------------------------------------------------------------------------
rem This file must stay PURE ASCII.
rem
rem cmd.exe parses .bat bytes using the system ANSI codepage (936/GBK on this
rem machine). A UTF-8 encoded .bat containing Chinese text gets split at the
rem wrong byte boundaries, and every line after it is parsed as a garbage
rem command -- the window flashes and closes before python ever runs.
rem
rem All Chinese user-facing text belongs in launcher.py, not here.
rem ---------------------------------------------------------------------------

set "PY="
where py >nul 2>nul
if not errorlevel 1 set "PY=py -3"

if not defined PY (
    where python >nul 2>nul
    if not errorlevel 1 set "PY=python"
)

if not defined PY goto :no_python

%PY% launcher.py
set "RC=%errorlevel%"
if not "%RC%"=="0" goto :failed
exit /b 0

:no_python
echo.
echo   Python not found.
echo.
echo   Install Python 3.10 or newer and tick
echo   "Add python.exe to PATH" in the installer.
echo.
pause
exit /b 1

:failed
echo.
echo   Launcher exited with code %RC%. Details are above.
echo.
echo   To see the full traceback, open a terminal and run:
echo       cd /d "%~dp0"
echo       python launcher.py
echo.
pause
exit /b 1
