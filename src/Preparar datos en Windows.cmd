@echo off
setlocal
chcp 65001 >nul
set "port=%~dp0awakening"
set "python=%port%\tools\windows\python\python.exe"
if not exist "%python%" (
    echo Extrae el ZIP completo y abre de nuevo este archivo.
    pause
    exit /b 2
)
"%python%" -B -u "%port%\prepare_rgss_windows.py" %*
set "result=%errorlevel%"
if /i "%~1"=="--check" exit /b %result%
if /i "%~1"=="--no-pause" exit /b %result%
echo.
pause
exit /b %result%
