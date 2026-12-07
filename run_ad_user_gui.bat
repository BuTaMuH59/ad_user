@echo off
rem ============================================================
rem  Запуск графической утилиты AD User Manager
rem  (Windows 11, RSAT: Active Directory module обязателен)
rem ============================================================
setlocal
chcp 65001 >nul
set "PS1=C:\Script\ad_user\ad_user_gui.ps1"

where powershell >nul 2>&1
if errorlevel 1 (
    echo PowerShell not found in PATH.
    pause
    exit /b 1
)

rem Запускаем в отдельном процессе: если скрипт упадёт — окно не закроется мгновенно.
powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%"
if errorlevel 1 (
    echo.
    echo Script exited with an error. Check the log window for details.
    pause
)
endlocal