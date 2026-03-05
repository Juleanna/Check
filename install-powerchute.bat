@echo off
chcp 65001 >nul
echo ============================================================
echo   APC PowerChute Personal Edition - Installer
echo   For: APC Smart-UPS SmartConnect 1000VA (SMC1000IC)
echo ============================================================
echo.

:: Check for admin rights
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo [!] Needs admin rights. Right-click ^> Run as administrator
    pause
    exit /b 1
)

echo [Step 1] Checking UPS USB connection...
echo.
powershell -Command ^
    "$bat = Get-CimInstance Win32_Battery -EA SilentlyContinue; " ^
    "if ($bat) { foreach ($b in $bat) { Write-Host ('  Found: ' + $b.Name + ' | Charge: ' + $b.EstimatedChargeRemaining + '%%' + ' | Status: ' + $b.Status) -ForegroundColor Green } } " ^
    "else { Write-Host '  [!] No UPS battery detected via USB!' -ForegroundColor Red; Write-Host '  Connect UPS to PC with USB cable (Type-B port on UPS back panel)' -ForegroundColor Yellow }"
echo.
powershell -Command ^
    "Get-PnpDevice -Class 'Battery' -EA SilentlyContinue | Where-Object { $_.Status -eq 'OK' } | ForEach-Object { Write-Host ('  Device: ' + $_.FriendlyName) -ForegroundColor Cyan }"
echo.
pause

echo.
echo [Step 2] Downloading PowerChute Personal Edition 3.1.0...
echo.

set "DOWNLOAD_URL=https://download.schneider-electric.com/files?p_Doc_Ref=APC_PCPE_310&p_enDocType=Software+-+Release"
set "INSTALLER=%TEMP%\PCPE_3.1.0.exe"

powershell -Command ^
    "try { " ^
    "  $ProgressPreference = 'SilentlyContinue'; " ^
    "  Write-Host '  Downloading from Schneider Electric...' -ForegroundColor Yellow; " ^
    "  Invoke-WebRequest -Uri '%DOWNLOAD_URL%' -OutFile '%INSTALLER%' -UseBasicParsing; " ^
    "  $size = [math]::Round((Get-Item '%INSTALLER%').Length / 1MB, 1); " ^
    "  Write-Host ('  Downloaded: ' + $size + ' MB') -ForegroundColor Green " ^
    "} catch { " ^
    "  Write-Host ('  Download failed: ' + $_) -ForegroundColor Red; " ^
    "  Write-Host '  Opening browser download page instead...' -ForegroundColor Yellow; " ^
    "  Start-Process 'https://www.se.com/us/en/download/document/APC_PCPE_310/' " ^
    "}"

echo.
if exist "%INSTALLER%" (
    echo [Step 3] Starting installer...
    echo.
    echo ============================================================
    echo   INSTALLATION TIPS for SMC1000IC:
    echo ============================================================
    echo   - Select "Typical" installation
    echo   - UPS should be auto-detected via USB
    echo   - Communication type: USB
    echo   - After install: system tray icon appears
    echo ============================================================
    echo.
    echo Starting PCPE_3.1.0.exe ...
    start "" "%INSTALLER%"
) else (
    echo [!] Installer not found. Download manually:
    echo     https://www.se.com/us/en/download/document/APC_PCPE_310/
    start https://www.se.com/us/en/download/document/APC_PCPE_310/
)

echo.
echo ============================================================
echo   AFTER INSTALLATION:
echo ============================================================
echo   1. PowerChute icon will appear in system tray
echo   2. Open it to see: battery charge, runtime, input voltage
echo   3. Configure auto-shutdown on low battery
echo   4. Logs saved to: C:\ProgramData\APC\PowerChute Personal Edition\
echo   5. Run our diagnose-reboots.ps1 again to see UPS data
echo.
echo   Your SMC1000IC also supports APC SmartConnect (cloud):
echo   Register at https://smartconnect.apc.com for remote monitoring
echo ============================================================
echo.
pause
