@echo off
chcp 65001 >nul
echo ============================================
echo   apcupsd Installer (Open Source UPS Monitor)
echo ============================================
echo.

:: Check for admin rights
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo [!] This script requires administrator rights.
    echo     Right-click and select "Run as administrator"
    echo.
    pause
    exit /b 1
)

echo Checking for APC UPS USB connection...
powershell -Command "Get-PnpDevice -Class 'Battery' -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'OK' } | Format-Table FriendlyName, Status, InstanceId -AutoSize"
echo.
pause

echo.
echo Opening apcupsd download page...
start https://sourceforge.net/projects/apcupsd/files/Win32/
echo.
echo ============================================
echo   INSTALLATION STEPS:
echo ============================================
echo   1. Download latest "winapcupsd-X.XX.X.exe"
echo   2. Run installer, select all components
echo   3. Important: select "USB" as connection type
echo   4. After install, edit config if needed:
echo      C:\apcupsd\etc\apcupsd\apcupsd.conf
echo.
echo   Key config settings (usually auto-detected):
echo      UPSCABLE usb
echo      UPSTYPE usb
echo      DEVICE
echo.
echo   5. Start service:
echo      net start apcupsd
echo.
echo   6. Check status:
echo      C:\apcupsd\bin\apcaccess.exe status
echo ============================================
echo.
echo After installation, apcupsd will:
echo  - Monitor UPS status continuously
echo  - Log events to: C:\apcupsd\etc\apcupsd\apcupsd.events
echo  - Auto-shutdown PC on low battery
echo  - Show detailed info: charge, voltage, load, temperature, runtime
echo  - Web interface at http://localhost:3551 (if enabled)
echo.
echo Our diagnostic script will automatically read apcupsd data!
echo.
pause
