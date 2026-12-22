@echo off
chcp 65001 >nul
cd /d "%~dp0"

echo ================================================================
echo   CrossZone DBMS - Web Arayuzu Baslatiliyor...
echo ================================================================
echo.

python crosszone_ui.py
pause
