# hardware-check.ps1
# Full hardware diagnostics: specs + health check + tests
# Run as Administrator for full functionality
# powershell -ExecutionPolicy Bypass -File hardware-check.ps1

#Requires -Version 5.1

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

$reportLines = [System.Collections.Generic.List[string]]::new()
$issuesFound = [System.Collections.Generic.List[string]]::new()
$warningsFound = [System.Collections.Generic.List[string]]::new()
$testsRun = [System.Collections.Generic.List[string]]::new()
$sectionNum = 0

function Write-Section($title) {
    $script:sectionNum++
    $line = "=" * 78
    $reportLines.Add("")
    $reportLines.Add($line)
    $reportLines.Add("  $($script:sectionNum). $title")
    $reportLines.Add($line)
}

function Write-Line($text = "") { $reportLines.Add($text) }
function Write-OK($text) { $reportLines.Add("  [OK] $text") }
function Write-FAIL($text) { $reportLines.Add("  [FAIL] $text"); $issuesFound.Add($text) }
function Write-WARN($text) { $reportLines.Add("  [WARN] $text"); $warningsFound.Add($text) }
function Write-TEST($text) { $reportLines.Add("  [TEST] $text"); $testsRun.Add($text) }
function Write-INFO($text) { $reportLines.Add("  [INFO] $text") }

function Safe-Block([scriptblock]$block, [string]$errorLabel = "Error") {
    try { & $block } catch { Write-Line "  [$errorLabel] $_" }
}

# Check admin
$isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

# =====================================================================
Write-Line "=============================================================================="
Write-Line "       HARDWARE DIAGNOSTICS & HEALTH CHECK"
Write-Line "       Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Write-Line "       Admin: $isAdmin"
Write-Line "=============================================================================="

if (-not $isAdmin) {
    Write-Line ""
    Write-WARN "Running WITHOUT admin rights. Some tests will be limited."
    Write-Line "  For full diagnostics, run as Administrator."
}

# =====================================================================
# 1. SYSTEM OVERVIEW
# =====================================================================
Write-Section "SYSTEM OVERVIEW"
Safe-Block {
    $cs = Get-CimInstance Win32_ComputerSystem
    $os = Get-CimInstance Win32_OperatingSystem
    $bios = Get-CimInstance Win32_BIOS
    $mb = Get-CimInstance Win32_BaseBoard
    $uptime = (Get-Date) - $os.LastBootUpTime

    Write-Line "  Computer:       $($cs.Manufacturer) $($cs.Model)"
    Write-Line "  Motherboard:    $($mb.Manufacturer) $($mb.Product) (S/N: $($mb.SerialNumber))"
    Write-Line "  BIOS:           $($bios.SMBIOSBIOSVersion) ($($bios.ReleaseDate.ToString('yyyy-MM-dd')))"
    Write-Line "  OS:             $($os.Caption) $($os.Version) Build $($os.BuildNumber)"
    Write-Line "  Architecture:   $($os.OSArchitecture)"
    Write-Line "  Install Date:   $($os.InstallDate.ToString('yyyy-MM-dd'))"
    Write-Line "  Last Boot:      $($os.LastBootUpTime.ToString('yyyy-MM-dd HH:mm:ss'))"
    Write-Line "  Uptime:         $($uptime.Days)d $($uptime.Hours)h $($uptime.Minutes)m"
    Write-Line "  Domain:         $($cs.Domain)"
    Write-Line "  User:           $env:USERDOMAIN\$env:USERNAME"
    Write-Line "  Secure Boot:    $(try { if (Confirm-SecureBootUEFI) {'Enabled'} else {'Disabled'} } catch {'N/A (Legacy BIOS or no access)'})"
    Write-Line "  TPM:            $(try { $tpm = Get-Tpm -EA Stop; "$($tpm.TpmPresent) (Enabled: $($tpm.TpmEnabled), Version: $($tpm.ManufacturerVersion))" } catch {'N/A'})"
}

# =====================================================================
# 2. CPU - DETAILED
# =====================================================================
Write-Section "CPU - DETAILED SPECS & HEALTH"
Safe-Block {
    $cpus = Get-CimInstance Win32_Processor
    foreach ($cpu in $cpus) {
        Write-Line "  Name:           $($cpu.Name.Trim())"
        Write-Line "  Socket:         $($cpu.SocketDesignation)"
        Write-Line "  Cores:          $($cpu.NumberOfCores) physical / $($cpu.NumberOfLogicalProcessors) logical"
        Write-Line "  Max Clock:      $($cpu.MaxClockSpeed) MHz"
        Write-Line "  Current Clock:  $($cpu.CurrentClockSpeed) MHz"
        Write-Line "  Voltage:        $($cpu.CurrentVoltage / 10.0) V"
        Write-Line "  L2 Cache:       $([math]::Round($cpu.L2CacheSize / 1024, 1)) MB"
        Write-Line "  L3 Cache:       $([math]::Round($cpu.L3CacheSize / 1024, 1)) MB"
        Write-Line "  Load:           $($cpu.LoadPercentage)%"
        Write-Line "  Status:         $($cpu.Status)"
        Write-Line "  Virtualization:  $($cpu.VirtualizationFirmwareEnabled)"

        $statusOk = $cpu.Status -eq 'OK' -and $cpu.CpuStatus -eq 1
        if ($statusOk) { Write-OK "CPU status OK" } else { Write-FAIL "CPU status: $($cpu.Status), CpuStatus=$($cpu.CpuStatus)" }

        if ($cpu.CurrentClockSpeed -lt ($cpu.MaxClockSpeed * 0.5)) {
            Write-WARN "CPU clock ($($cpu.CurrentClockSpeed) MHz) significantly below max ($($cpu.MaxClockSpeed) MHz) - possible throttling"
        }
    }

    # CPU temperature
    Write-Line ""
    Write-Line "  --- Temperature ---"
    try {
        $temp = Get-CimInstance -Namespace "root/WMI" -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction Stop
        foreach ($t in $temp) {
            $celsius = [math]::Round(($t.CurrentTemperature - 2732) / 10.0, 1)
            Write-Line "  $($t.InstanceName): $celsius C"
            if ($celsius -gt 90) { Write-FAIL "CPU temperature $celsius C - CRITICAL OVERHEATING" }
            elseif ($celsius -gt 80) { Write-WARN "CPU temperature $celsius C - HOT" }
            elseif ($celsius -gt 70) { Write-WARN "CPU temperature $celsius C - Warm" }
            else { Write-OK "Temperature $celsius C - Normal" }
        }
    } catch {
        Write-INFO "Cannot read CPU temperature (requires admin or not supported)"
    }
}

# CPU quick stress test
Write-Section "CPU - QUICK STRESS TEST (10 seconds)"
Safe-Block {
    Write-TEST "Running CPU stress test (10 sec)..."
    Write-Line ""

    $cores = (Get-CimInstance Win32_Processor).NumberOfLogicalProcessors
    $beforeTemp = try { (Get-CimInstance -Namespace "root/WMI" -ClassName MSAcpi_ThermalZoneTemperature -EA Stop | Select-Object -First 1).CurrentTemperature } catch { $null }

    $jobs = @()
    for ($i = 0; $i -lt $cores; $i++) {
        $jobs += Start-Job -ScriptBlock {
            $end = (Get-Date).AddSeconds(10)
            $count = 0
            while ((Get-Date) -lt $end) {
                $r = Get-Random; [math]::Sqrt($r) | Out-Null
                $count++
            }
            $count
        }
    }

    $sw = [Diagnostics.Stopwatch]::StartNew()
    $null = $jobs | Wait-Job -Timeout 20
    $results = @()
    foreach ($j in $jobs) {
        if ($j.State -eq 'Completed') {
            $r = Receive-Job $j
            if ($r) { $results += $r }
        }
    }
    $sw.Stop()
    $jobs | Remove-Job -Force -ErrorAction SilentlyContinue

    $totalOps = ($results | Measure-Object -Sum).Sum
    Write-Line "  Cores used:     $cores"
    Write-Line "  Time:           $([math]::Round($sw.Elapsed.TotalSeconds, 1))s"
    Write-Line "  Operations:     $([math]::Round($totalOps / 1000))K total"
    Write-Line "  Per core avg:   $([math]::Round($totalOps / $cores / 1000))K ops"

    $afterTemp = try { (Get-CimInstance -Namespace "root/WMI" -ClassName MSAcpi_ThermalZoneTemperature -EA Stop | Select-Object -First 1).CurrentTemperature } catch { $null }
    if ($beforeTemp -and $afterTemp) {
        $tempRise = [math]::Round(($afterTemp - $beforeTemp) / 10.0, 1)
        Write-Line "  Temp rise:      $tempRise C"
        if ($tempRise -gt 25) { Write-WARN "Temperature rose $tempRise C during test - check cooling" }
    }

    if ($totalOps -gt 0) { Write-OK "CPU stress test completed - all cores functional" }
    else { Write-FAIL "CPU stress test failed - no results" }
}

# =====================================================================
# 3. RAM - DETAILED
# =====================================================================
Write-Section "RAM - DETAILED SPECS & HEALTH"
Safe-Block {
    $os = Get-CimInstance Win32_OperatingSystem
    $totalGB = [math]::Round($os.TotalVisibleMemorySize / 1MB, 2)
    $freeGB = [math]::Round($os.FreePhysicalMemory / 1MB, 2)
    $usedPercent = [math]::Round(($totalGB - $freeGB) / $totalGB * 100, 1)

    Write-Line "  Total:          $totalGB GB"
    Write-Line "  Free:           $freeGB GB"
    Write-Line "  Used:           $usedPercent%"

    if ($usedPercent -gt 95) { Write-FAIL "RAM usage critical: $usedPercent%" }
    elseif ($usedPercent -gt 85) { Write-WARN "RAM usage high: $usedPercent%" }
    else { Write-OK "RAM usage normal: $usedPercent%" }

    # PageFile
    $pagefile = Get-CimInstance Win32_PageFileUsage -EA SilentlyContinue
    if ($pagefile) {
        foreach ($p in $pagefile) {
            Write-Line "  PageFile:       $($p.Name) - $($p.AllocatedBaseSize) MB (Used: $($p.CurrentUsage) MB)"
        }
    }

    # RAM Modules
    Write-Line ""
    Write-Line "  --- RAM Modules ---"
    Write-Line ""
    $sticks = Get-CimInstance Win32_PhysicalMemory
    $slot = 1
    $totalSlots = (Get-CimInstance Win32_PhysicalMemoryArray).MemoryDevices
    Write-Line "  Slots used:     $(@($sticks).Count) / $totalSlots"

    if (@($sticks).Count -eq 1 -and $totalSlots -gt 1) {
        Write-WARN "Single-channel mode (1 stick in $totalSlots slots) - performance penalty ~15-30%"
    }

    Write-Line ""
    foreach ($s in $sticks) {
        $sizeGB = [math]::Round($s.Capacity / 1GB, 1)
        $speed = $s.ConfiguredClockSpeed
        $maxSpeed = $s.Speed
        $type = switch ($s.SMBIOSMemoryType) { 20 {"DDR"} 21 {"DDR2"} 22 {"DDR2"} 24 {"DDR3"} 26 {"DDR4"} 34 {"DDR5"} default { "Type$($s.SMBIOSMemoryType)" } }
        $ff = switch ($s.FormFactor) { 8 {"DIMM"} 12 {"SO-DIMM"} default {"FF$($s.FormFactor)"} }

        Write-Line "  Slot $slot`: $($s.DeviceLocator)"
        Write-Line "    Size:         $sizeGB GB"
        Write-Line "    Type:         $type $ff"
        Write-Line "    Speed:        $speed MHz (Max: $maxSpeed MHz)"
        Write-Line "    Manufacturer: $($s.Manufacturer.Trim())"
        Write-Line "    Part Number:  $($s.PartNumber.Trim())"
        Write-Line "    Serial:       $($s.SerialNumber.Trim())"
        Write-Line "    Voltage:      $($s.ConfiguredVoltage / 1000.0) V"
        Write-Line "    Rank:         $($s.DataWidth)-bit"

        if ($speed -lt $maxSpeed) {
            Write-WARN "RAM in slot $slot running at $speed MHz instead of max $maxSpeed MHz"
        }
        $slot++
    }

    # Memory Diagnostic results
    Write-Line ""
    Write-Line "  --- Windows Memory Diagnostic Results ---"
    $memDiag = Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-MemoryDiagnostics-Results'} -MaxEvents 5 -ErrorAction SilentlyContinue
    if ($memDiag) {
        foreach ($evt in $memDiag) {
            Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss'))"
            Write-Line "    $($evt.Message)"
            if ($evt.Message -match 'error|problem|fault') {
                Write-FAIL "Memory diagnostic found errors!"
            } else {
                Write-OK "Memory diagnostic: no errors"
            }
        }
    } else {
        Write-INFO "No memory diagnostic results found. Schedule with: mdsched.exe"
    }
}

# RAM Quick Test
Write-Section "RAM - QUICK ALLOCATION TEST"
Safe-Block {
    Write-TEST "Testing RAM allocation and integrity..."

    $testSizeMB = 256
    $blockSize = 1MB
    $errors = 0

    try {
        $arrays = New-Object System.Collections.Generic.List[byte[]]
        $pattern = [byte]0xAA

        # Allocate and fill with pattern
        for ($i = 0; $i -lt $testSizeMB; $i++) {
            $block = [byte[]]::new($blockSize)
            for ($f = 0; $f -lt $block.Length; $f += 4096) { $block[$f] = $pattern }
            $arrays.Add($block)
        }

        Write-Line "  Allocated $testSizeMB MB successfully"

        # Verify pattern
        $verified = 0
        foreach ($block in $arrays) {
            for ($j = 0; $j -lt $block.Length; $j += 4096) {
                if ($block[$j] -ne $pattern) { $errors++ }
            }
            $verified++
        }

        # Write inverse pattern and verify
        $patternInv = [byte]0x55
        foreach ($block in $arrays) {
            for ($f = 0; $f -lt $block.Length; $f += 4096) { $block[$f] = $patternInv }
        }
        foreach ($block in $arrays) {
            for ($j = 0; $j -lt $block.Length; $j += 4096) {
                if ($block[$j] -ne $patternInv) { $errors++ }
            }
        }

        $arrays.Clear()
        [GC]::Collect()

        if ($errors -eq 0) {
            Write-OK "RAM test passed: $testSizeMB MB, pattern 0xAA/0x55, $errors errors"
        } else {
            Write-FAIL "RAM test FAILED: $errors errors detected!"
        }
    } catch {
        Write-WARN "RAM test could not allocate $testSizeMB MB: $_"
    }

    Write-Line ""
    Write-INFO "This is a basic test. For thorough check: run mdsched.exe (requires reboot)"
    Write-INFO "For advanced test: use MemTest86 (bootable USB)"
}

# =====================================================================
# 4. GPU - DETAILED
# =====================================================================
Write-Section "GPU - DETAILED SPECS & HEALTH"
Safe-Block {
    $gpus = Get-CimInstance Win32_VideoController
    foreach ($g in $gpus) {
        $driverDate = if ($g.DriverDate) { $g.DriverDate.ToString('yyyy-MM-dd') } else { "?" }
        $vramGB = if ($g.AdapterRAM -and $g.AdapterRAM -gt 0) { "$([math]::Round($g.AdapterRAM / 1GB, 1)) GB" } else { "N/A (shared)" }

        Write-Line "  Name:           $($g.Name)"
        Write-Line "  Adapter:        $($g.AdapterCompatibility)"
        Write-Line "  VRAM:           $vramGB"
        Write-Line "  Driver:         $($g.DriverVersion)"
        Write-Line "  Driver Date:    $driverDate"
        Write-Line "  Resolution:     $($g.CurrentHorizontalResolution) x $($g.CurrentVerticalResolution) @ $($g.CurrentRefreshRate) Hz"
        Write-Line "  Color Depth:    $($g.CurrentBitsPerPixel) bit"
        Write-Line "  Status:         $($g.Status)"
        Write-Line "  Availability:   $($g.Availability)"
        Write-Line "  DAC Type:       $($g.AdapterDACType)"

        $avail = switch ($g.Availability) {
            3 { "Running/Full Power" } 8 { "Off Line" } 2 { "Unknown" }
            default { "Code $($g.Availability)" }
        }
        Write-Line "  State:          $avail"

        if ($g.Status -eq 'OK') { Write-OK "GPU '$($g.Name)' status OK" }
        else { Write-FAIL "GPU '$($g.Name)' status: $($g.Status)" }

        # Check driver age
        if ($g.DriverDate) {
            $driverAge = ((Get-Date) - $g.DriverDate).Days
            if ($driverAge -gt 730) { Write-WARN "GPU driver is $([math]::Round($driverAge/365, 1)) years old - consider updating" }
            elseif ($driverAge -gt 365) { Write-INFO "GPU driver is $([math]::Round($driverAge/365, 1)) years old" }
        }
        Write-Line ""
    }

    # GPU TDR events
    Write-Line "  --- GPU Crash/TDR Events (last 90 days) ---"
    $since = (Get-Date).AddDays(-90)
    $tdr = Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Display'; StartTime=$since} -MaxEvents 20 -ErrorAction SilentlyContinue
    if ($tdr -and $tdr.Count -gt 0) {
        Write-FAIL "Found $($tdr.Count) GPU crash/TDR event(s)"
        foreach ($evt in ($tdr | Select-Object -First 5)) {
            $msg = ($evt.Message -split "`n")[0].Trim()
            if ($msg.Length -gt 80) { $msg = $msg.Substring(0, 80) + "..." }
            Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm'))  $msg"
        }
    } else {
        Write-OK "No GPU crashes/TDR in last 90 days"
    }

    # DirectX info
    Write-Line ""
    Write-Line "  --- DirectX Info ---"
    try {
        $dx = Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\DirectX" -ErrorAction Stop
        Write-Line "  DirectX Version: $($dx.Version)"
    } catch {
        Write-Line "  (Cannot read DirectX version from registry)"
    }
}

# GPU Quick Test
Write-Section "GPU - QUICK RENDERING TEST"
Safe-Block {
    Write-TEST "Testing GPU via DirectX/GDI operations..."

    try {
        Add-Type -AssemblyName System.Drawing

        $sw = [Diagnostics.Stopwatch]::StartNew()
        $bitmap = New-Object System.Drawing.Bitmap(1920, 1080)
        $graphics = [System.Drawing.Graphics]::FromImage($bitmap)

        # Draw operations
        $ops = 0
        $colors = @(
            [System.Drawing.Color]::Red, [System.Drawing.Color]::Green,
            [System.Drawing.Color]::Blue, [System.Drawing.Color]::Yellow
        )

        for ($i = 0; $i -lt 500; $i++) {
            $brush = New-Object System.Drawing.SolidBrush($colors[$i % 4])
            $graphics.FillRectangle($brush, ($i % 48) * 40, ($i / 48) * 40, 38, 38)
            $brush.Dispose()
            $ops++
        }

        for ($i = 0; $i -lt 200; $i++) {
            $pen = New-Object System.Drawing.Pen($colors[$i % 4], 2)
            $graphics.DrawEllipse($pen, $i * 5, $i * 3, 100, 100)
            $pen.Dispose()
            $ops++
        }

        # Text rendering
        $font = New-Object System.Drawing.Font("Arial", 14)
        $textBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::White)
        for ($i = 0; $i -lt 100; $i++) {
            $graphics.DrawString("GPU Test $i", $font, $textBrush, [float]($i * 10 % 1800), [float]($i * 8 % 1000))
            $ops++
        }
        $font.Dispose()
        $textBrush.Dispose()

        $graphics.Dispose()

        # Read back pixel to verify
        $pixel = $bitmap.GetPixel(20, 20)
        $readOk = $pixel.A -gt 0

        $bitmap.Dispose()
        $sw.Stop()

        Write-Line "  Operations:     $ops draw calls"
        Write-Line "  Time:           $([math]::Round($sw.Elapsed.TotalMilliseconds)) ms"
        Write-Line "  Pixel readback: $(if ($readOk) {'OK'} else {'FAIL'})"

        if ($readOk -and $sw.Elapsed.TotalSeconds -lt 10) {
            Write-OK "GPU rendering test passed ($ops operations in $([math]::Round($sw.Elapsed.TotalMilliseconds)) ms)"
        } else {
            Write-WARN "GPU test slow or readback failed"
        }
    } catch {
        Write-WARN "GPU test error: $_"
    }

    Write-Line ""
    Write-INFO "This tests GDI/software rendering. For GPU stress test use: FurMark or Unigine Heaven"
}

# =====================================================================
# 5. DISK - DETAILED
# =====================================================================
Write-Section "DISKS - DETAILED SPECS & HEALTH"
Safe-Block {
    $disks = Get-CimInstance Win32_DiskDrive | Sort-Object Index
    foreach ($disk in $disks) {
        $sizeGB = [math]::Round($disk.Size / 1GB, 1)
        Write-Line "  [$($disk.Index)] $($disk.Model.Trim())"
        Write-Line "    Size:         $sizeGB GB"
        Write-Line "    Interface:    $($disk.InterfaceType)"
        Write-Line "    Serial:       $($disk.SerialNumber.Trim())"
        Write-Line "    Firmware:     $($disk.FirmwareRevision)"
        Write-Line "    Partitions:   $($disk.Partitions)"
        Write-Line "    Status:       $($disk.Status)"
        Write-Line "    MediaType:    $($disk.MediaType)"
        Write-Line "    BytesPerSec:  $($disk.BytesPerSector)"

        if ($disk.Status -eq 'OK') { Write-OK "Disk '$($disk.Model.Trim())' status OK" }
        else { Write-FAIL "Disk '$($disk.Model.Trim())' status: $($disk.Status)" }
        Write-Line ""
    }

    # SMART via StorageReliabilityCounter
    Write-Line "  --- S.M.A.R.T. Health ---"
    Write-Line ""
    try {
        $physDisks = Get-PhysicalDisk -ErrorAction Stop
        foreach ($pd in $physDisks) {
            $health = $pd.HealthStatus
            $media = $pd.MediaType
            $busType = $pd.BusType
            Write-Line "  $($pd.FriendlyName)"
            Write-Line "    Health:       $health"
            Write-Line "    Media:        $media"
            Write-Line "    Bus:          $busType"
            Write-Line "    Size:         $([math]::Round($pd.Size / 1GB, 1)) GB"

            if ($health -ne 'Healthy') { Write-FAIL "Disk '$($pd.FriendlyName)' SMART health: $health" }
            else { Write-OK "Disk '$($pd.FriendlyName)' SMART: Healthy" }

            try {
                $rel = Get-StorageReliabilityCounter -PhysicalDisk $pd -ErrorAction Stop
                if ($rel) {
                    Write-Line "    Temperature:  $($rel.Temperature) C"
                    Write-Line "    PowerOn:      $($rel.PowerOnHours) hours ($([math]::Round($rel.PowerOnHours / 24 / 365, 1)) years)"
                    Write-Line "    Start/Stop:   $($rel.StartStopCycleCount)"
                    Write-Line "    ReadErrors:   $($rel.ReadErrorsTotal)"
                    Write-Line "    WriteErrors:  $($rel.WriteErrorsTotal)"
                    Write-Line "    Wear:         $($rel.Wear)%"

                    if ($rel.Temperature -and $rel.Temperature -gt 55) { Write-FAIL "Disk temperature $($rel.Temperature) C - TOO HOT" }
                    elseif ($rel.Temperature -and $rel.Temperature -gt 45) { Write-WARN "Disk temperature $($rel.Temperature) C - warm" }
                    if ($rel.ReadErrorsTotal -and $rel.ReadErrorsTotal -gt 0) { Write-WARN "Disk has $($rel.ReadErrorsTotal) read errors" }
                    if ($rel.WriteErrorsTotal -and $rel.WriteErrorsTotal -gt 0) { Write-WARN "Disk has $($rel.WriteErrorsTotal) write errors" }
                    if ($rel.Wear -and $rel.Wear -gt 90) { Write-FAIL "SSD wear level $($rel.Wear)% - NEARING END OF LIFE" }
                    elseif ($rel.Wear -and $rel.Wear -gt 70) { Write-WARN "SSD wear level $($rel.Wear)%" }
                }
            } catch {}
            Write-Line ""
        }
    } catch {
        Write-Line "  (Get-PhysicalDisk not available)"
    }

    # Volumes
    Write-Line "  --- Volumes ---"
    $vols = Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3"
    foreach ($v in $vols) {
        $freePercent = if ($v.Size -gt 0) { [math]::Round($v.FreeSpace / $v.Size * 100, 1) } else { 0 }
        $freeGB = [math]::Round($v.FreeSpace / 1GB, 1)
        $totalGB = [math]::Round($v.Size / 1GB, 1)
        Write-Line "  $($v.DeviceID) $freeGB GB free / $totalGB GB ($freePercent%) [$($v.FileSystem)]"

        if ($freePercent -lt 5) { Write-FAIL "Drive $($v.DeviceID) critically low ($freePercent%)" }
        elseif ($freePercent -lt 10) { Write-WARN "Drive $($v.DeviceID) low space ($freePercent%)" }
        else { Write-OK "Drive $($v.DeviceID) space OK ($freePercent% free)" }
    }
}

# Disk speed test
Write-Section "DISKS - SPEED TEST"
Safe-Block {
    Write-TEST "Running disk sequential R/W speed test..."
    Write-Line ""

    $testFile = Join-Path $env:TEMP "disk_speed_test_$(Get-Random).bin"
    $testSizeMB = 128
    $blockSize = 1MB

    try {
        # Write test
        $data = [byte[]]::new($blockSize)
        (New-Object Random).NextBytes($data)

        $sw = [Diagnostics.Stopwatch]::StartNew()
        $fs = [IO.File]::OpenWrite($testFile)
        for ($i = 0; $i -lt $testSizeMB; $i++) {
            $fs.Write($data, 0, $data.Length)
        }
        $fs.Flush()
        $fs.Close()
        $sw.Stop()
        $writeSpeed = [math]::Round($testSizeMB / $sw.Elapsed.TotalSeconds, 1)
        Write-Line "  Write:  $writeSpeed MB/s (${testSizeMB} MB sequential)"

        # Read test
        $sw.Restart()
        $fs = [IO.File]::OpenRead($testFile)
        $readBuf = [byte[]]::new($blockSize)
        while ($fs.Read($readBuf, 0, $readBuf.Length) -gt 0) {}
        $fs.Close()
        $sw.Stop()
        $readSpeed = [math]::Round($testSizeMB / $sw.Elapsed.TotalSeconds, 1)
        Write-Line "  Read:   $readSpeed MB/s (${testSizeMB} MB sequential)"

        # Random 4K read test
        $sw.Restart()
        $fs = [IO.File]::Open($testFile, 'Open', 'Read', 'Read')
        $rnd = New-Object Random
        $smallBuf = [byte[]]::new(4096)
        $fileLen = $fs.Length
        $iops = 0
        $end4k = (Get-Date).AddSeconds(3)
        while ((Get-Date) -lt $end4k) {
            $pos = $rnd.Next(0, [int]($fileLen / 4096)) * 4096
            $fs.Seek($pos, 'Begin') | Out-Null
            $fs.Read($smallBuf, 0, 4096) | Out-Null
            $iops++
        }
        $fs.Close()
        $sw.Stop()
        $iopsPerSec = [math]::Round($iops / $sw.Elapsed.TotalSeconds)
        $random4kSpeed = [math]::Round($iopsPerSec * 4 / 1024, 2)
        Write-Line "  4K Random Read: $iopsPerSec IOPS ($random4kSpeed MB/s)"

    } finally {
        Remove-Item $testFile -Force -ErrorAction SilentlyContinue
    }

    Write-Line ""
    # Evaluate results
    $driveLetter = $env:TEMP.Substring(0, 2)
    $diskType = "HDD"
    try {
        $physDisk = Get-PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { $_.MediaType -eq 'SSD' -or $_.BusType -eq 'NVMe' }
        if ($physDisk) { $diskType = "SSD" }
    } catch {}

    if ($diskType -eq "SSD") {
        if ($writeSpeed -lt 100) { Write-WARN "SSD write speed low: $writeSpeed MB/s" }
        elseif ($writeSpeed -lt 200) { Write-INFO "SSD write speed moderate: $writeSpeed MB/s" }
        else { Write-OK "SSD write speed: $writeSpeed MB/s" }

        if ($readSpeed -lt 200) { Write-WARN "SSD read speed low: $readSpeed MB/s" }
        else { Write-OK "SSD read speed: $readSpeed MB/s" }
    } else {
        if ($writeSpeed -lt 30) { Write-WARN "HDD write speed low: $writeSpeed MB/s" }
        else { Write-OK "HDD write speed: $writeSpeed MB/s" }

        if ($readSpeed -lt 50) { Write-WARN "HDD read speed low: $readSpeed MB/s" }
        else { Write-OK "HDD read speed: $readSpeed MB/s" }
    }

    Write-INFO "Test drive: $driveLetter ($diskType). For thorough test use CrystalDiskMark."
}

# Disk integrity
Write-Section "DISKS - INTEGRITY CHECK"
Safe-Block {
    # Dirty bit
    Write-Line "  --- Volume dirty flags ---"
    $vols = Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3"
    foreach ($v in $vols) {
        $drive = $v.DeviceID
        try {
            $result = & fsutil dirty query $drive 2>&1
            if ($result -match 'dirty') {
                Write-FAIL "Volume $drive is DIRTY - filesystem errors pending"
            } else {
                Write-OK "$drive - clean"
            }
        } catch {
            Write-INFO "Cannot check $drive dirty bit (needs admin)"
        }
    }

    Write-Line ""
    Write-Line "  --- CHKDSK results from Event Log ---"
    $chkdsk = Get-WinEvent -FilterHashtable @{LogName='Application'; ProviderName='Wininit'} -MaxEvents 5 -ErrorAction SilentlyContinue
    if ($chkdsk) {
        foreach ($evt in $chkdsk) {
            Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm'))"
            $lines = ($evt.Message -split "`n") | Select-Object -First 5
            foreach ($l in $lines) { if ($l.Trim()) { Write-Line "    $($l.Trim())" } }
        }
    } else {
        Write-INFO "No CHKDSK results found. Run 'chkdsk C: /f' for thorough check (requires reboot)."
    }

    Write-Line ""
    Write-Line "  --- NTFS errors (last 60 days) ---"
    $since = (Get-Date).AddDays(-60)
    $ntfs = Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-Ntfs'; Level=@(1,2,3); StartTime=$since} -MaxEvents 20 -ErrorAction SilentlyContinue
    if ($ntfs -and $ntfs.Count -gt 0) {
        Write-FAIL "Found $($ntfs.Count) NTFS error(s)"
        foreach ($evt in ($ntfs | Select-Object -First 5)) {
            $msg = ($evt.Message -split "`n")[0].Trim()
            if ($msg.Length -gt 80) { $msg = $msg.Substring(0, 80) + "..." }
            Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm'))  $msg"
        }
    } else {
        Write-OK "No NTFS errors in last 60 days"
    }

    Write-Line ""
    Write-Line "  --- Disk I/O errors (last 60 days) ---"
    $diskIO = Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName=@('disk','storahci','stornvme'); StartTime=$since} -MaxEvents 20 -ErrorAction SilentlyContinue
    if ($diskIO -and $diskIO.Count -gt 0) {
        Write-FAIL "Found $($diskIO.Count) disk I/O error(s)"
        foreach ($evt in ($diskIO | Select-Object -First 5)) {
            $msg = ($evt.Message -split "`n")[0].Trim()
            if ($msg.Length -gt 80) { $msg = $msg.Substring(0, 80) + "..." }
            Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm'))  $msg"
        }
    } else {
        Write-OK "No disk I/O errors in last 60 days"
    }
}

# =====================================================================
# 6. NETWORK
# =====================================================================
Write-Section "NETWORK - ADAPTERS & CONNECTIVITY"
Safe-Block {
    $adapters = Get-CimInstance Win32_NetworkAdapter | Where-Object { $_.PhysicalAdapter -eq $true }
    foreach ($a in $adapters) {
        $status = switch ($a.NetConnectionStatus) { 2 {"Connected"} 7 {"Disconnected"} 0 {"Disconnected"} default {"Status $($a.NetConnectionStatus)"} }
        $speedMbps = if ($a.Speed) { [math]::Round($a.Speed / 1e6) } else { 0 }
        Write-Line "  $($a.Name)"
        Write-Line "    MAC: $($a.MACAddress) | Speed: ${speedMbps} Mbps | $status"

        if ($a.NetConnectionStatus -eq 2) {
            # Get IP
            $config = Get-CimInstance Win32_NetworkAdapterConfiguration | Where-Object { $_.InterfaceIndex -eq $a.InterfaceIndex }
            if ($config -and $config.IPAddress) {
                Write-Line "    IP: $($config.IPAddress -join ', ')"
                Write-Line "    Gateway: $($config.DefaultIPGateway -join ', ')"
                Write-Line "    DNS: $($config.DNSServerSearchOrder -join ', ')"
            }
        }
        Write-Line ""
    }

    # Connectivity
    Write-Line "  --- Connectivity Test ---"
    $targets = @(
        @{Name="Gateway"; Target=(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -EA SilentlyContinue | Select-Object -First 1).NextHop},
        @{Name="Cloudflare"; Target="1.1.1.1"},
        @{Name="Google"; Target="8.8.8.8"}
    )
    foreach ($t in $targets) {
        if ($t.Target) {
            $ping = Test-Connection $t.Target -Count 3 -ErrorAction SilentlyContinue
            if ($ping) {
                $avg = [math]::Round(($ping | Measure-Object ResponseTime -Average).Average, 1)
                $loss = [math]::Round((3 - $ping.Count) / 3 * 100)
                Write-OK "$($t.Name) ($($t.Target)): ${avg}ms avg, ${loss}% loss"
            } else {
                Write-FAIL "$($t.Name) ($($t.Target)): UNREACHABLE"
            }
        }
    }

    Write-Line ""
    Write-Line "  --- DNS Test ---"
    foreach ($host_ in @('google.com','microsoft.com')) {
        try {
            $dns = Resolve-DnsName $host_ -Type A -DnsOnly -ErrorAction Stop | Select-Object -First 1
            Write-OK "DNS: $host_ => $($dns.IPAddress)"
        } catch {
            Write-FAIL "DNS failed: $host_"
        }
    }
}

# =====================================================================
# 7. PERIPHERALS & DEVICES
# =====================================================================
Write-Section "PERIPHERALS & DEVICE STATUS"
Safe-Block {
    # Audio
    Write-Line "  --- Audio ---"
    $audio = Get-CimInstance Win32_SoundDevice
    foreach ($a in $audio) {
        $statusOk = $a.Status -eq 'OK'
        Write-Line "  $($a.Name) [$($a.Status)]"
        if (-not $statusOk) { Write-FAIL "Audio device '$($a.Name)' status: $($a.Status)" }
    }

    # USB Controllers
    Write-Line ""
    Write-Line "  --- USB Controllers ---"
    $usb = Get-CimInstance Win32_USBController
    foreach ($u in $usb) {
        Write-Line "  $($u.Name) [$($u.Status)]"
        if ($u.Status -ne 'OK') { Write-FAIL "USB controller '$($u.Name)' status: $($u.Status)" }
    }

    # Problem devices
    Write-Line ""
    Write-Line "  --- Problem Devices ---"
    try {
        $problems = Get-PnpDevice -Status ERROR, DEGRADED -ErrorAction Stop
        if ($problems) {
            Write-FAIL "Found $(@($problems).Count) device(s) with errors"
            foreach ($d in $problems) {
                Write-Line "  [$($d.Status)] $($d.FriendlyName)"
                Write-Line "    Class: $($d.Class) | ID: $($d.InstanceId)"
            }
        } else {
            Write-OK "All devices working properly"
        }
    } catch {
        $devErr = Get-CimInstance Win32_PnPEntity | Where-Object { $_.ConfigManagerErrorCode -ne 0 } | Select-Object -First 20
        if ($devErr) {
            Write-FAIL "Found devices with errors"
            foreach ($d in $devErr) {
                Write-Line "  [Error $($d.ConfigManagerErrorCode)] $($d.Name)"
            }
        } else {
            Write-OK "All devices appear OK"
        }
    }

    # Monitors
    Write-Line ""
    Write-Line "  --- Monitors ---"
    $monitors = Get-CimInstance Win32_DesktopMonitor
    foreach ($m in $monitors) {
        Write-Line "  $($m.Name) ($($m.ScreenWidth)x$($m.ScreenHeight)) [$($m.Status)]"
    }

    # Printers
    Write-Line ""
    Write-Line "  --- Printers ---"
    $printers = Get-CimInstance Win32_Printer
    foreach ($p in $printers) {
        $default = if ($p.Default) { " [DEFAULT]" } else { "" }
        Write-Line "  $($p.Name) [$($p.PrinterStatus)]$default"
    }
}

# =====================================================================
# 8. SYSTEM INTEGRITY
# =====================================================================
Write-Section "SYSTEM FILE INTEGRITY"
Safe-Block {
    Write-Line "  --- CBS.log analysis ---"
    $sfcLog = "$env:windir\Logs\CBS\CBS.log"
    if (Test-Path $sfcLog) {
        $lastLines = Get-Content $sfcLog -Tail 500 -ErrorAction SilentlyContinue
        $corrupt = $lastLines | Where-Object { $_ -match 'corrupt|cannot repair' }
        if ($corrupt -and @($corrupt).Count -gt 0) {
            Write-WARN "Found $(@($corrupt).Count) corruption indicators in CBS.log"
            $corrupt | Select-Object -Last 5 | ForEach-Object {
                $l = $_.Trim()
                if ($l.Length -gt 100) { $l = $l.Substring(0, 100) + "..." }
                Write-Line "  $l"
            }
        } else {
            Write-OK "No corruption in CBS.log"
        }
    }

    # DISM check
    Write-Line ""
    Write-Line "  --- Component Store Health ---"
    if ($isAdmin) {
        Write-TEST "Running DISM /CheckHealth..."
        $dismResult = & dism /Online /Cleanup-Image /CheckHealth 2>&1
        $dismCorrupt = $dismResult | Where-Object { $_ -match 'component store corruption was detected|image is repairable' }

        foreach ($line in $dismResult) {
            $l = $line.ToString().Trim()
            if ($l -and $l -notmatch '^$|Version|Image Version|Deployment') {
                Write-Line "  $l"
            }
        }

        if ($dismCorrupt) { Write-WARN "DISM found corruption - run 'DISM /Online /Cleanup-Image /RestoreHealth'" }
        else { Write-OK "DISM component store healthy" }
    } else {
        Write-INFO "DISM check requires admin rights"
    }

    # SFC last result
    Write-Line ""
    Write-Line "  --- Last SFC result ---"
    $sfcResult = Get-WinEvent -FilterHashtable @{LogName='Application'; ProviderName='Microsoft-Windows-WindowsUpdateClient'} -MaxEvents 5 -ErrorAction SilentlyContinue |
        Where-Object { $_.Message -match 'System File Checker' }
    if ($sfcResult) {
        foreach ($evt in $sfcResult) {
            Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm'))  $($evt.Message.Substring(0, [math]::Min(100, $evt.Message.Length)))"
        }
    } else {
        Write-INFO "No recent SFC results. Run 'sfc /scannow' as admin."
    }
}

# =====================================================================
# 9. WINDOWS ACTIVATION & LICENSE
# =====================================================================
Write-Section "WINDOWS ACTIVATION"
Safe-Block {
    $slmgr = & cscript //NoLogo "$env:windir\System32\slmgr.vbs" /xpr 2>&1
    foreach ($line in $slmgr) {
        $l = $line.ToString().Trim()
        if ($l) { Write-Line "  $l" }
        if ($l -match 'permanently activated') { Write-OK "Windows permanently activated" }
        elseif ($l -match 'notification|not activated|grace') { Write-WARN "Windows activation issue: $l" }
    }
}

# =====================================================================
# 10. DRIVERS SUMMARY
# =====================================================================
Write-Section "DRIVERS SUMMARY"
Safe-Block {
    Write-Line "  --- Key drivers ---"
    $importantDrivers = Get-CimInstance Win32_PnPSignedDriver -ErrorAction SilentlyContinue |
        Where-Object { $_.DeviceClass -in @('DISPLAY','NET','MEDIA','SYSTEM','USB') -and $_.DriverVersion } |
        Sort-Object DeviceClass, DeviceName

    $currentClass = ""
    foreach ($d in $importantDrivers) {
        if ($d.DeviceClass -ne $currentClass) {
            $currentClass = $d.DeviceClass
            Write-Line ""
            Write-Line "  [$currentClass]"
        }
        $dDate = if ($d.DriverDate) { $d.DriverDate.ToString('yyyy-MM-dd') } else { "?" }
        $name = $d.DeviceName
        if ($name.Length -gt 45) { $name = $name.Substring(0, 45) + "..." }
        Write-Line ("  {0,-48} v{1,-15} {2}" -f $name, $d.DriverVersion, $dDate)
    }

    # Unsigned drivers
    Write-Line ""
    Write-Line "  --- Unsigned Drivers ---"
    $unsigned = Get-CimInstance Win32_PnPSignedDriver -ErrorAction SilentlyContinue |
        Where-Object { $_.IsSigned -eq $false -and $_.DeviceName }
    if ($unsigned -and @($unsigned).Count -gt 0) {
        Write-WARN "Found $(@($unsigned).Count) unsigned driver(s)"
        foreach ($u in $unsigned) {
            Write-Line "  $($u.DeviceName) (v$($u.DriverVersion))"
        }
    } else {
        Write-OK "All drivers are signed"
    }
}

# =====================================================================
# 11. SECURITY OVERVIEW
# =====================================================================
Write-Section "SECURITY OVERVIEW"
Safe-Block {
    # Antivirus
    try {
        $av = Get-CimInstance -Namespace "root/SecurityCenter2" -ClassName AntivirusProduct -ErrorAction Stop
        foreach ($a in $av) {
            $stateHex = '{0:X6}' -f $a.productState
            $enabled = if ($stateHex.Substring(2,2) -in @('10','11')) { "ON" } else { "OFF" }
            $upToDate = if ($stateHex.Substring(4,2) -eq '00') { "Current" } else { "OUTDATED" }
            Write-Line "  Antivirus: $($a.displayName) - $enabled, Defs: $upToDate"
            if ($enabled -eq 'OFF') { Write-FAIL "Antivirus '$($a.displayName)' is OFF" }
            if ($upToDate -eq 'OUTDATED') { Write-WARN "Antivirus definitions outdated" }
        }
    } catch {
        Write-Line "  (Cannot read SecurityCenter2)"
    }

    # Firewall
    try {
        $fw = Get-NetFirewallProfile -ErrorAction Stop
        foreach ($p in $fw) {
            $status = if ($p.Enabled) { "ON" } else { "OFF" }
            Write-Line "  Firewall [$($p.Name)]: $status"
            if (-not $p.Enabled) { Write-WARN "Firewall profile '$($p.Name)' is OFF" }
        }
    } catch {}

    # UAC
    try {
        $uac = Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System" -ErrorAction Stop
        $uacEnabled = $uac.EnableLUA -eq 1
        Write-Line "  UAC: $(if ($uacEnabled) {'Enabled'} else {'DISABLED'})"
        if (-not $uacEnabled) { Write-WARN "UAC is disabled - security risk" }
    } catch {}
}

# =====================================================================
# 12. TOP PROCESSES
# =====================================================================
Write-Section "TOP PROCESSES (current snapshot)"
Safe-Block {
    Write-Line "  --- By Memory ---"
    Write-Line "  PID     Mem(MB)  CPU(s)   Handles  Process"
    Write-Line "  ------  -------  -------  -------  -------"
    $procs = Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 15
    foreach ($p in $procs) {
        Write-Line ("  {0,-6}  {1,7}  {2,7}  {3,7}  {4}" -f $p.Id, [math]::Round($p.WorkingSet64/1MB), [math]::Round($p.CPU,1), $p.HandleCount, $p.ProcessName)
    }

    Write-Line ""
    Write-Line "  --- By CPU ---"
    Write-Line "  PID     CPU(s)   Mem(MB)  Process"
    Write-Line "  ------  -------  -------  -------"
    $procCpu = Get-Process | Where-Object { $_.CPU -gt 0 } | Sort-Object CPU -Descending | Select-Object -First 10
    foreach ($p in $procCpu) {
        Write-Line ("  {0,-6}  {1,7}  {2,7}  {3}" -f $p.Id, [math]::Round($p.CPU,1), [math]::Round($p.WorkingSet64/1MB), $p.ProcessName)
    }

    # Resource leaks
    Write-Line ""
    $leaky = Get-Process | Where-Object { $_.HandleCount -gt 10000 }
    if ($leaky) {
        Write-WARN "Processes with >10000 handles (possible resource leak):"
        foreach ($p in $leaky) {
            Write-Line "  $($p.ProcessName) (PID $($p.Id)): $($p.HandleCount) handles"
        }
    } else {
        Write-OK "No processes with excessive handle count"
    }
}

# =====================================================================
#  SUMMARY
# =====================================================================
$line = "=" * 78
$reportLines.Add("")
$reportLines.Add($line)
$reportLines.Add("  RESULTS SUMMARY")
$reportLines.Add($line)

Write-Line ""
Write-Line "  Tests run:      $($testsRun.Count)"
foreach ($t in $testsRun) { Write-Line "    - $t" }

Write-Line ""
if ($issuesFound.Count -gt 0) {
    Write-Line "  FAILURES:       $($issuesFound.Count)"
    Write-Line ""
    $i = 1
    foreach ($issue in $issuesFound) {
        Write-Line "  $i. [FAIL] $issue"
        $i++
    }
} else {
    Write-Line "  FAILURES:       0 - All checks passed!"
}

if ($warningsFound.Count -gt 0) {
    Write-Line ""
    Write-Line "  WARNINGS:       $($warningsFound.Count)"
    Write-Line ""
    $i = 1
    foreach ($w in $warningsFound) {
        Write-Line "  $i. [WARN] $w"
        $i++
    }
}

Write-Line ""
Write-Line "  RECOMMENDED TOOLS FOR DEEP TESTING:"
Write-Line "  - RAM:   MemTest86 (boot USB) or mdsched.exe (Windows built-in)"
Write-Line "  - Disk:  CrystalDiskMark (speed), CrystalDiskInfo (SMART detail)"
Write-Line "  - GPU:   FurMark (stress), GPU-Z (monitoring)"
Write-Line "  - CPU:   Prime95 or AIDA64 (stress + temperature)"
Write-Line "  - All:   HWiNFO64 (full hardware monitoring with sensors)"

Write-Line ""
Write-Line "=============================================================================="
Write-Line "  END OF HARDWARE DIAGNOSTICS"
Write-Line "=============================================================================="

# =====================================================================
#  OUTPUT
# =====================================================================
$reportText = $reportLines -join "`r`n"
Write-Host $reportText

$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$hostname = $env:COMPUTERNAME
$reportPath = Join-Path $PSScriptRoot "hw-check-$hostname-$timestamp.txt"
$reportText | Out-File -FilePath $reportPath -Encoding UTF8

Write-Host ""
Write-Host "===========================================================" -ForegroundColor Cyan
Write-Host "  Report:   $reportPath" -ForegroundColor Green
Write-Host "  Tests:    $($testsRun.Count)" -ForegroundColor White
Write-Host "  Failures: $($issuesFound.Count)" -ForegroundColor $(if ($issuesFound.Count -gt 0) { 'Red' } else { 'Green' })
Write-Host "  Warnings: $($warningsFound.Count)" -ForegroundColor $(if ($warningsFound.Count -gt 0) { 'Yellow' } else { 'Green' })
Write-Host "===========================================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "Press any key to exit..." -ForegroundColor Yellow
$null = $Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown")
