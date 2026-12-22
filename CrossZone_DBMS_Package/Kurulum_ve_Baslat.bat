@echo off
chcp 65001 >nul
cd /d "%~dp0"

echo ================================================================
echo   CrossZone DBMS - Kurulum ve Web Arayuzu Baslatici
echo ================================================================
echo.

where python >nul 2>&1
if %errorlevel% neq 0 (
    echo [HATA] Python bulunamadi! Lutfen python.org adresinden Python 3 kurun
    echo        ve kurulum sirasinda "Add Python to PATH" secenegini isaretleyin.
    pause
    exit /b 1
)

echo [1/3] Python veritabani surucusu (pyodbc) kontrol ediliyor...
python -c "import pyodbc" >nul 2>&1
if %errorlevel% neq 0 (
    echo pyodbc kuruluyor...
    python -m pip install pyodbc
    if %errorlevel% neq 0 (
        echo [HATA] pyodbc kurulumu basarisiz oldu. Internet baglantinizi kontrol edin.
        pause
        exit /b 1
    )
) else (
    echo [OK] pyodbc zaten kurulu.
)

echo.
echo [2/3] CrossZoneDB veritabani SQL Server'a kuruluyor (280 uye)...
python setup_db.py
if %errorlevel% neq 0 (
    echo.
    echo [HATA] Veritabani kurulumu tamamlanamadi.
    echo SQL Server Express / Developer servisinin calistigindan emin olun.
    pause
    exit /b 1
)

echo.
echo [3/3] CrossZone Web Arayuzu baslatiliyor (http://127.0.0.1:5050)...
echo Kapatmak icin bu pencerede Ctrl+C tuslarina basabilirsiniz.
echo.
python crosszone_ui.py
pause
