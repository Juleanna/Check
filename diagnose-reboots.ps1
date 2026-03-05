# diagnose-reboots.ps1
# Comprehensive Windows diagnostics for unexpected reboots & stability issues
# Run: Right-click > "Run with PowerShell" or: powershell -ExecutionPolicy Bypass -File diagnose-reboots.ps1

#Requires -Version 5.1

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

$reportLines = [System.Collections.Generic.List[string]]::new()
$issuesFound = [System.Collections.Generic.List[string]]::new()
$sectionNum = 0

function Write-Section($title) {
    $script:sectionNum++
    $line = "=" * 74
    $reportLines.Add("")
    $reportLines.Add($line)
    $reportLines.Add("  $($script:sectionNum). $title")
    $reportLines.Add($line)
}

function Write-Line($text = "") {
    $reportLines.Add($text)
}

function Write-Issue($text) {
    $reportLines.Add("  [!!!] $text")
    $issuesFound.Add($text)
}

function Write-Warn($text) {
    $reportLines.Add("  [!] $text")
}

function Safe-Block([scriptblock]$block, [string]$errorLabel = "Error") {
    try { & $block } catch { Write-Line "  [$errorLabel] $_" }
}

# =====================================================================
#  HEADER
# =====================================================================
Write-Line "=========================================================================="
Write-Line "       WINDOWS STABILITY DIAGNOSTICS REPORT"
Write-Line "       Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Write-Line "=========================================================================="

# =====================================================================
#  1. SYSTEM INFO
# =====================================================================
Write-Section "SYSTEM INFO"
Safe-Block {
    $cs = Get-CimInstance Win32_ComputerSystem
    $os = Get-CimInstance Win32_OperatingSystem
    $bios = Get-CimInstance Win32_BIOS
    $tz = Get-TimeZone

    Write-Line "  Computer:      $($cs.Manufacturer) $($cs.Model)"
    Write-Line "  Name:          $($cs.Name)"
    Write-Line "  Domain:        $($cs.Domain)"
    Write-Line "  OS:            $($os.Caption) $($os.Version) (Build $($os.BuildNumber))"
    Write-Line "  Architecture:  $($os.OSArchitecture)"
    Write-Line "  Install Date:  $($os.InstallDate.ToString('yyyy-MM-dd'))"
    Write-Line "  RAM:           $([math]::Round($cs.TotalPhysicalMemory / 1GB, 1)) GB"
    Write-Line "  BIOS:          $($bios.SMBIOSBIOSVersion) ($($bios.ReleaseDate.ToString('yyyy-MM-dd')))"
    Write-Line "  Secure Boot:   $(try { if (Confirm-SecureBootUEFI) {'Enabled'} else {'Disabled'} } catch {'N/A'})"
    Write-Line "  TimeZone:      $($tz.DisplayName)"
    Write-Line "  Last Boot:     $($os.LastBootUpTime.ToString('yyyy-MM-dd HH:mm:ss'))"

    $uptime = (Get-Date) - $os.LastBootUpTime
    Write-Line "  Uptime:        $($uptime.Days)d $($uptime.Hours)h $($uptime.Minutes)m"
}

# =====================================================================
#  2. CPU / GPU / MOTHERBOARD
# =====================================================================
Write-Section "CPU / GPU / MOTHERBOARD"
Safe-Block {
    $cpu = Get-CimInstance Win32_Processor
    foreach ($c in $cpu) {
        Write-Line "  CPU:           $($c.Name.Trim())"
        Write-Line "  Cores/Threads: $($c.NumberOfCores) / $($c.NumberOfLogicalProcessors)"
        Write-Line "  Max Clock:     $($c.MaxClockSpeed) MHz"
        Write-Line "  Current Clock: $($c.CurrentClockSpeed) MHz"
        Write-Line "  Load:          $($c.LoadPercentage)%"
        Write-Line "  Voltage:       $($c.CurrentVoltage / 10.0) V"
    }
}
Safe-Block {
    $mb = Get-CimInstance Win32_BaseBoard
    Write-Line "  Motherboard:   $($mb.Manufacturer) $($mb.Product)"
}
Safe-Block {
    $gpu = Get-CimInstance Win32_VideoController
    foreach ($g in $gpu) {
        $driverDate = if ($g.DriverDate) { $g.DriverDate.ToString('yyyy-MM-dd') } else { "?" }
        Write-Line "  GPU:           $($g.Name)"
        Write-Line "    Driver:      $($g.DriverVersion) ($driverDate)"
        Write-Line "    Status:      $($g.Status) | Availability: $($g.Availability)"
        if ($g.AdapterRAM -and $g.AdapterRAM -gt 0) {
            Write-Line "    VRAM:        $([math]::Round($g.AdapterRAM / 1GB, 1)) GB"
        }
    }
}

# =====================================================================
#  3. MEMORY (RAM) DETAILS
# =====================================================================
Write-Section "MEMORY (RAM) DETAILS"
Safe-Block {
    $os = Get-CimInstance Win32_OperatingSystem
    $totalGB = [math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
    $freeGB = [math]::Round($os.FreePhysicalMemory / 1MB, 1)
    $usedGB = $totalGB - $freeGB
    $usedPercent = [math]::Round($usedGB / $totalGB * 100, 1)

    Write-Line "  Physical:  $totalGB GB total | $usedGB GB used ($usedPercent%) | $freeGB GB free"
    if ($usedPercent -gt 90) { Write-Issue "RAM usage above 90% - system may be unstable" }

    $pagefile = Get-CimInstance Win32_PageFileUsage -ErrorAction SilentlyContinue
    if ($pagefile) {
        foreach ($p in $pagefile) {
            $pfUsedPercent = if ($p.AllocatedBaseSize -gt 0) { [math]::Round($p.CurrentUsage / $p.AllocatedBaseSize * 100, 1) } else { 0 }
            Write-Line "  PageFile:  $($p.Name) | Size: $($p.AllocatedBaseSize) MB | Used: $($p.CurrentUsage) MB ($pfUsedPercent%)"
        }
    }

    Write-Line ""
    Write-Line "  --- RAM Modules ---"
    $sticks = Get-CimInstance Win32_PhysicalMemory
    $slot = 1
    foreach ($s in $sticks) {
        $sizeGB = [math]::Round($s.Capacity / 1GB, 1)
        $speed = $s.ConfiguredClockSpeed
        $type = switch ($s.SMBIOSMemoryType) { 26 {"DDR4"} 34 {"DDR5"} 24 {"DDR3"} default {"Type $($s.SMBIOSMemoryType)"} }
        Write-Line "  Slot $slot`: $sizeGB GB $type @ $speed MHz ($($s.Manufacturer.Trim()) $($s.PartNumber.Trim()))"
        $slot++
    }
}

# =====================================================================
#  4. DISK HEALTH & SMART
# =====================================================================
Write-Section "DISK HEALTH & SMART"
Safe-Block {
    $disks = Get-CimInstance Win32_DiskDrive
    foreach ($disk in $disks) {
        Write-Line "  $($disk.Model.Trim())"
        Write-Line "    Size: $([math]::Round($disk.Size / 1GB)) GB | Status: $($disk.Status) | Interface: $($disk.InterfaceType) | Serial: $($disk.SerialNumber.Trim())"
    }

    # Try to get SMART via MSFT_PhysicalDisk
    Write-Line ""
    Write-Line "  --- Storage Reliability (SMART) ---"
    try {
        $physDisks = Get-PhysicalDisk -ErrorAction Stop
        foreach ($pd in $physDisks) {
            $health = $pd.HealthStatus
            $wear = $pd.Wear
            $media = $pd.MediaType
            Write-Line "  $($pd.FriendlyName): Health=$health | Media=$media | Wear=$wear"
            if ($health -ne 'Healthy') { Write-Issue "Disk '$($pd.FriendlyName)' health: $health" }

            try {
                $rel = Get-StorageReliabilityCounter -PhysicalDisk $pd -ErrorAction Stop
                if ($rel) {
                    Write-Line "    Temperature: $($rel.Temperature) C | PowerOn: $($rel.PowerOnHours) hrs | StartStop: $($rel.StartStopCycleCount)"
                    Write-Line "    ReadErrors: $($rel.ReadErrorsTotal) | WriteErrors: $($rel.WriteErrorsTotal) | Wear: $($rel.Wear)"
                    if ($rel.Temperature -and $rel.Temperature -gt 55) { Write-Issue "Disk temperature $($rel.Temperature) C is HIGH" }
                    if ($rel.ReadErrorsTotal -and $rel.ReadErrorsTotal -gt 0) { Write-Warn "Disk has $($rel.ReadErrorsTotal) read errors" }
                    if ($rel.Wear -and $rel.Wear -gt 90) { Write-Issue "SSD wear level $($rel.Wear)% - nearing end of life" }
                }
            } catch {}
        }
    } catch {
        Write-Line "  (Get-PhysicalDisk not available)"
    }

    Write-Line ""
    Write-Line "  --- Volumes ---"
    $vols = Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3"
    foreach ($v in $vols) {
        $freePercent = if ($v.Size -gt 0) { [math]::Round($v.FreeSpace / $v.Size * 100, 1) } else { 0 }
        $freeGB = [math]::Round($v.FreeSpace / 1GB, 1)
        $totalGB = [math]::Round($v.Size / 1GB, 1)
        Write-Line "  $($v.DeviceID) $freeGB GB free / $totalGB GB ($freePercent% free) [$($v.FileSystem)]"
        if ($freePercent -lt 5) { Write-Issue "Drive $($v.DeviceID) critically low on space ($freePercent%)" }
        elseif ($freePercent -lt 10) { Write-Warn "Drive $($v.DeviceID) low on space ($freePercent%)" }
    }
}

# =====================================================================
#  5. UNEXPECTED REBOOTS (Kernel-Power 41)
# =====================================================================
Write-Section "UNEXPECTED REBOOTS (Kernel-Power Event 41)"
Safe-Block {
    $kp41 = Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-Kernel-Power'; Id=41} -MaxEvents 50 -ErrorAction SilentlyContinue

    if ($kp41 -and $kp41.Count -gt 0) {
        Write-Issue "Found $($kp41.Count) unexpected reboot(s)"
        Write-Line ""
        Write-Line "  #   Date                 BugCheck    PowerBtn  Sleep  Reason"
        Write-Line "  --- -------------------- ----------- --------- ------ ------"

        $i = 1
        foreach ($evt in $kp41) {
            $xml = [xml]$evt.ToXml()
            $ns = New-Object Xml.XmlNamespaceManager($xml.NameTable)
            $ns.AddNamespace("e", "http://schemas.microsoft.com/win/2004/08/events/event")

            $bugcheck = $xml.SelectSingleNode("//e:Data[@Name='BugcheckCode']", $ns).'#text'
            $powerBtn = $xml.SelectSingleNode("//e:Data[@Name='PowerButtonTimestamp']", $ns).'#text'
            $sleepInProgress = $xml.SelectSingleNode("//e:Data[@Name='SleepInProgress']", $ns).'#text'

            $bugcheckHex = if ($bugcheck -and $bugcheck -ne '0') { "0x{0:X}" -f [int64]$bugcheck } else { "-" }
            $powerBtnStr = if ($powerBtn -and $powerBtn -ne '0') { "Yes" } else { "No" }
            $sleepStr = if ($sleepInProgress -eq '1') { "Yes" } else { "No" }

            $reason = @()
            if ($sleepInProgress -eq '1') { $reason += "During Sleep" }
            if ($bugcheck -and $bugcheck -ne '0') { $reason += "BSOD" }
            if ($powerBtn -and $powerBtn -ne '0') { $reason += "PowerBtn" }
            if ($reason.Count -eq 0) { $reason += "Power loss / Freeze" }

            Write-Line ("  {0,-3} {1,-20} {2,-11} {3,-9} {4,-6} {5}" -f $i, $evt.TimeCreated.ToString("yyyy-MM-dd HH:mm:ss"), $bugcheckHex, $powerBtnStr, $sleepStr, ($reason -join ", "))
            $i++
        }

        # Time pattern analysis
        Write-Line ""
        Write-Line "  --- Time pattern (hour of day) ---"
        $hours = $kp41 | ForEach-Object { $_.TimeCreated.Hour }
        $grouped = $hours | Group-Object | Sort-Object Count -Descending
        foreach ($g in $grouped) {
            $bar = "#" * $g.Count
            Write-Line ("  {0,2}:00  {1,2}x  {2}" -f $g.Name, $g.Count, $bar)
        }

        # Day of week pattern
        Write-Line ""
        Write-Line "  --- Day of week pattern ---"
        $days = $kp41 | ForEach-Object { $_.TimeCreated.DayOfWeek }
        $dayGrouped = $days | Group-Object | Sort-Object { [int][DayOfWeek]$_.Name }
        foreach ($g in $dayGrouped) {
            $bar = "#" * $g.Count
            Write-Line ("  {0,-9} {1,2}x  {2}" -f $g.Name, $g.Count, $bar)
        }

        # Frequency
        if ($kp41.Count -ge 2) {
            $first = $kp41[-1].TimeCreated
            $last = $kp41[0].TimeCreated
            $span = ($last - $first).TotalDays
            if ($span -gt 0) {
                $freq = [math]::Round($kp41.Count / $span * 7, 1)
                Write-Line ""
                Write-Line "  Period: $($first.ToString('yyyy-MM-dd')) to $($last.ToString('yyyy-MM-dd')) ($([math]::Round($span)) days)"
                Write-Line "  Frequency: ~$freq reboots per week"
            }
        }
    } else {
        Write-Line "  No unexpected reboots found. System appears stable."
    }
}

# =====================================================================
#  6. BSOD / BLUE SCREEN ERRORS
# =====================================================================
Write-Section "BSOD / BLUE SCREEN ERRORS"
Safe-Block {
    $bsod = Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-WER-SystemErrorReporting'} -MaxEvents 20 -ErrorAction SilentlyContinue

    if ($bsod -and $bsod.Count -gt 0) {
        Write-Issue "Found $($bsod.Count) BSOD event(s)"
        Write-Line ""
        foreach ($evt in $bsod) {
            Write-Line "  Date:      $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss'))"
            if ($evt.Message -match '0x([0-9A-Fa-f]+)') {
                $code = "0x$($Matches[1])"
                Write-Line "  BugCheck:  $code"
                # Common BSOD code explanation
                $explain = switch ($code) {
                    "0x0000009F" { "DRIVER_POWER_STATE_FAILURE - driver failed power transition" }
                    "0x00000050" { "PAGE_FAULT_IN_NONPAGED_AREA - bad RAM or driver" }
                    "0x0000001E" { "KMODE_EXCEPTION_NOT_HANDLED - driver/hardware fault" }
                    "0x0000007E" { "SYSTEM_THREAD_EXCEPTION_NOT_HANDLED - driver crash" }
                    "0x0000000A" { "IRQL_NOT_LESS_OR_EQUAL - driver accessing wrong memory" }
                    "0x00000124" { "WHEA_UNCORRECTABLE_ERROR - hardware failure (CPU/RAM/disk)" }
                    "0x0000003B" { "SYSTEM_SERVICE_EXCEPTION - driver or system fault" }
                    "0x000000EF" { "CRITICAL_PROCESS_DIED - critical system process crashed" }
                    "0x000000D1" { "DRIVER_IRQL_NOT_LESS_OR_EQUAL - driver bug" }
                    "0x00000019" { "BAD_POOL_HEADER - corrupt memory allocation (driver or RAM)" }
                    "0x000000C5" { "DRIVER_CORRUPTED_EXPOOL - driver corrupted system memory" }
                    "0x0000007F" { "UNEXPECTED_KERNEL_MODE_TRAP - hardware or overheating" }
                    "0x000000F4" { "CRITICAL_OBJECT_TERMINATION - critical process/thread terminated" }
                    "0x00000116" { "VIDEO_TDR_FAILURE - GPU driver stopped responding" }
                    default { "" }
                }
                if ($explain) { Write-Line "  Meaning:   $explain" }
            }
            if ($evt.Message -match 'Minidump\\(.+?\.dmp)') {
                Write-Line "  Dump:      C:\Windows\Minidump\$($Matches[1])"
            }
            Write-Line ""
        }
    } else {
        Write-Line "  No BSOD events found."
    }
}

# Minidump files
Write-Line "  --- Minidump files ---"
Safe-Block {
    $dumps = Get-ChildItem "C:\Windows\Minidump" -ErrorAction Stop | Sort-Object LastWriteTime -Descending | Select-Object -First 15
    if ($dumps) {
        foreach ($d in $dumps) {
            Write-Line "  $($d.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))  $($d.Name)  ($([math]::Round($d.Length/1KB)) KB)"
        }
    } else {
        Write-Line "  No minidump files found."
    }
} "No access to Minidump folder"

# =====================================================================
#  7. WHEA HARDWARE ERRORS
# =====================================================================
Write-Section "WHEA HARDWARE ERRORS"
Safe-Block {
    $whea = Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-WHEA-Logger'} -MaxEvents 30 -ErrorAction SilentlyContinue

    if ($whea -and $whea.Count -gt 0) {
        Write-Issue "Found $($whea.Count) WHEA hardware error(s)"
        Write-Line ""
        $grouped = $whea | Group-Object Id | Sort-Object Count -Descending
        Write-Line "  EventID  Count  Description"
        Write-Line "  -------  -----  -----------"
        foreach ($g in $grouped) {
            $sample = ($g.Group[0].Message -split "`n")[0].Trim()
            if ($sample.Length -gt 70) { $sample = $sample.Substring(0, 70) + "..." }
            Write-Line ("  {0,-7}  {1,-5}  {2}" -f $g.Name, $g.Count, $sample)
        }

        Write-Line ""
        Write-Line "  --- Last 10 WHEA events ---"
        foreach ($evt in ($whea | Select-Object -First 10)) {
            $msg = ($evt.Message -split "`n")[0].Trim()
            if ($msg.Length -gt 80) { $msg = $msg.Substring(0, 80) + "..." }
            Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss'))  #$($evt.Id)  $msg"
        }
    } else {
        Write-Line "  No WHEA hardware errors found."
    }
}

# =====================================================================
#  8. CRITICAL SYSTEM EVENTS
# =====================================================================
Write-Section "CRITICAL SYSTEM EVENTS (Level = Critical)"
Safe-Block {
    $critical = Get-WinEvent -FilterHashtable @{LogName='System'; Level=1} -MaxEvents 30 -ErrorAction SilentlyContinue

    if ($critical -and $critical.Count -gt 0) {
        $other = $critical | Where-Object { -not ($_.ProviderName -eq 'Microsoft-Windows-Kernel-Power' -and $_.Id -eq 41) }
        if ($other -and @($other).Count -gt 0) {
            Write-Line "  Found $(@($other).Count) critical event(s) (excluding KP41):"
            Write-Line ""
            foreach ($evt in $other) {
                Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss'))  [$($evt.ProviderName)] Event $($evt.Id)"
                $msg = ($evt.Message -split "`n")[0].Trim()
                if ($msg.Length -gt 100) { $msg = $msg.Substring(0, 100) + "..." }
                Write-Line "    $msg"
            }
        } else {
            Write-Line "  All critical events are Kernel-Power 41 (shown above)."
        }
    } else {
        Write-Line "  No critical events found."
    }
}

# =====================================================================
#  9. SYSTEM ERRORS (last 30 days)
# =====================================================================
Write-Section "SYSTEM ERRORS (last 30 days)"
Safe-Block {
    $since = (Get-Date).AddDays(-30)
    $errors = Get-WinEvent -FilterHashtable @{LogName='System'; Level=2; StartTime=$since} -MaxEvents 200 -ErrorAction SilentlyContinue

    if ($errors -and $errors.Count -gt 0) {
        $grouped = $errors | Group-Object ProviderName | Sort-Object Count -Descending | Select-Object -First 15

        Write-Line "  Top error sources:"
        Write-Line ""
        Write-Line "  Count  Source"
        Write-Line "  -----  ------"
        foreach ($g in $grouped) {
            Write-Line ("  {0,-5}  {1}" -f $g.Count, $g.Name)
        }

        Write-Line ""
        Write-Line "  --- Last 20 unique errors ---"
        $shown = @{}
        $count = 0
        foreach ($evt in $errors) {
            $key = "$($evt.ProviderName)-$($evt.Id)"
            if (-not $shown.ContainsKey($key)) {
                $shown[$key] = $true
                $msg = ($evt.Message -split "`n")[0].Trim()
                if ($msg.Length -gt 85) { $msg = $msg.Substring(0, 85) + "..." }
                Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm'))  [$($evt.ProviderName)] #$($evt.Id)"
                Write-Line "    $msg"
                $count++
                if ($count -ge 20) { break }
            }
        }
    } else {
        Write-Line "  No system errors in last 30 days."
    }
}

# =====================================================================
# 10. APPLICATION CRASHES (last 30 days)
# =====================================================================
Write-Section "APPLICATION CRASHES (last 30 days)"
Safe-Block {
    $since = (Get-Date).AddDays(-30)
    $crashes = Get-WinEvent -FilterHashtable @{LogName='Application'; ProviderName='Windows Error Reporting'; StartTime=$since} -MaxEvents 100 -ErrorAction SilentlyContinue

    if ($crashes -and $crashes.Count -gt 0) {
        $apps = @{}
        $details = @{}
        foreach ($evt in $crashes) {
            if ($evt.Message -match 'P1:\s*(\S+)') {
                $app = $Matches[1]
                if (-not $apps.ContainsKey($app)) { $apps[$app] = 0; $details[$app] = @() }
                $apps[$app]++
                if ($details[$app].Count -lt 3) {
                    $faultModule = if ($evt.Message -match 'P4:\s*(\S+)') { $Matches[1] } else { "?" }
                    $details[$app] += "$($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm')) (module: $faultModule)"
                }
            }
        }

        if ($apps.Count -gt 0) {
            Write-Line "  Crashing applications:"
            Write-Line ""
            foreach ($a in $apps.GetEnumerator() | Sort-Object Value -Descending) {
                Write-Line "  $($a.Key) - $($a.Value) crash(es)"
                foreach ($d in $details[$a.Key]) {
                    Write-Line "    $d"
                }
            }
        }
    } else {
        Write-Line "  No application crashes in last 30 days."
    }
}

# =====================================================================
# 11. APPLICATION HANGS (last 30 days)
# =====================================================================
Write-Section "APPLICATION HANGS (Not Responding)"
Safe-Block {
    $since = (Get-Date).AddDays(-30)
    $hangs = Get-WinEvent -FilterHashtable @{LogName='Application'; ProviderName='Application Hang'; StartTime=$since} -MaxEvents 50 -ErrorAction SilentlyContinue

    if ($hangs -and $hangs.Count -gt 0) {
        Write-Line "  Found $($hangs.Count) application hang(s):"
        Write-Line ""
        $hangApps = @{}
        foreach ($evt in $hangs) {
            if ($evt.Message -match '(\S+\.exe)') {
                $app = $Matches[1]
                if (-not $hangApps.ContainsKey($app)) { $hangApps[$app] = 0 }
                $hangApps[$app]++
            }
        }
        foreach ($a in $hangApps.GetEnumerator() | Sort-Object Value -Descending) {
            Write-Line "  $($a.Key) - $($a.Value) hang(s)"
        }
    } else {
        Write-Line "  No application hangs found."
    }
}

# =====================================================================
# 12. THERMAL / POWER EVENTS
# =====================================================================
Write-Section "THERMAL / POWER / THROTTLING EVENTS"
Safe-Block {
    $thermal = Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-Kernel-Processor-Power'} -MaxEvents 10 -ErrorAction SilentlyContinue
    if ($thermal) {
        Write-Line "  Kernel-Processor-Power events:"
        foreach ($evt in $thermal) {
            $msg = ($evt.Message -split "`n")[0].Trim()
            if ($msg.Length -gt 90) { $msg = $msg.Substring(0, 90) + "..." }
            Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss'))  #$($evt.Id)  $msg"
        }
    } else {
        Write-Line "  No processor power events."
    }
}
Write-Line ""
Safe-Block {
    # Thermal zone (ACPI thermal events)
    $thermalZone = Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-Kernel-Acpi'} -MaxEvents 10 -ErrorAction SilentlyContinue
    if ($thermalZone) {
        Write-Line "  ACPI events:"
        foreach ($evt in $thermalZone) {
            $msg = ($evt.Message -split "`n")[0].Trim()
            if ($msg.Length -gt 90) { $msg = $msg.Substring(0, 90) + "..." }
            Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss'))  #$($evt.Id)  $msg"
        }
    } else {
        Write-Line "  No ACPI thermal events."
    }
}
Write-Line ""

# CPU temperature via WMI (if supported)
Safe-Block {
    $temp = Get-CimInstance -Namespace "root/WMI" -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction Stop
    if ($temp) {
        Write-Line "  --- Current thermal zones ---"
        foreach ($t in $temp) {
            $celsius = [math]::Round(($t.CurrentTemperature - 2732) / 10.0, 1)
            Write-Line "  $($t.InstanceName): $celsius C"
            if ($celsius -gt 85) { Write-Issue "Thermal zone $($t.InstanceName) at $celsius C - OVERHEATING" }
            elseif ($celsius -gt 75) { Write-Warn "Thermal zone at $celsius C - warm" }
        }
    }
} "Cannot read thermal sensors (normal for non-admin)"

# =====================================================================
# 13. BATTERY HEALTH (laptops)
# =====================================================================
Write-Section "BATTERY HEALTH"
Safe-Block {
    $batteries = Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue
    if ($batteries -and @($batteries).Count -gt 0) {
        foreach ($bat in $batteries) {
            Write-Line "  Name:            $($bat.Name)"
            Write-Line "  Status:          $($bat.Status)"
            Write-Line "  Charge:          $($bat.EstimatedChargeRemaining)%"
            $statusText = switch ($bat.BatteryStatus) {
                1 { "Discharging" } 2 { "AC Connected" } 3 { "Fully Charged" }
                4 { "Low" } 5 { "Critical" } default { "Status $($bat.BatteryStatus)" }
            }
            Write-Line "  Power Status:    $statusText"
            if ($bat.BatteryStatus -eq 5) { Write-Issue "Battery is CRITICAL" }
        }

        # Try to generate battery report
        Write-Line ""
        try {
            $battReportPath = Join-Path $env:TEMP "battery-report.xml"
            $null = & powercfg /batteryreport /xml /output $battReportPath 2>&1
            if (Test-Path $battReportPath) {
                [xml]$battXml = Get-Content $battReportPath
                $designCap = $battXml.BatteryReport.Batteries.Battery.DesignCapacity
                $fullCap = $battXml.BatteryReport.Batteries.Battery.FullChargeCapacity
                if ($designCap -and $fullCap -and [int]$designCap -gt 0) {
                    $healthPercent = [math]::Round([int]$fullCap / [int]$designCap * 100, 1)
                    Write-Line "  Design Capacity: $designCap mWh"
                    Write-Line "  Full Charge:     $fullCap mWh"
                    Write-Line "  Battery Health:  $healthPercent%"
                    if ($healthPercent -lt 50) { Write-Issue "Battery health $healthPercent% - battery is degraded" }
                    elseif ($healthPercent -lt 70) { Write-Warn "Battery health $healthPercent% - noticeable wear" }
                }
                Remove-Item $battReportPath -Force -ErrorAction SilentlyContinue
            }
        } catch {
            Write-Line "  (Could not generate battery report)"
        }
    } else {
        Write-Line "  No battery detected (desktop PC)."
    }
}

# =====================================================================
# 14. POWER PLAN SETTINGS
# =====================================================================
Write-Section "POWER PLAN SETTINGS"
Safe-Block {
    $activePlan = powercfg /getactivescheme 2>&1
    Write-Line "  $activePlan"
    Write-Line ""

    # Key power settings
    Write-Line "  --- Sleep / Hibernate ---"
    $sleepTimeout = powercfg /query SCHEME_CURRENT SUB_SLEEP STANDBYIDLE 2>&1
    $hibernateTimeout = powercfg /query SCHEME_CURRENT SUB_SLEEP HIBERNATEIDLE 2>&1

    foreach ($line in $sleepTimeout) {
        if ($line -match 'Current.*Index:\s*0x([0-9a-fA-F]+)') {
            $seconds = [convert]::ToInt32($Matches[1], 16)
            $minutes = [math]::Round($seconds / 60)
            Write-Line "  Sleep timeout: $minutes min ($seconds sec)"
        }
    }
    foreach ($line in $hibernateTimeout) {
        if ($line -match 'Current.*Index:\s*0x([0-9a-fA-F]+)') {
            $seconds = [convert]::ToInt32($Matches[1], 16)
            $minutes = [math]::Round($seconds / 60)
            Write-Line "  Hibernate timeout: $minutes min ($seconds sec)"
        }
    }

    # Fast startup
    Write-Line ""
    try {
        $fastBoot = Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power" -Name HiberbootEnabled -ErrorAction Stop
        $fbStatus = if ($fastBoot.HiberbootEnabled -eq 1) { "Enabled" } else { "Disabled" }
        Write-Line "  Fast Startup: $fbStatus"
    } catch {
        Write-Line "  Fast Startup: (cannot determine)"
    }

    # Wake timers
    Write-Line ""
    Write-Line "  --- Wake Sources (last 10) ---"
    $wakeSources = powercfg /waketimers 2>&1
    foreach ($line in $wakeSources) {
        if ($line.Trim()) { Write-Line "  $($line.Trim())" }
    }

    Write-Line ""
    $lastWake = powercfg /lastwake 2>&1
    foreach ($line in $lastWake) {
        if ($line.Trim()) { Write-Line "  $($line.Trim())" }
    }
}

# =====================================================================
# 15. SLEEP / WAKE HISTORY
# =====================================================================
Write-Section "SLEEP / WAKE HISTORY (last 20 events)"
Safe-Block {
    $sleepWake = Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-Kernel-Power'; Id=@(42,107,506,507)} -MaxEvents 40 -ErrorAction SilentlyContinue

    if ($sleepWake) {
        Write-Line "  Event  Date                 Action"
        Write-Line "  -----  -------------------- ------"
        $count = 0
        foreach ($evt in $sleepWake) {
            $action = switch ($evt.Id) {
                42  { "SLEEP entered" }
                107 { "WAKE resumed" }
                506 { "Connected Standby ENTER" }
                507 { "Connected Standby EXIT" }
            }
            $detail = ""
            if ($evt.Id -eq 42 -and $evt.Message -match 'Sleep Reason:\s*(.+)') { $detail = " ($($Matches[1].Trim()))" }
            if ($evt.Id -eq 507 -and $evt.Message -match 'Reason:\s*(.+)') { $detail = " ($($Matches[1].Trim()))" }

            Write-Line ("  {0,-5}  {1,-20} {2}{3}" -f $evt.Id, $evt.TimeCreated.ToString("yyyy-MM-dd HH:mm:ss"), $action, $detail)
            $count++
            if ($count -ge 20) { break }
        }
    } else {
        Write-Line "  No sleep/wake events found."
    }
}

# =====================================================================
# 16. DRIVER ISSUES
# =====================================================================
Write-Section "DRIVER ISSUES"
Safe-Block {
    # Event 219 = driver load failure
    $since = (Get-Date).AddDays(-90)
    $driverEvents = Get-WinEvent -FilterHashtable @{LogName='System'; Id=@(219); StartTime=$since} -MaxEvents 30 -ErrorAction SilentlyContinue

    if ($driverEvents -and $driverEvents.Count -gt 0) {
        Write-Warn "Found driver load failures (Event 219)"
        $shown = @{}
        foreach ($evt in $driverEvents) {
            $msg = ($evt.Message -split "`n")[0].Trim()
            if (-not $shown.ContainsKey($msg)) { $shown[$msg] = 0 }
            $shown[$msg]++
        }
        foreach ($s in $shown.GetEnumerator() | Sort-Object Value -Descending) {
            Write-Line "  [$($s.Value)x] $($s.Key)"
        }
    } else {
        Write-Line "  No driver load failures (Event 219)."
    }

    Write-Line ""
    Write-Line "  --- Problem Devices ---"
    try {
        $problemDevices = Get-PnpDevice -Status ERROR, DEGRADED, UNKNOWN -ErrorAction Stop
        if ($problemDevices) {
            Write-Warn "Found devices with problems:"
            foreach ($dev in $problemDevices) {
                Write-Line "  [$($dev.Status)] $($dev.FriendlyName) ($($dev.InstanceId))"
            }
        } else {
            Write-Line "  All devices are working properly."
        }
    } catch {
        # Fallback for older Windows
        $devErr = Get-CimInstance Win32_PnPEntity | Where-Object { $_.ConfigManagerErrorCode -ne 0 } | Select-Object -First 20
        if ($devErr) {
            Write-Warn "Found devices with errors:"
            foreach ($d in $devErr) {
                Write-Line "  [Error $($d.ConfigManagerErrorCode)] $($d.Name)"
            }
        } else {
            Write-Line "  All devices appear OK."
        }
    }

    Write-Line ""
    Write-Line "  --- Recently installed/updated drivers ---"
    try {
        $drivers = Get-CimInstance Win32_PnPSignedDriver | Where-Object { $_.DriverDate } |
            Sort-Object DriverDate -Descending | Select-Object -First 10
        foreach ($drv in $drivers) {
            $dDate = $drv.DriverDate.ToString('yyyy-MM-dd')
            Write-Line "  $dDate  $($drv.DeviceName) (v$($drv.DriverVersion))"
        }
    } catch {
        Write-Line "  (Cannot enumerate signed drivers)"
    }
}

# =====================================================================
# 17. NETWORK ADAPTERS
# =====================================================================
Write-Section "NETWORK ADAPTERS"
Safe-Block {
    $adapters = Get-CimInstance Win32_NetworkAdapter | Where-Object { $_.PhysicalAdapter -eq $true }
    foreach ($a in $adapters) {
        $status = if ($a.NetConnectionStatus -eq 2) { "Connected" } elseif ($a.NetConnectionStatus -eq 7) { "Disconnected" } else { "Status $($a.NetConnectionStatus)" }
        Write-Line "  $($a.Name)"
        Write-Line "    MAC: $($a.MACAddress) | Speed: $([math]::Round($a.Speed / 1e6))Mbps | $status"
    }

    Write-Line ""
    Write-Line "  --- Network Errors (last 30 days) ---"
    $since = (Get-Date).AddDays(-30)
    $netErrors = Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-NDIS'; Level=2; StartTime=$since} -MaxEvents 10 -ErrorAction SilentlyContinue
    if ($netErrors) {
        foreach ($evt in $netErrors) {
            $msg = ($evt.Message -split "`n")[0].Trim()
            if ($msg.Length -gt 80) { $msg = $msg.Substring(0, 80) + "..." }
            Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm'))  $msg"
        }
    } else {
        Write-Line "  No NDIS errors found."
    }
}

# =====================================================================
# 18. WINDOWS UPDATES
# =====================================================================
Write-Section "WINDOWS UPDATES (last 20)"
Safe-Block {
    $session = New-Object -ComObject Microsoft.Update.Session
    $searcher = $session.CreateUpdateSearcher()
    $count = $searcher.GetTotalHistoryCount()
    $history = $searcher.QueryHistory(0, [math]::Min($count, 20))

    $failedCount = 0
    if ($history.Count -gt 0) {
        foreach ($h in $history) {
            $status = switch ($h.ResultCode) { 0 { "..." } 1 { "RUN" } 2 { "OK " } 3 { "OK!" } 4 { "FAIL" } 5 { "STOP" } default { "?" } }
            if ($h.ResultCode -eq 4) { $failedCount++ }
            $date = if ($h.Date) { $h.Date.ToString("yyyy-MM-dd") } else { "?" }
            $title = $h.Title
            if ($title.Length -gt 65) { $title = $title.Substring(0, 65) + "..." }
            Write-Line "  [$status] $date  $title"
        }
        if ($failedCount -gt 0) { Write-Warn "$failedCount update(s) FAILED" }
    } else {
        Write-Line "  No update history."
    }
}

# Pending reboot
Write-Line ""
Write-Line "  --- Pending Reboot Check ---"
Safe-Block {
    $pendingReboot = $false
    $reasons = @()

    if (Test-Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired") {
        $pendingReboot = $true; $reasons += "Windows Update"
    }
    if (Test-Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending") {
        $pendingReboot = $true; $reasons += "Component Servicing"
    }
    try {
        $pfro = Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager" -Name PendingFileRenameOperations -ErrorAction Stop
        if ($pfro.PendingFileRenameOperations) { $pendingReboot = $true; $reasons += "PendingFileRename" }
    } catch {}

    if ($pendingReboot) {
        Write-Warn "REBOOT PENDING: $($reasons -join ', ')"
    } else {
        Write-Line "  No pending reboot detected."
    }
}

# =====================================================================
# 19. STARTUP PROGRAMS
# =====================================================================
Write-Section "STARTUP PROGRAMS"
Safe-Block {
    Write-Line "  --- Registry Run (HKLM) ---"
    $run = Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run" -ErrorAction SilentlyContinue
    if ($run) {
        $run.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' } | ForEach-Object {
            $val = $_.Value; if ($val.Length -gt 80) { $val = $val.Substring(0, 80) + "..." }
            Write-Line "  $($_.Name): $val"
        }
    }

    Write-Line ""
    Write-Line "  --- Registry Run (HKCU) ---"
    $runUser = Get-ItemProperty "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run" -ErrorAction SilentlyContinue
    if ($runUser) {
        $runUser.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' } | ForEach-Object {
            $val = $_.Value; if ($val.Length -gt 80) { $val = $val.Substring(0, 80) + "..." }
            Write-Line "  $($_.Name): $val"
        }
    }

    Write-Line ""
    Write-Line "  --- Startup Folder ---"
    $startupPath = [Environment]::GetFolderPath('Startup')
    $startupItems = Get-ChildItem $startupPath -ErrorAction SilentlyContinue
    if ($startupItems) {
        foreach ($item in $startupItems) {
            Write-Line "  $($item.Name)"
        }
    } else {
        Write-Line "  (empty)"
    }
}

# =====================================================================
# 20. SERVICES (failed/stopped important)
# =====================================================================
Write-Section "FAILED / STOPPED CRITICAL SERVICES"
Safe-Block {
    $criticalServices = @(
        'wuauserv',     # Windows Update
        'WinDefend',    # Defender
        'BITS',         # Background Intelligent Transfer
        'EventLog',     # Event Log
        'Schedule',     # Task Scheduler
        'Winmgmt',      # WMI
        'CryptSvc',     # Cryptographic Services
        'Dhcp',          # DHCP Client
        'Dnscache',      # DNS Client
        'LanmanWorkstation', # Workstation
        'PlugPlay',      # Plug and Play
        'Power',         # Power
        'SamSs',         # Security Accounts Manager
        'Spooler',       # Print Spooler
        'W32Time',       # Windows Time
        'WlanSvc'        # WLAN AutoConfig
    )

    Write-Line "  Service                Status     StartType"
    Write-Line "  ---------------------- ---------- ----------"
    foreach ($svcName in $criticalServices) {
        $svc = Get-Service $svcName -ErrorAction SilentlyContinue
        if ($svc) {
            $warn = ""
            if ($svc.Status -ne 'Running' -and $svc.StartType -ne 'Disabled') { $warn = " [!]" }
            Write-Line ("  {0,-22} {1,-10} {2}{3}" -f $svc.DisplayName.Substring(0, [math]::Min(22, $svc.DisplayName.Length)), $svc.Status, $svc.StartType, $warn)
        }
    }

    # Recently failed services (Event 7034 = crash, 7031 = terminated unexpectedly)
    Write-Line ""
    Write-Line "  --- Service crashes (Event 7034/7031, last 30 days) ---"
    $since = (Get-Date).AddDays(-30)
    $svcCrash = Get-WinEvent -FilterHashtable @{LogName='System'; Id=@(7034,7031); StartTime=$since} -MaxEvents 20 -ErrorAction SilentlyContinue
    if ($svcCrash) {
        foreach ($evt in $svcCrash) {
            $msg = ($evt.Message -split "`n")[0].Trim()
            if ($msg.Length -gt 80) { $msg = $msg.Substring(0, 80) + "..." }
            Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm'))  $msg"
        }
    } else {
        Write-Line "  No service crashes found."
    }
}

# =====================================================================
# 21. SCHEDULED TASKS (reboot related)
# =====================================================================
Write-Section "SCHEDULED TASKS (reboot-related)"
Safe-Block {
    $tasks = Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object {
        $_.TaskName -match 'reboot|restart|shutdown|UpdateOrchestrator' -or
        $_.TaskPath -match 'UpdateOrchestrator|WindowsUpdate'
    }

    if ($tasks) {
        foreach ($t in $tasks) {
            $info = Get-ScheduledTaskInfo $t -ErrorAction SilentlyContinue
            $lastRun = if ($info -and $info.LastRunTime) { $info.LastRunTime.ToString('yyyy-MM-dd HH:mm') } else { "Never" }
            Write-Line "  [$($t.State)] $($t.TaskPath)$($t.TaskName)"
            Write-Line "    Last run: $lastRun"
        }
    } else {
        Write-Line "  No reboot-related tasks found."
    }
}

# =====================================================================
# 22. ANTIVIRUS STATUS
# =====================================================================
Write-Section "ANTIVIRUS STATUS"
Safe-Block {
    try {
        $av = Get-CimInstance -Namespace "root/SecurityCenter2" -ClassName AntivirusProduct -ErrorAction Stop
        foreach ($a in $av) {
            $stateHex = '{0:X6}' -f $a.productState
            $enabled = if ($stateHex.Substring(2,2) -in @('10','11')) { "Enabled" } else { "Disabled" }
            $upToDate = if ($stateHex.Substring(4,2) -eq '00') { "Up-to-date" } else { "Outdated" }
            Write-Line "  $($a.displayName)"
            Write-Line "    Status: $enabled | Definitions: $upToDate"
            if ($upToDate -eq 'Outdated') { Write-Warn "Antivirus definitions outdated: $($a.displayName)" }
        }
    } catch {
        Write-Line "  (SecurityCenter2 not available - server OS?)"

        # Fallback: check Defender
        try {
            $defStatus = Get-MpComputerStatus -ErrorAction Stop
            Write-Line "  Windows Defender:"
            Write-Line "    Real-time Protection: $($defStatus.RealTimeProtectionEnabled)"
            Write-Line "    Definitions: $($defStatus.AntivirusSignatureLastUpdated.ToString('yyyy-MM-dd HH:mm'))"
            Write-Line "    Last Scan: $($defStatus.QuickScanStartTime.ToString('yyyy-MM-dd HH:mm'))"
        } catch {
            Write-Line "  Cannot determine antivirus status."
        }
    }
}

# =====================================================================
# 23. RECENTLY INSTALLED SOFTWARE
# =====================================================================
Write-Section "RECENTLY INSTALLED SOFTWARE (last 30 days)"
Safe-Block {
    $since = (Get-Date).AddDays(-30)

    $software = Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
                                 "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*" -ErrorAction SilentlyContinue |
        Where-Object { $_.InstallDate -and $_.DisplayName } |
        ForEach-Object {
            try {
                $installDate = [datetime]::ParseExact($_.InstallDate, 'yyyyMMdd', $null)
                if ($installDate -ge $since) {
                    [PSCustomObject]@{ Name = $_.DisplayName; Version = $_.DisplayVersion; Date = $installDate }
                }
            } catch {}
        } | Sort-Object Date -Descending

    if ($software) {
        foreach ($s in $software) {
            Write-Line "  $($s.Date.ToString('yyyy-MM-dd'))  $($s.Name) v$($s.Version)"
        }
    } else {
        Write-Line "  No recently installed software found."
    }
}

# =====================================================================
# 24. SYSTEM FILE INTEGRITY
# =====================================================================
Write-Section "SYSTEM FILE INTEGRITY (SFC log)"
Safe-Block {
    $sfcLog = "$env:windir\Logs\CBS\CBS.log"
    if (Test-Path $sfcLog) {
        $lastLines = Get-Content $sfcLog -Tail 200 -ErrorAction SilentlyContinue
        $corrupt = $lastLines | Where-Object { $_ -match 'corrupt|cannot repair|Hashes for component' }
        if ($corrupt) {
            Write-Warn "Potential integrity issues found in CBS.log:"
            $corrupt | Select-Object -Last 10 | ForEach-Object {
                $line = $_.Trim()
                if ($line.Length -gt 100) { $line = $line.Substring(0, 100) + "..." }
                Write-Line "  $line"
            }
        } else {
            Write-Line "  No corruption indicators in recent CBS.log."
        }
    } else {
        Write-Line "  CBS.log not found."
    }

    Write-Line ""
    Write-Line "  Tip: Run 'sfc /scannow' and 'DISM /Online /Cleanup-Image /RestoreHealth' for full check."
}

# =====================================================================
# 25. RELIABILITY HISTORY (Win32_ReliabilityRecords)
# =====================================================================
Write-Section "RELIABILITY HISTORY (last 20 events)"
Safe-Block {
    $rel = Get-CimInstance Win32_ReliabilityRecords -ErrorAction Stop |
        Sort-Object TimeGenerated -Descending | Select-Object -First 20

    if ($rel) {
        foreach ($r in $rel) {
            $time = $r.TimeGenerated.ToString('yyyy-MM-dd HH:mm')
            $source = $r.SourceName
            $msg = $r.Message
            if ($msg.Length -gt 80) { $msg = $msg.Substring(0, 80) + "..." }
            Write-Line "  $time  [$source]"
            Write-Line "    $msg"
        }
    } else {
        Write-Line "  No reliability records found."
    }
}

# =====================================================================
# 26. USB DEVICE ERRORS
# =====================================================================
Write-Section "USB DEVICE ERRORS (last 30 days)"
Safe-Block {
    $since = (Get-Date).AddDays(-30)
    $usbErrors = Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName=@('Microsoft-Windows-USB-USBHUB3-Diagnostics','Microsoft-Windows-USB-USBXHCI','USBHUB3'); Level=@(1,2,3); StartTime=$since} -MaxEvents 20 -ErrorAction SilentlyContinue

    if ($usbErrors -and $usbErrors.Count -gt 0) {
        Write-Warn "Found $($usbErrors.Count) USB error(s)"
        $grouped = $usbErrors | Group-Object ProviderName | Sort-Object Count -Descending
        foreach ($g in $grouped) {
            Write-Line "  $($g.Name): $($g.Count) error(s)"
        }
    } else {
        Write-Line "  No USB errors found."
    }
}

# =====================================================================
# 27. EVENT LOG HEALTH
# =====================================================================
Write-Section "EVENT LOG HEALTH"
Safe-Block {
    $logs = @('System', 'Application', 'Security')
    Write-Line "  Log           Size (MB)  Max (MB)  Records   Full?"
    Write-Line "  ------------- --------   -------   --------  -----"
    foreach ($logName in $logs) {
        $log = Get-WinEvent -ListLog $logName -ErrorAction SilentlyContinue
        if ($log) {
            $sizeMB = [math]::Round($log.FileSize / 1MB, 1)
            $maxMB = [math]::Round($log.MaximumSizeInBytes / 1MB, 1)
            $full = if ($log.IsLogFull) { "YES [!]" } else { "No" }
            $records = $log.RecordCount
            Write-Line ("  {0,-13} {1,6}     {2,6}    {3,8}  {4}" -f $logName, $sizeMB, $maxMB, $records, $full)
            if ($log.IsLogFull) { Write-Warn "$logName event log is FULL - events may be lost" }
        }
    }
}

# =====================================================================
# 28. BOOT PERFORMANCE
# =====================================================================
Write-Section "BOOT PERFORMANCE"
Safe-Block {
    $bootEvents = Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-Diagnostics-Performance/Operational'; Id=100} -MaxEvents 5 -ErrorAction SilentlyContinue
    if ($bootEvents) {
        Write-Line "  Last boot times:"
        Write-Line ""
        foreach ($evt in $bootEvents) {
            $xml = [xml]$evt.ToXml()
            $ns = New-Object Xml.XmlNamespaceManager($xml.NameTable)
            $ns.AddNamespace("e", "http://schemas.microsoft.com/win/2004/08/events/event")

            $bootTime = $xml.SelectSingleNode("//e:Data[@Name='BootTime']", $ns).'#text'
            $mainPath = $xml.SelectSingleNode("//e:Data[@Name='MainPathBootTime']", $ns).'#text'

            if ($bootTime) {
                $bootSec = [math]::Round([int64]$bootTime / 1000, 1)
                $mainSec = if ($mainPath) { [math]::Round([int64]$mainPath / 1000, 1) } else { "?" }
                $warn = if ($bootSec -gt 120) { " [SLOW]" } else { "" }
                Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm'))  Total: ${bootSec}s | Main: ${mainSec}s$warn"
            }
        }
    } else {
        Write-Line "  Boot performance data not available."
    }

    Write-Line ""
    Write-Line "  --- Shutdown events ---"
    $shutdowns = Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='User32'; Id=1074} -MaxEvents 10 -ErrorAction SilentlyContinue
    if ($shutdowns) {
        foreach ($evt in $shutdowns) {
            $msg = ($evt.Message -split "`n")[0].Trim()
            if ($msg.Length -gt 90) { $msg = $msg.Substring(0, 90) + "..." }
            Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm'))  $msg"
        }
    } else {
        Write-Line "  No shutdown events found."
    }
}

# =====================================================================
# 29. TOP PROCESSES (current snapshot)
# =====================================================================
Write-Section "TOP PROCESSES BY MEMORY (current)"
Safe-Block {
    $procs = Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 15
    Write-Line "  PID     Memory (MB)  CPU(s)  Process"
    Write-Line "  ------  ----------   ------  -------"
    foreach ($p in $procs) {
        $memMB = [math]::Round($p.WorkingSet64 / 1MB, 0)
        $cpuSec = [math]::Round($p.CPU, 1)
        Write-Line ("  {0,-6}  {1,8}     {2,6}  {3}" -f $p.Id, $memMB, $cpuSec, $p.ProcessName)
    }
}

# =====================================================================
# 30. SECURITY - FAILED LOGINS & SUSPICIOUS EVENTS
# =====================================================================
Write-Section "SECURITY - FAILED LOGINS & SUSPICIOUS EVENTS"
Safe-Block {
    # Failed logins (Event 4625)
    $since = (Get-Date).AddDays(-30)
    $failedLogins = Get-WinEvent -FilterHashtable @{LogName='Security'; Id=4625; StartTime=$since} -MaxEvents 50 -ErrorAction SilentlyContinue

    if ($failedLogins -and $failedLogins.Count -gt 0) {
        Write-Warn "Found $($failedLogins.Count) failed login attempt(s) in last 30 days"
        Write-Line ""
        $byAccount = @{}
        foreach ($evt in $failedLogins) {
            $xml = [xml]$evt.ToXml()
            $ns = New-Object Xml.XmlNamespaceManager($xml.NameTable)
            $ns.AddNamespace("e", "http://schemas.microsoft.com/win/2004/08/events/event")
            $account = $xml.SelectSingleNode("//e:Data[@Name='TargetUserName']", $ns).'#text'
            $ip = $xml.SelectSingleNode("//e:Data[@Name='IpAddress']", $ns).'#text'
            $key = "$account (from $ip)"
            if (-not $byAccount.ContainsKey($key)) { $byAccount[$key] = 0 }
            $byAccount[$key]++
        }
        Write-Line "  Count  Account (Source)"
        Write-Line "  -----  ----------------"
        foreach ($a in $byAccount.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 10) {
            Write-Line ("  {0,-5}  {1}" -f $a.Value, $a.Key)
        }
        if ($failedLogins.Count -gt 20) {
            Write-Issue "High number of failed logins ($($failedLogins.Count)) - possible brute force"
        }
    } else {
        Write-Line "  No failed login attempts in last 30 days."
    }

    # Successful logins (last 10)
    Write-Line ""
    Write-Line "  --- Recent successful logins ---"
    $logins = Get-WinEvent -FilterHashtable @{LogName='Security'; Id=4624; StartTime=$since} -MaxEvents 30 -ErrorAction SilentlyContinue
    if ($logins) {
        $shown = @{}
        $count = 0
        foreach ($evt in $logins) {
            $xml = [xml]$evt.ToXml()
            $ns = New-Object Xml.XmlNamespaceManager($xml.NameTable)
            $ns.AddNamespace("e", "http://schemas.microsoft.com/win/2004/08/events/event")
            $account = $xml.SelectSingleNode("//e:Data[@Name='TargetUserName']", $ns).'#text'
            $logonType = $xml.SelectSingleNode("//e:Data[@Name='LogonType']", $ns).'#text'

            # Skip system/service logins
            if ($account -in @('SYSTEM','NETWORK SERVICE','LOCAL SERVICE','DWM-1','DWM-2','UMFD-0','UMFD-1')) { continue }
            if ($logonType -in @('5')) { continue } # Service logon

            $typeName = switch ($logonType) { '2' { "Interactive" } '3' { "Network" } '4' { "Batch" } '7' { "Unlock" } '10' { "RemoteDesktop" } '11' { "CachedCreds" } default { "Type $logonType" } }
            $key = "$account-$logonType-$($evt.TimeCreated.ToString('yyyy-MM-dd HH'))"
            if (-not $shown.ContainsKey($key)) {
                $shown[$key] = $true
                Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm'))  $account ($typeName)"
                $count++
                if ($count -ge 10) { break }
            }
        }
    } else {
        Write-Line "  (Cannot read Security log - may need admin rights)"
    }

    # Account lockouts (Event 4740)
    Write-Line ""
    $lockouts = Get-WinEvent -FilterHashtable @{LogName='Security'; Id=4740; StartTime=$since} -MaxEvents 10 -ErrorAction SilentlyContinue
    if ($lockouts -and $lockouts.Count -gt 0) {
        Write-Issue "Account lockout(s) detected!"
        foreach ($evt in $lockouts) {
            $msg = ($evt.Message -split "`n")[0].Trim()
            if ($msg.Length -gt 80) { $msg = $msg.Substring(0, 80) + "..." }
            Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm'))  $msg"
        }
    }
}

# =====================================================================
# 31. WINDOWS DEFENDER DETECTIONS
# =====================================================================
Write-Section "WINDOWS DEFENDER DETECTIONS"
Safe-Block {
    $since = (Get-Date).AddDays(-90)
    # Event 1116 = Detection, 1117 = Action taken, 1118 = Action failed
    $detections = Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-Windows Defender/Operational'; Id=@(1116,1117,1118); StartTime=$since} -MaxEvents 30 -ErrorAction SilentlyContinue

    if ($detections -and $detections.Count -gt 0) {
        Write-Warn "Found $($detections.Count) Defender detection event(s) in last 90 days"
        Write-Line ""
        foreach ($evt in ($detections | Select-Object -First 15)) {
            $action = switch ($evt.Id) { 1116 { "DETECTED" } 1117 { "ACTION" } 1118 { "ACTION FAILED" } }
            $msg = ($evt.Message -split "`n") | Where-Object { $_ -match 'Name:|Severity:|Path:|Category:' } | ForEach-Object { $_.Trim() }
            Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm'))  [$action]"
            foreach ($m in ($msg | Select-Object -First 4)) {
                Write-Line "    $m"
            }
        }

        $failed = $detections | Where-Object { $_.Id -eq 1118 }
        if ($failed) {
            Write-Issue "Defender failed to take action on $(@($failed).Count) threat(s)"
        }
    } else {
        Write-Line "  No Defender detections in last 90 days."
    }

    # Defender status
    Write-Line ""
    Write-Line "  --- Defender Service Status ---"
    try {
        $defStatus = Get-MpComputerStatus -ErrorAction Stop
        Write-Line "  Real-time Protection:  $($defStatus.RealTimeProtectionEnabled)"
        Write-Line "  Behavior Monitoring:   $($defStatus.BehaviorMonitorEnabled)"
        Write-Line "  Tamper Protection:     $($defStatus.IsTamperProtected)"
        Write-Line "  Signatures Updated:    $($defStatus.AntivirusSignatureLastUpdated.ToString('yyyy-MM-dd HH:mm'))"
        Write-Line "  Engine Version:        $($defStatus.AMEngineVersion)"
        Write-Line "  Last Quick Scan:       $($defStatus.QuickScanStartTime.ToString('yyyy-MM-dd HH:mm'))"
        Write-Line "  Last Full Scan:        $($defStatus.FullScanStartTime.ToString('yyyy-MM-dd HH:mm'))"
        if (-not $defStatus.RealTimeProtectionEnabled) { Write-Issue "Defender Real-time Protection is DISABLED" }
    } catch {
        Write-Line "  (Get-MpComputerStatus not available)"
    }
}

# =====================================================================
# 32. FIREWALL STATUS
# =====================================================================
Write-Section "FIREWALL STATUS"
Safe-Block {
    $profiles = Get-NetFirewallProfile -ErrorAction Stop
    Write-Line "  Profile       Enabled  DefaultIn  DefaultOut  LogFile"
    Write-Line "  ------------- -------- ---------- ----------  -------"
    foreach ($p in $profiles) {
        $logFile = if ($p.LogFileName) { $p.LogFileName } else { "-" }
        if ($logFile.Length -gt 30) { $logFile = "..." + $logFile.Substring($logFile.Length - 30) }
        Write-Line ("  {0,-13} {1,-8} {2,-10} {3,-11} {4}" -f $p.Name, $p.Enabled, $p.DefaultInboundAction, $p.DefaultOutboundAction, $logFile)
        if (-not $p.Enabled) { Write-Warn "Firewall profile '$($p.Name)' is DISABLED" }
    }
}

# =====================================================================
# 33. BITLOCKER STATUS
# =====================================================================
Write-Section "BITLOCKER STATUS"
Safe-Block {
    try {
        $bl = Get-BitLockerVolume -ErrorAction Stop
        foreach ($v in $bl) {
            $status = $v.ProtectionStatus
            $statusText = switch ($status) { 0 { "OFF" } 1 { "ON" } 2 { "Unknown" } default { $status } }
            $encryption = $v.EncryptionPercentage
            Write-Line "  $($v.MountPoint)  Protection: $statusText | Encrypted: $encryption% | Method: $($v.EncryptionMethod)"
            $v.KeyProtector | ForEach-Object {
                Write-Line "    Key: $($_.KeyProtectorType)"
            }
        }
    } catch {
        # Fallback via WMI
        try {
            $blWmi = Get-CimInstance -Namespace "Root\cimv2\Security\MicrosoftVolumeEncryption" -ClassName Win32_EncryptableVolume -ErrorAction Stop
            foreach ($v in $blWmi) {
                $status = switch ($v.ProtectionStatus) { 0 { "OFF" } 1 { "ON" } 2 { "Unknown" } default { $v.ProtectionStatus } }
                Write-Line "  $($v.DriveLetter): Protection $status"
            }
        } catch {
            Write-Line "  BitLocker not available or not supported on this edition."
        }
    }
}

# =====================================================================
# 34. CHKDSK RESULTS (from Event Log)
# =====================================================================
Write-Section "CHKDSK RESULTS"
Safe-Block {
    # Wininit Event 1001 contains chkdsk results
    $chkdsk = Get-WinEvent -FilterHashtable @{LogName='Application'; ProviderName='Wininit'} -MaxEvents 5 -ErrorAction SilentlyContinue
    if ($chkdsk -and $chkdsk.Count -gt 0) {
        foreach ($evt in $chkdsk) {
            Write-Line "  Date: $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss'))"
            $lines = $evt.Message -split "`n"
            foreach ($line in ($lines | Select-Object -First 20)) {
                $l = $line.Trim()
                if ($l) { Write-Line "    $l" }
            }
            Write-Line ""
        }
    } else {
        Write-Line "  No CHKDSK results found (chkdsk has not been run recently)."
    }

    # Also check chkdsk scheduled
    Write-Line "  --- Pending chkdsk on next boot ---"
    try {
        $dirty = @()
        $vols = Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3"
        foreach ($v in $vols) {
            $drive = $v.DeviceID
            $result = & fsutil dirty query $drive 2>&1
            if ($result -match 'dirty') {
                $dirty += $drive
                Write-Warn "Volume $drive is marked DIRTY - chkdsk will run on next boot"
            }
        }
        if ($dirty.Count -eq 0) {
            Write-Line "  No volumes marked dirty."
        }
    } catch {
        Write-Line "  (Cannot check dirty bit - may need admin rights)"
    }
}

# =====================================================================
# 35. NTFS ERRORS
# =====================================================================
Write-Section "NTFS / FILESYSTEM ERRORS"
Safe-Block {
    $since = (Get-Date).AddDays(-60)
    # Event 55 = NTFS corruption, 98 = volume health, 137 = delayed write
    $ntfsErrors = Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-Ntfs'; Level=@(1,2,3); StartTime=$since} -MaxEvents 30 -ErrorAction SilentlyContinue

    if ($ntfsErrors -and $ntfsErrors.Count -gt 0) {
        Write-Warn "Found $($ntfsErrors.Count) NTFS error(s) in last 60 days"
        Write-Line ""
        $grouped = $ntfsErrors | Group-Object Id | Sort-Object Count -Descending
        foreach ($g in $grouped) {
            $explain = switch ($g.Name) {
                55 { "NTFS corruption detected" }
                98 { "Volume health change" }
                137 { "Delayed write failure" }
                140 { "NTFS corruption on volume" }
                default { "Event $($g.Name)" }
            }
            Write-Line "  Event $($g.Name) ($explain): $($g.Count) occurrence(s)"
        }

        Write-Line ""
        Write-Line "  --- Last 10 NTFS errors ---"
        foreach ($evt in ($ntfsErrors | Select-Object -First 10)) {
            $msg = ($evt.Message -split "`n")[0].Trim()
            if ($msg.Length -gt 80) { $msg = $msg.Substring(0, 80) + "..." }
            Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm'))  #$($evt.Id)  $msg"
        }
    } else {
        Write-Line "  No NTFS errors found."
    }

    # Volmgr / volsnap errors
    Write-Line ""
    $volErrors = Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName=@('volmgr','volsnap'); Level=@(1,2,3); StartTime=$since} -MaxEvents 10 -ErrorAction SilentlyContinue
    if ($volErrors -and $volErrors.Count -gt 0) {
        Write-Warn "Found volume manager errors"
        foreach ($evt in $volErrors) {
            $msg = ($evt.Message -split "`n")[0].Trim()
            if ($msg.Length -gt 80) { $msg = $msg.Substring(0, 80) + "..." }
            Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm'))  [$($evt.ProviderName)] $msg"
        }
    } else {
        Write-Line "  No volume manager errors."
    }
}

# =====================================================================
# 36. DISK I/O TIMEOUTS & ERRORS
# =====================================================================
Write-Section "DISK I/O TIMEOUTS & ERRORS"
Safe-Block {
    $since = (Get-Date).AddDays(-60)
    # Event 129 = disk reset, 153 = disk timeout, 51 = paging error
    $diskIO = Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName=@('disk','storahci','stornvme','iaStor','iaStorV'); StartTime=$since} -MaxEvents 50 -ErrorAction SilentlyContinue

    if ($diskIO -and $diskIO.Count -gt 0) {
        Write-Issue "Found $($diskIO.Count) disk I/O event(s) in last 60 days"
        Write-Line ""
        $grouped = $diskIO | Group-Object Id | Sort-Object Count -Descending
        foreach ($g in $grouped) {
            $explain = switch ($g.Name) {
                7   { "Bad block detected" }
                9   { "Bad block detected" }
                11  { "Controller error (disk)" }
                15  { "IO timeout" }
                51  { "Paging error" }
                129 { "Disk reset (timeout)" }
                153 { "Disk IO retry timeout" }
                default { "Event $($g.Name)" }
            }
            Write-Line "  Event $($g.Name) ($explain): $($g.Count)x"
        }

        Write-Line ""
        foreach ($evt in ($diskIO | Select-Object -First 10)) {
            $msg = ($evt.Message -split "`n")[0].Trim()
            if ($msg.Length -gt 80) { $msg = $msg.Substring(0, 80) + "..." }
            Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm'))  [$($evt.ProviderName)] #$($evt.Id) $msg"
        }
    } else {
        Write-Line "  No disk I/O errors found."
    }
}

# =====================================================================
# 37. MEMORY DIAGNOSTIC RESULTS
# =====================================================================
Write-Section "MEMORY DIAGNOSTIC RESULTS"
Safe-Block {
    $memDiag = Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-MemoryDiagnostics-Results'} -MaxEvents 5 -ErrorAction SilentlyContinue

    if ($memDiag -and $memDiag.Count -gt 0) {
        foreach ($evt in $memDiag) {
            Write-Line "  Date: $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss'))"
            $msg = $evt.Message
            Write-Line "  $msg"
            if ($msg -match 'hardware problems were detected|found errors|has detected problems' -and $msg -notmatch 'no errors|detected no') {
                Write-Issue "Memory diagnostic found problems!"
            }
            Write-Line ""
        }
    } else {
        Write-Line "  No memory diagnostic results found."
        Write-Line "  Run mdsched.exe and reboot to test RAM."
    }
}

# =====================================================================
# 38. GPU TDR (Display Driver Recovery)
# =====================================================================
Write-Section "GPU TDR / DISPLAY DRIVER CRASHES"
Safe-Block {
    $since = (Get-Date).AddDays(-60)
    # Event 4101 = Display driver stopped responding and recovered
    $tdr = Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Display'; StartTime=$since} -MaxEvents 20 -ErrorAction SilentlyContinue

    if ($tdr -and $tdr.Count -gt 0) {
        Write-Warn "Found $($tdr.Count) display driver event(s)"
        Write-Line ""
        $grouped = $tdr | Group-Object Id | Sort-Object Count -Descending
        foreach ($g in $grouped) {
            $explain = switch ($g.Name) {
                4101 { "Display driver stopped responding and recovered (TDR)" }
                4097 { "TDR - driver timeout detection and recovery" }
                default { "Event $($g.Name)" }
            }
            Write-Line "  Event $($g.Name): $($g.Count)x - $explain"
        }

        Write-Line ""
        foreach ($evt in ($tdr | Select-Object -First 5)) {
            $msg = ($evt.Message -split "`n")[0].Trim()
            if ($msg.Length -gt 90) { $msg = $msg.Substring(0, 90) + "..." }
            Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm'))  $msg"
        }

        if ($tdr.Count -gt 5) {
            Write-Issue "Frequent GPU TDR events ($($tdr.Count)) - GPU driver or hardware issue"
        }
    } else {
        Write-Line "  No display driver crash/recovery events found."
    }

    # Also check for nvlddmkm (NVIDIA) or atikmpag (AMD) in System log
    Write-Line ""
    $gpuBsod = Get-WinEvent -FilterHashtable @{LogName='System'; Level=@(1,2); StartTime=$since} -MaxEvents 200 -ErrorAction SilentlyContinue |
        Where-Object { $_.Message -match 'nvlddmkm|atikmpag|igdkmd|dxgkrnl|VIDEO_TDR' } | Select-Object -First 10
    if ($gpuBsod) {
        Write-Warn "Found GPU-related system errors:"
        foreach ($evt in $gpuBsod) {
            $msg = ($evt.Message -split "`n")[0].Trim()
            if ($msg.Length -gt 80) { $msg = $msg.Substring(0, 80) + "..." }
            Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm'))  $msg"
        }
    }
}

# =====================================================================
# 39. RECENTLY CONNECTED DEVICES (PnP)
# =====================================================================
Write-Section "RECENTLY CONNECTED DEVICES"
Safe-Block {
    $since = (Get-Date).AddDays(-30)
    # Event 20001 = device installation, 20003 = device configured
    $pnpEvents = Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName=@('Microsoft-Windows-UserPnp','Microsoft-Windows-Kernel-PnP'); StartTime=$since} -MaxEvents 30 -ErrorAction SilentlyContinue

    if ($pnpEvents -and $pnpEvents.Count -gt 0) {
        Write-Line "  Found $($pnpEvents.Count) PnP device event(s) in last 30 days:"
        Write-Line ""
        $shown = @{}
        foreach ($evt in $pnpEvents) {
            $msg = ($evt.Message -split "`n")[0].Trim()
            if ($msg.Length -gt 85) { $msg = $msg.Substring(0, 85) + "..." }
            $key = "$($evt.Id)-$msg"
            if (-not $shown.ContainsKey($key)) {
                $shown[$key] = 0
                Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm'))  #$($evt.Id)  $msg"
            }
            $shown[$key]++
        }
    } else {
        Write-Line "  No PnP device events in last 30 days."
    }
}

# =====================================================================
# 40. CRASH DUMP CONFIGURATION
# =====================================================================
Write-Section "CRASH DUMP CONFIGURATION"
Safe-Block {
    $crashCtrl = Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Control\CrashControl" -ErrorAction Stop

    $dumpType = switch ($crashCtrl.CrashDumpEnabled) {
        0 { "None (no dumps)" }
        1 { "Complete Memory Dump" }
        2 { "Kernel Memory Dump" }
        3 { "Small Memory Dump (minidump)" }
        7 { "Automatic Memory Dump" }
        default { "Type $($crashCtrl.CrashDumpEnabled)" }
    }

    Write-Line "  Dump Type:       $dumpType"
    Write-Line "  Dump File:       $($crashCtrl.DumpFile)"
    Write-Line "  Minidump Dir:    $($crashCtrl.MinidumpDir)"
    Write-Line "  Auto Reboot:     $(if ($crashCtrl.AutoReboot -eq 1) { 'Yes' } else { 'No' })"
    Write-Line "  Overwrite:       $(if ($crashCtrl.Overwrite -eq 1) { 'Yes' } else { 'No' })"

    if ($crashCtrl.CrashDumpEnabled -eq 0) {
        Write-Issue "Crash dumps are DISABLED - no BSOD data will be saved!"
    }
    if ($crashCtrl.AutoReboot -eq 1) {
        Write-Line ""
        Write-Line "  Note: Auto-reboot is ON. PC will automatically restart after BSOD"
        Write-Line "  (this is why reboots may appear 'unexpected')"
    }
}

# =====================================================================
# 41. CONNECTIVITY TEST
# =====================================================================
Write-Section "CONNECTIVITY TEST"
Safe-Block {
    Write-Line "  --- DNS Resolution ---"
    $dnsTests = @('google.com', 'microsoft.com', 'cloudflare.com')
    foreach ($host_ in $dnsTests) {
        try {
            $result = Resolve-DnsName $host_ -Type A -DnsOnly -ErrorAction Stop | Select-Object -First 1
            Write-Line "  $host_ => $($result.IPAddress) [OK]"
        } catch {
            Write-Warn "DNS failed for $host_"
        }
    }

    Write-Line ""
    Write-Line "  --- Ping Test ---"
    $pingTargets = @(
        @{ Name = "Gateway"; Target = (Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Select-Object -First 1).NextHop },
        @{ Name = "Cloudflare DNS"; Target = "1.1.1.1" },
        @{ Name = "Google DNS"; Target = "8.8.8.8" }
    )

    foreach ($t in $pingTargets) {
        if ($t.Target) {
            $ping = Test-Connection $t.Target -Count 2 -ErrorAction SilentlyContinue
            if ($ping) {
                $avg = [math]::Round(($ping | Measure-Object -Property ResponseTime -Average).Average, 1)
                Write-Line "  $($t.Name) ($($t.Target)): ${avg}ms avg [OK]"
            } else {
                Write-Warn "$($t.Name) ($($t.Target)): UNREACHABLE"
            }
        }
    }

    Write-Line ""
    Write-Line "  --- Active Connections (top listeners) ---"
    $listeners = Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue |
        Group-Object LocalPort | Sort-Object { [int]$_.Name } | Select-Object -First 15
    if ($listeners) {
        foreach ($l in $listeners) {
            $port = $l.Name
            $pid_ = ($l.Group | Select-Object -First 1).OwningProcess
            $procName = (Get-Process -Id $pid_ -ErrorAction SilentlyContinue).ProcessName
            Write-Line "  :$port  $procName (PID $pid_)"
        }
    }
}

# =====================================================================
# 42. WI-FI DISCONNECTIONS & WLAN EVENTS
# =====================================================================
Write-Section "WI-FI / WLAN EVENTS"
Safe-Block {
    $since = (Get-Date).AddDays(-30)
    $wlanEvents = Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-WLAN-AutoConfig/Operational'; StartTime=$since} -MaxEvents 50 -ErrorAction SilentlyContinue

    if ($wlanEvents -and $wlanEvents.Count -gt 0) {
        $disconnects = $wlanEvents | Where-Object { $_.Id -in @(8001,8002,8003,11004,11005) }
        $connects = $wlanEvents | Where-Object { $_.Id -in @(8000,8001,11001,11010) }

        Write-Line "  Events in last 30 days: $($wlanEvents.Count) total"
        Write-Line "  Disconnections: $(@($disconnects).Count) | Connections: $(@($connects).Count)"
        Write-Line ""

        if ($disconnects -and @($disconnects).Count -gt 0) {
            Write-Line "  --- Last 10 disconnect events ---"
            foreach ($evt in ($disconnects | Select-Object -First 10)) {
                $msg = ($evt.Message -split "`n")[0].Trim()
                if ($msg.Length -gt 80) { $msg = $msg.Substring(0, 80) + "..." }
                Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm'))  #$($evt.Id)  $msg"
            }

            if (@($disconnects).Count -gt 10) {
                Write-Warn "Frequent Wi-Fi disconnections ($(@($disconnects).Count) in 30 days)"
            }
        }
    } else {
        Write-Line "  No WLAN events found (or Wi-Fi not used)."
    }
}

# =====================================================================
# 43. TIME SYNCHRONIZATION (W32Time)
# =====================================================================
Write-Section "TIME SYNCHRONIZATION"
Safe-Block {
    # Current NTP config
    $w32tmStatus = & w32tm /query /status 2>&1
    foreach ($line in $w32tmStatus) {
        $l = $line.Trim()
        if ($l -and $l -notmatch '^$') { Write-Line "  $l" }
    }

    Write-Line ""
    Write-Line "  --- W32Time errors (last 30 days) ---"
    $since = (Get-Date).AddDays(-30)
    $timeErrors = Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-Time-Service'; Level=@(1,2,3); StartTime=$since} -MaxEvents 10 -ErrorAction SilentlyContinue
    if ($timeErrors -and $timeErrors.Count -gt 0) {
        Write-Warn "Found time sync errors"
        foreach ($evt in $timeErrors) {
            $msg = ($evt.Message -split "`n")[0].Trim()
            if ($msg.Length -gt 80) { $msg = $msg.Substring(0, 80) + "..." }
            Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm'))  $msg"
        }
    } else {
        Write-Line "  No time sync errors."
    }
}

# =====================================================================
# 44. GROUP POLICY (forced reboots / settings)
# =====================================================================
Write-Section "GROUP POLICY - REBOOT POLICIES"
Safe-Block {
    # Check if GP forced auto-reboot for updates
    Write-Line "  --- Windows Update reboot policy ---"
    try {
        $wuPolicy = Get-ItemProperty "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU" -ErrorAction Stop
        Write-Line "  NoAutoRebootWithLoggedOnUsers: $($wuPolicy.NoAutoRebootWithLoggedOnUsers)"
        Write-Line "  AlwaysAutoRebootAtScheduledTime: $($wuPolicy.AlwaysAutoRebootAtScheduledTime)"
        Write-Line "  AUOptions: $($wuPolicy.AUOptions)"
        if ($wuPolicy.AlwaysAutoRebootAtScheduledTime -eq 1) {
            Write-Warn "Group Policy forces automatic reboot for updates!"
        }
    } catch {
        Write-Line "  No Group Policy for Windows Update reboot found (default settings)."
    }

    Write-Line ""
    Write-Line "  --- Active hours ---"
    try {
        $ah = Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings" -ErrorAction Stop
        if ($ah.ActiveHoursStart -ne $null -and $ah.ActiveHoursEnd -ne $null) {
            Write-Line "  Active Hours: $($ah.ActiveHoursStart):00 - $($ah.ActiveHoursEnd):00"
            Write-Line "  (Windows won't auto-reboot during active hours)"
        }
    } catch {
        Write-Line "  Cannot determine active hours."
    }

    Write-Line ""
    Write-Line "  --- Last GP application ---"
    $gpResult = & gpresult /scope computer /v 2>&1 | Select-String "Last time Group Policy was applied|Security Group"
    if ($gpResult) {
        foreach ($line in ($gpResult | Select-Object -First 5)) {
            Write-Line "  $($line.Line.Trim())"
        }
    } else {
        Write-Line "  (Cannot determine last GP application)"
    }
}

# =====================================================================
# 45. SYSTEM RESTORE POINTS
# =====================================================================
Write-Section "SYSTEM RESTORE POINTS"
Safe-Block {
    try {
        $restorePoints = Get-ComputerRestorePoint -ErrorAction Stop | Sort-Object CreationTime -Descending | Select-Object -First 10
        if ($restorePoints) {
            Write-Line "  #     Date                 Type              Description"
            Write-Line "  ----- -------------------- ----------------- -----------"
            foreach ($rp in $restorePoints) {
                $rpType = switch ($rp.RestorePointType) {
                    0 { "Application" } 1 { "System" } 6 { "Cancelled" } 7 { "Backup" }
                    10 { "Device Driver" } 12 { "Install" } 13 { "Modify" }
                    default { "Type $($rp.RestorePointType)" }
                }
                $date = [Management.ManagementDateTimeConverter]::ToDateTime($rp.CreationTime)
                $desc = $rp.Description
                if ($desc.Length -gt 40) { $desc = $desc.Substring(0, 40) + "..." }
                Write-Line ("  {0,-5} {1,-20} {2,-17} {3}" -f $rp.SequenceNumber, $date.ToString('yyyy-MM-dd HH:mm:ss'), $rpType, $desc)
            }
        } else {
            Write-Line "  No restore points found."
        }
    } catch {
        Write-Line "  System Restore may be disabled or requires admin rights."
    }

    # Check if System Restore is enabled
    Write-Line ""
    try {
        $srConfig = Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore" -ErrorAction Stop
        $srEnabled = if ($srConfig.RPSessionInterval -ne 0) { "Enabled" } else { "Disabled" }
        Write-Line "  System Restore: $srEnabled"
        if ($srConfig.RPSessionInterval -eq 0) { Write-Warn "System Restore is DISABLED" }
    } catch {}
}

# =====================================================================
# 46. INSTALLED HOTFIXES (QFE)
# =====================================================================
Write-Section "INSTALLED HOTFIXES"
Safe-Block {
    $hotfixes = Get-HotFix -ErrorAction SilentlyContinue | Sort-Object InstalledOn -Descending -ErrorAction SilentlyContinue | Select-Object -First 20

    if ($hotfixes) {
        Write-Line "  HotFixID    Type       Installed      Description"
        Write-Line "  ----------- ---------- -------------- -----------"
        foreach ($hf in $hotfixes) {
            $date = if ($hf.InstalledOn) { $hf.InstalledOn.ToString('yyyy-MM-dd') } else { "?" }
            $desc = $hf.Description
            Write-Line ("  {0,-11} {1,-10} {2,-14} {3}" -f $hf.HotFixID, $hf.Description, $date, $hf.Caption)
        }
    } else {
        Write-Line "  Cannot enumerate hotfixes."
    }
}

# =====================================================================
# 47. HYPER-V / WSL / VIRTUALIZATION
# =====================================================================
Write-Section "VIRTUALIZATION (Hyper-V / WSL)"
Safe-Block {
    # Hyper-V
    $hyperV = Get-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V -ErrorAction SilentlyContinue
    if ($hyperV) {
        Write-Line "  Hyper-V: $($hyperV.State)"
    } else {
        Write-Line "  Hyper-V: Not available"
    }

    # WSL
    $wsl = Get-WindowsOptionalFeature -Online -FeatureName Microsoft-Windows-Subsystem-Linux -ErrorAction SilentlyContinue
    if ($wsl) {
        Write-Line "  WSL: $($wsl.State)"
    } else {
        Write-Line "  WSL: Not available"
    }

    # Virtual Machine Platform
    $vmPlatform = Get-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform -ErrorAction SilentlyContinue
    if ($vmPlatform) {
        Write-Line "  VM Platform: $($vmPlatform.State)"
    }

    # VBS (Virtualization Based Security)
    try {
        $dg = Get-CimInstance -ClassName Win32_DeviceGuard -Namespace "root\Microsoft\Windows\DeviceGuard" -ErrorAction Stop
        Write-Line "  VBS Status: $(if ($dg.VirtualizationBasedSecurityStatus -eq 2) {'Running'} elseif ($dg.VirtualizationBasedSecurityStatus -eq 1) {'Enabled'} else {'Disabled'})"
    } catch {
        Write-Line "  VBS: Cannot determine"
    }

    # Hyper-V errors
    if ($hyperV -and $hyperV.State -eq 'Enabled') {
        Write-Line ""
        Write-Line "  --- Hyper-V errors (last 30 days) ---"
        $since = (Get-Date).AddDays(-30)
        $hvErrors = Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-Hyper-V-Hypervisor-Admin'; Level=@(1,2,3); StartTime=$since} -MaxEvents 10 -ErrorAction SilentlyContinue
        if ($hvErrors) {
            foreach ($evt in $hvErrors) {
                $msg = ($evt.Message -split "`n")[0].Trim()
                if ($msg.Length -gt 80) { $msg = $msg.Substring(0, 80) + "..." }
                Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm'))  $msg"
            }
        } else {
            Write-Line "  No Hyper-V errors."
        }
    }
}

# =====================================================================
# 48. PERFORMANCE COUNTERS SNAPSHOT
# =====================================================================
Write-Section "PERFORMANCE COUNTERS (current snapshot)"
Safe-Block {
    Write-Line "  --- CPU ---"
    $cpuLoad = (Get-CimInstance Win32_Processor | Measure-Object -Property LoadPercentage -Average).Average
    Write-Line "  CPU Load: $cpuLoad%"
    if ($cpuLoad -gt 90) { Write-Warn "CPU load is very high ($cpuLoad%)" }

    $cpuQueue = (Get-CimInstance Win32_PerfFormattedData_PerfOS_System -ErrorAction SilentlyContinue).ProcessorQueueLength
    if ($cpuQueue) {
        Write-Line "  Processor Queue Length: $cpuQueue"
        if ($cpuQueue -gt 5) { Write-Warn "High processor queue ($cpuQueue) - CPU bottleneck" }
    }

    Write-Line ""
    Write-Line "  --- Memory ---"
    $os = Get-CimInstance Win32_OperatingSystem
    $commitLimit = [math]::Round(($os.TotalVirtualMemorySize) / 1MB, 1)
    $commitUsed = [math]::Round(($os.TotalVirtualMemorySize - $os.FreeVirtualMemory) / 1MB, 1)
    $commitPercent = [math]::Round($commitUsed / $commitLimit * 100, 1)
    Write-Line "  Committed Memory: $commitUsed / $commitLimit GB ($commitPercent%)"
    if ($commitPercent -gt 90) { Write-Issue "Committed memory at $commitPercent% - severe memory pressure" }
    elseif ($commitPercent -gt 80) { Write-Warn "Committed memory at $commitPercent% - memory pressure" }

    $memPerf = Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory -ErrorAction SilentlyContinue
    if ($memPerf) {
        Write-Line "  Available MB: $($memPerf.AvailableMBytes)"
        Write-Line "  Pages/sec: $($memPerf.PagesPerSec)"
        Write-Line "  Pool Nonpaged MB: $([math]::Round($memPerf.PoolNonpagedBytes / 1MB, 1))"
        Write-Line "  Pool Paged MB: $([math]::Round($memPerf.PoolPagedBytes / 1MB, 1))"
        if ($memPerf.AvailableMBytes -lt 500) { Write-Issue "Available memory critically low: $($memPerf.AvailableMBytes) MB" }
    }

    Write-Line ""
    Write-Line "  --- Disk ---"
    $diskPerf = Get-CimInstance Win32_PerfFormattedData_PerfDisk_PhysicalDisk -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -ne '_Total' }
    if ($diskPerf) {
        foreach ($dp in $diskPerf) {
            $qLen = $dp.CurrentDiskQueueLength
            $readBps = [math]::Round($dp.DiskReadBytesPerSec / 1MB, 1)
            $writeBps = [math]::Round($dp.DiskWriteBytesPerSec / 1MB, 1)
            $busy = $dp.PercentDiskTime
            Write-Line "  Disk [$($dp.Name)]: Queue=$qLen | Read=${readBps}MB/s | Write=${writeBps}MB/s | Busy=$busy%"
            if ($qLen -gt 4) { Write-Warn "Disk '$($dp.Name)' queue length high ($qLen) - disk bottleneck" }
        }
    }
}

# =====================================================================
# 49. HANDLE / THREAD COUNT (resource leaks)
# =====================================================================
Write-Section "HANDLE / THREAD COUNT (top consumers)"
Safe-Block {
    Write-Line "  --- Top 10 by Handle count ---"
    $topHandles = Get-Process | Sort-Object HandleCount -Descending | Select-Object -First 10
    Write-Line "  Handles   Threads  PID     Process"
    Write-Line "  --------  -------  ------  -------"
    foreach ($p in $topHandles) {
        Write-Line ("  {0,-8}  {1,-7}  {2,-6}  {3}" -f $p.HandleCount, $p.Threads.Count, $p.Id, $p.ProcessName)
    }

    # Check for extreme values
    $leaky = Get-Process | Where-Object { $_.HandleCount -gt 10000 }
    if ($leaky) {
        Write-Line ""
        Write-Warn "Processes with >10000 handles (possible leak):"
        foreach ($p in $leaky) {
            Write-Line "  $($p.ProcessName) (PID $($p.Id)): $($p.HandleCount) handles"
        }
    }

    Write-Line ""
    Write-Line "  System-wide:"
    $totalHandles = (Get-Process | Measure-Object HandleCount -Sum).Sum
    $totalThreads = (Get-Process | Measure-Object -Property @{Expression={$_.Threads.Count}} -Sum).Sum
    $totalProcs = (Get-Process).Count
    Write-Line "  Total Processes: $totalProcs | Handles: $totalHandles | Threads: $totalThreads"
}

# =====================================================================
# 50. DCOM / RPC ERRORS
# =====================================================================
Write-Section "DCOM / RPC / WMI ERRORS (last 30 days)"
Safe-Block {
    $since = (Get-Date).AddDays(-30)

    # DCOM errors (10010 = timeout, 10016 = permission)
    $dcomErrors = Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='DCOM'; Level=2; StartTime=$since} -MaxEvents 50 -ErrorAction SilentlyContinue
    if ($dcomErrors -and $dcomErrors.Count -gt 0) {
        $grouped = $dcomErrors | Group-Object Id | Sort-Object Count -Descending
        Write-Line "  DCOM errors:"
        foreach ($g in $grouped) {
            $explain = switch ($g.Name) {
                10010 { "Server did not respond in timeout" }
                10016 { "Permission denied" }
                default { "Event $($g.Name)" }
            }
            Write-Line "  Event $($g.Name) ($explain): $($g.Count)x"
        }
    } else {
        Write-Line "  No DCOM errors."
    }

    Write-Line ""
    # RPC errors
    $rpcErrors = Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-RPC-Events'; Level=@(1,2,3); StartTime=$since} -MaxEvents 10 -ErrorAction SilentlyContinue
    if ($rpcErrors -and $rpcErrors.Count -gt 0) {
        Write-Warn "Found $($rpcErrors.Count) RPC error(s)"
        foreach ($evt in $rpcErrors) {
            $msg = ($evt.Message -split "`n")[0].Trim()
            if ($msg.Length -gt 80) { $msg = $msg.Substring(0, 80) + "..." }
            Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm'))  $msg"
        }
    } else {
        Write-Line "  No RPC errors."
    }

    Write-Line ""
    # WMI errors
    $wmiErrors = Get-WinEvent -FilterHashtable @{LogName='Application'; ProviderName='Microsoft-Windows-WMI'; Level=@(1,2,3); StartTime=$since} -MaxEvents 10 -ErrorAction SilentlyContinue
    if ($wmiErrors -and $wmiErrors.Count -gt 0) {
        Write-Warn "Found $($wmiErrors.Count) WMI error(s)"
        foreach ($evt in $wmiErrors) {
            $msg = ($evt.Message -split "`n")[0].Trim()
            if ($msg.Length -gt 80) { $msg = $msg.Substring(0, 80) + "..." }
            Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm'))  $msg"
        }
    } else {
        Write-Line "  No WMI errors."
    }
}

# =====================================================================
# 51. UPS / BATTERY BACKUP DIAGNOSTICS
# =====================================================================
Write-Section "UPS / BATTERY BACKUP DIAGNOSTICS"

# --- Windows built-in UPS/Battery events ---
Safe-Block {
    Write-Line "  --- Windows UPS/Power events ---"
    $since = (Get-Date).AddDays(-90)

    # Kernel-Power Event 109 = system transitioned to sleep/hibernate due to low battery or UPS
    # Event 41 already covered above, check for UPS-specific events
    $upsEvents = Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-Kernel-Power'; Id=@(109,137)} -MaxEvents 20 -ErrorAction SilentlyContinue
    if ($upsEvents) {
        foreach ($evt in $upsEvents) {
            $msg = ($evt.Message -split "`n")[0].Trim()
            if ($msg.Length -gt 90) { $msg = $msg.Substring(0, 90) + "..." }
            Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss'))  #$($evt.Id)  $msg"
        }
    } else {
        Write-Line "  No UPS-specific power transition events (109/137)."
    }

    # Check for UPS service
    Write-Line ""
    Write-Line "  --- UPS battery device ---"
    $upsBattery = Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue
    if ($upsBattery -and @($upsBattery).Count -gt 0) {
        foreach ($b in $upsBattery) {
            Write-Line "  Name:       $($b.Name)"
            Write-Line "  Status:     $($b.Status)"
            Write-Line "  Charge:     $($b.EstimatedChargeRemaining)%"
            Write-Line "  Runtime:    $($b.EstimatedRunTime) min"
            $chemistry = switch ($b.Chemistry) { 1 {"Other"} 2 {"Unknown"} 3 {"PbAcid"} 4 {"NiCd"} 5 {"NiMH"} 6 {"Li-ion"} 7 {"Zinc"} 8 {"LiPo"} default {"Type $($b.Chemistry)"} }
            Write-Line "  Chemistry:  $chemistry"
            $batStatus = switch ($b.BatteryStatus) { 1 {"Discharging"} 2 {"AC/Charging"} 3 {"Full"} 4 {"Low"} 5 {"Critical"} 6 {"Charging"} 7 {"Charging+High"} 8 {"Charging+Low"} 9 {"Charging+Critical"} default {"Status $($b.BatteryStatus)"} }
            Write-Line "  BatStatus:  $batStatus"
            if ($b.BatteryStatus -eq 1) { Write-Issue "UPS is DISCHARGING - running on battery!" }
            if ($b.BatteryStatus -eq 5) { Write-Issue "UPS battery is CRITICAL!" }
            if ($b.EstimatedChargeRemaining -and $b.EstimatedChargeRemaining -lt 50) { Write-Warn "UPS battery charge low: $($b.EstimatedChargeRemaining)%" }
        }
    } else {
        Write-Line "  No UPS battery detected via WMI."
        Write-Line "  (UPS may not have USB/serial connection to PC, or driver not installed)"
    }
}

# --- APC PowerChute / apcupsd ---
Write-Line ""
Write-Line "  --- APC UPS Software ---"
Safe-Block {
    $apcFound = $false

    # Check for APC PowerChute service
    $pcService = Get-Service -Name "APC PBE Agent","APC UPS Service","APCPBEAgent","apcupsd" -ErrorAction SilentlyContinue
    if ($pcService) {
        $apcFound = $true
        foreach ($svc in $pcService) {
            Write-Line "  Service: $($svc.DisplayName) [$($svc.Status)]"
            if ($svc.Status -ne 'Running') { Write-Warn "APC service '$($svc.DisplayName)' is NOT running" }
        }
    }

    # Check for PowerChute Business Edition logs
    $pcLogPaths = @(
        "$env:ProgramData\APC\PowerChute Business Edition\logs",
        "$env:ProgramData\APC\PowerChute Personal Edition",
        "${env:ProgramFiles}\APC\PowerChute Business Edition\agent\logs",
        "${env:ProgramFiles}\APC\PowerChute Personal Edition",
        "${env:ProgramFiles(x86)}\APC\PowerChute Business Edition\agent\logs",
        "${env:ProgramFiles(x86)}\APC\PowerChute Personal Edition"
    )

    $logFound = $false
    foreach ($logPath in $pcLogPaths) {
        if (Test-Path $logPath) {
            Write-Line ""
            Write-Line "  PowerChute logs found: $logPath"
            $logFiles = Get-ChildItem $logPath -Filter "*.txt","*.log" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 5
            if (-not $logFiles) {
                $logFiles = Get-ChildItem $logPath -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @('.txt','.log','.csv') } | Sort-Object LastWriteTime -Descending | Select-Object -First 5
            }
            if ($logFiles) {
                $logFound = $true
                foreach ($lf in $logFiles) {
                    Write-Line "  File: $($lf.Name) ($([math]::Round($lf.Length/1KB)) KB, $($lf.LastWriteTime.ToString('yyyy-MM-dd HH:mm')))"
                }

                # Read the most recent log
                $mainLog = $logFiles | Select-Object -First 1
                Write-Line ""
                Write-Line "  --- Last 30 lines from $($mainLog.Name) ---"
                $content = Get-Content $mainLog.FullName -Tail 30 -ErrorAction SilentlyContinue
                if ($content) {
                    foreach ($line in $content) {
                        $l = $line.Trim()
                        if ($l.Length -gt 100) { $l = $l.Substring(0, 100) + "..." }
                        if ($l) { Write-Line "  $l" }
                    }
                }
            }
        }
    }

    # Check for apcupsd
    $apcupsdPaths = @(
        "${env:ProgramFiles}\apcupsd",
        "${env:ProgramFiles(x86)}\apcupsd",
        "C:\apcupsd"
    )
    foreach ($ap in $apcupsdPaths) {
        if (Test-Path $ap) {
            $apcFound = $true
            Write-Line ""
            Write-Line "  apcupsd found: $ap"

            # Read apcupsd events log
            $eventsLog = Join-Path $ap "etc\apcupsd\apcupsd.events"
            if (-not (Test-Path $eventsLog)) { $eventsLog = Join-Path $ap "apcupsd.events" }
            if (Test-Path $eventsLog) {
                Write-Line "  --- Last 30 events from apcupsd.events ---"
                $content = Get-Content $eventsLog -Tail 30 -ErrorAction SilentlyContinue
                if ($content) {
                    foreach ($line in $content) {
                        $l = $line.Trim()
                        if ($l.Length -gt 100) { $l = $l.Substring(0, 100) + "..." }
                        if ($l) { Write-Line "  $l" }
                        # Detect power failures
                        if ($l -match 'Power failure|line fail|on battery|ONBATT') {
                            Write-Warn "UPS power failure event detected in log"
                        }
                    }
                }
            }

            # Try to run apcaccess for current status
            $apcaccess = Join-Path $ap "bin\apcaccess.exe"
            if (-not (Test-Path $apcaccess)) { $apcaccess = Join-Path $ap "apcaccess.exe" }
            if (Test-Path $apcaccess) {
                Write-Line ""
                Write-Line "  --- apcaccess status ---"
                $status = & $apcaccess status 2>&1
                if ($status) {
                    foreach ($line in $status) {
                        $l = $line.Trim()
                        if ($l) {
                            Write-Line "  $l"
                            # Check critical values
                            if ($l -match 'STATUS\s*:\s*(.+)') {
                                $upsStatus = $Matches[1].Trim()
                                if ($upsStatus -ne 'ONLINE') { Write-Issue "UPS status: $upsStatus (not ONLINE)" }
                            }
                            if ($l -match 'BCHARGE\s*:\s*([\d.]+)') {
                                $charge = [double]$Matches[1]
                                if ($charge -lt 50) { Write-Warn "UPS battery charge: $charge%" }
                            }
                            if ($l -match 'TIMELEFT\s*:\s*([\d.]+)') {
                                $timeLeft = [double]$Matches[1]
                                if ($timeLeft -lt 5) { Write-Issue "UPS runtime left: $timeLeft minutes!" }
                            }
                            if ($l -match 'BATTDATE\s*:\s*(.+)') {
                                Write-Line "    ^ Battery install date - if old, battery may need replacement"
                            }
                            if ($l -match 'NUMXFERS\s*:\s*(\d+)') {
                                $xfers = [int]$Matches[1]
                                if ($xfers -gt 20) { Write-Warn "UPS has had $xfers power transfers - frequent outages" }
                            }
                        }
                    }
                }
            }
        }
    }

    # Check APC UPS events in Windows Event Log
    Write-Line ""
    Write-Line "  --- APC events in Windows Event Log ---"
    $apcEvents = Get-WinEvent -FilterHashtable @{LogName='Application'; ProviderName=@('APC UPS Service','APCPBEAgent','PowerChute Business Edition','PowerChute Personal Edition','apcupsd')} -MaxEvents 30 -ErrorAction SilentlyContinue
    if ($apcEvents) {
        $apcFound = $true
        foreach ($evt in $apcEvents) {
            $msg = ($evt.Message -split "`n")[0].Trim()
            if ($msg.Length -gt 85) { $msg = $msg.Substring(0, 85) + "..." }
            Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm'))  [$($evt.LevelDisplayName)] $msg"

            if ($msg -match 'battery|power fail|on batt|shutdown|overload|replace') {
                Write-Warn "UPS event: $msg"
            }
        }
    } else {
        Write-Line "  No APC events in Windows Application log."
    }

    # Also search in System log for UPS-related
    $upsSystemEvents = Get-WinEvent -FilterHashtable @{LogName='System'} -MaxEvents 500 -ErrorAction SilentlyContinue |
        Where-Object { $_.Message -match 'UPS|uninterruptible|battery backup|APC' } | Select-Object -First 10
    if ($upsSystemEvents) {
        Write-Line ""
        Write-Line "  --- UPS-related events in System log ---"
        foreach ($evt in $upsSystemEvents) {
            $msg = ($evt.Message -split "`n")[0].Trim()
            if ($msg.Length -gt 85) { $msg = $msg.Substring(0, 85) + "..." }
            Write-Line "  $($evt.TimeCreated.ToString('yyyy-MM-dd HH:mm'))  [$($evt.ProviderName)] $msg"
        }
    }

    if (-not $apcFound -and -not $logFound) {
        Write-Line ""
        Write-Warn "No APC software (PowerChute / apcupsd) detected!"
        Write-Line "  Without UPS software, Windows cannot:"
        Write-Line "  - Log power events (outages, battery switches)"
        Write-Line "  - Gracefully shut down on low battery"
        Write-Line "  - Show battery charge / health status"
        Write-Line ""
        Write-Line "  RECOMMENDATION: Install APC PowerChute Personal Edition (free)"
        Write-Line "  Download: https://www.apc.com/shop/us/en/categories/power/uninterruptible-power-supply-ups-/ups-management/powerchute-personal-edition/"
        Write-Line "  Or install apcupsd (open source): http://www.apcupsd.com"
    }
}

# --- WMI Win32_UninterruptiblePowerSupply (if available) ---
Safe-Block {
    Write-Line ""
    Write-Line "  --- UPS Hardware Info (WMI) ---"
    # Check via HID Battery
    $hidBat = Get-CimInstance -Namespace "root\WMI" -ClassName BatteryStatus -ErrorAction Stop
    if ($hidBat) {
        foreach ($h in $hidBat) {
            Write-Line "  Charging:      $($h.Charging)"
            Write-Line "  Discharging:   $($h.Discharging)"
            Write-Line "  PowerOnline:   $($h.PowerOnline)"
            Write-Line "  CriticalBias:  $($h.CriticalBias)"
            if ($h.Discharging) { Write-Issue "UPS battery is currently DISCHARGING!" }
        }
    }
} "Cannot read WMI battery status"

# --- Check UPS USB connection ---
Safe-Block {
    Write-Line ""
    Write-Line "  --- UPS USB/HID Device ---"
    $hidUps = Get-PnpDevice -Class 'Battery' -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'OK' }
    if (-not $hidUps) {
        $hidUps = Get-CimInstance Win32_PnPEntity | Where-Object { $_.Name -match 'UPS|HID UPS|American Power|APC|Battery' -and $_.ConfigManagerErrorCode -eq 0 }
    }
    if ($hidUps) {
        foreach ($u in $hidUps) {
            Write-Line "  Device: $($u.FriendlyName) [$($u.Status)]"
            Write-Line "    ID: $($u.InstanceId)"
        }
    } else {
        Write-Warn "No UPS HID/Battery device detected via USB"
        Write-Line "  Check: Is UPS connected to PC via USB cable?"
    }
} "Cannot enumerate battery devices"

# =====================================================================
#  SUMMARY & ISSUES
# =====================================================================
$line = "=" * 74
$reportLines.Add("")
$reportLines.Add($line)
$reportLines.Add("  SUMMARY")
$reportLines.Add($line)

if ($issuesFound.Count -gt 0) {
    Write-Line ""
    Write-Line "  CRITICAL ISSUES FOUND: $($issuesFound.Count)"
    Write-Line ""
    $i = 1
    foreach ($issue in $issuesFound) {
        Write-Line "  $i. $issue"
        $i++
    }
} else {
    Write-Line ""
    Write-Line "  No critical issues detected."
}

Write-Line ""
Write-Line "  RECOMMENDATIONS:"
Write-Line "  1. Update all drivers (chipset, GPU, Wi-Fi, BIOS) from manufacturer site"
Write-Line "  2. Run memory diagnostic: Win+R > mdsched.exe > Restart"
Write-Line "  3. Check disk integrity: chkdsk C: /f (requires reboot)"
Write-Line "  4. System file check: sfc /scannow"
Write-Line "  5. Component repair: DISM /Online /Cleanup-Image /RestoreHealth"
Write-Line "  6. Monitor temperatures with HWiNFO64 or HWMonitor"
Write-Line "  7. Check PSU/charger if power loss events without BugCheck"
Write-Line "  8. If WHEA errors: test RAM with memtest86, check CPU/GPU stability"
Write-Line "  9. Analyze .dmp files with free WinDbg or WhoCrashed for BSOD root cause"

Write-Line ""
Write-Line "=========================================================================="
Write-Line "  END OF REPORT"
Write-Line "=========================================================================="

# =====================================================================
#  OUTPUT
# =====================================================================
$reportText = $reportLines -join "`r`n"

# Print to console
Write-Host $reportText

# Save to file
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$hostname = $env:COMPUTERNAME
$reportPath = Join-Path $PSScriptRoot "diag-report-$hostname-$timestamp.txt"
$reportText | Out-File -FilePath $reportPath -Encoding UTF8

Write-Host ""
Write-Host "============================================" -ForegroundColor Cyan
Write-Host "  Report saved to: $reportPath" -ForegroundColor Green
Write-Host "  Issues found: $($issuesFound.Count)" -ForegroundColor $(if ($issuesFound.Count -gt 0) { 'Red' } else { 'Green' })
Write-Host "============================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "Press any key to exit..." -ForegroundColor Yellow
$null = $Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown")
