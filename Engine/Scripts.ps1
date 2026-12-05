#requires -Version 5.1
# Script catalog for the Scripts page (and the Wi-Fi page's fixes).
# A fixed allowlist: the dashboard passes only an Id, never text that becomes a command.
# Risk: ReadOnly (changes nothing on the PC; may write a report under Logs\Scripts)
#       Changes  (changes something; always confirmed first)
# Admin: needs an elevated, hidden PowerShell (one UAC prompt for that script only; the dashboard reads its output back).
# Nothing here touches Defender settings, the firewall, Windows Update or the registry.
# ASCII-only on purpose.
. "$PSScriptRoot\Winget.ps1"

function Get-ScriptsLogDir {
    $d = Join-Path $env:LOCALAPPDATA 'SystemManagement\Logs\Scripts'
    if (-not (Test-Path -LiteralPath $d)) { [void](New-Item -ItemType Directory -Path $d -Force) }
    $d
}

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    (New-Object Security.Principal.WindowsPrincipal $id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Print objects as a readable table through the host (the worker captures host output).
function Show-Table($Rows, [int]$Width = 200) {
    $t = @($Rows)
    if (-not $t.Count) { Write-Host '(nothing found)'; return }
    ($t | Format-Table -AutoSize | Out-String -Width $Width).TrimEnd() | Write-Host
}

function Invoke-Native([string]$File, [string[]]$Arguments) {
    & $File @Arguments 2>&1 | ForEach-Object { Write-Host ([string]$_) }
    if ($LASTEXITCODE -ne 0) { throw "$File exited with code $LASTEXITCODE" }
}

function New-ScriptItem([string]$Id, [string]$Group, [string]$Name, [string]$Risk, [bool]$Admin, [string]$Description, [string]$Command, [scriptblock]$Body) {
    [pscustomobject]@{ Id = $Id; Group = $Group; Name = $Name; Risk = $Risk; Admin = $Admin; Description = $Description; Command = $Command; Body = $Body }
}

function Get-ScriptCatalog {
    $c = New-Object 'System.Collections.Generic.List[object]'

    # ---- Repair (administrator) ------------------------------------------------
    $c.Add((New-ScriptItem 'sfc' 'Repair' 'Check system files (SFC)' 'Changes' $true 'Scans protected Windows files and repairs damaged ones from the local cache. Takes 5-15 minutes.' 'sfc /scannow' {
        Invoke-Native 'sfc.exe' @('/scannow') }))
    $c.Add((New-ScriptItem 'dism-scan' 'Repair' 'Scan Windows image (DISM)' 'ReadOnly' $true 'Looks for corruption in the Windows component store. Repairs nothing.' 'DISM /Online /Cleanup-Image /ScanHealth' {
        Invoke-Native 'DISM.exe' @('/Online', '/Cleanup-Image', '/ScanHealth') }))
    $c.Add((New-ScriptItem 'dism-restore' 'Repair' 'Repair Windows image (DISM)' 'Changes' $true 'Repairs the component store using Windows Update as the source. Needs internet; can take 20 minutes.' 'DISM /Online /Cleanup-Image /RestoreHealth' {
        Invoke-Native 'DISM.exe' @('/Online', '/Cleanup-Image', '/RestoreHealth') }))
    $c.Add((New-ScriptItem 'chkdsk-scan' 'Repair' 'Scan disk C: (online)' 'ReadOnly' $true 'Read-only file system scan of C: while Windows keeps running. No restart, no repair.' 'chkdsk C: /scan' {
        Invoke-Native 'chkdsk.exe' @('C:', '/scan') }))
    $c.Add((New-ScriptItem 'dism-analyze' 'Repair' 'Analyze component store size' 'ReadOnly' $true 'Shows how large WinSxS really is and whether cleanup is recommended.' 'DISM /Online /Cleanup-Image /AnalyzeComponentStore' {
        Invoke-Native 'DISM.exe' @('/Online', '/Cleanup-Image', '/AnalyzeComponentStore') }))
    $c.Add((New-ScriptItem 'dism-cleanup' 'Repair' 'Clean up component store' 'Changes' $true 'Removes superseded Windows component versions with the supported DISM command. Old updates can then no longer be uninstalled.' 'DISM /Online /Cleanup-Image /StartComponentCleanup' {
        Invoke-Native 'DISM.exe' @('/Online', '/Cleanup-Image', '/StartComponentCleanup') }))
    $c.Add((New-ScriptItem 'restore-point' 'Repair' 'Create restore point' 'Changes' $true 'Creates a System Restore point named "PC Control Center". Windows allows one per 24 hours by default; fails if System Protection is off.' 'Checkpoint-Computer -Description "PC Control Center" -RestorePointType MODIFY_SETTINGS' {
        Checkpoint-Computer -Description 'PC Control Center' -RestorePointType MODIFY_SETTINGS -ErrorAction Stop
        Write-Host 'Restore point created.' }))

    # ---- Everyday fixes ---------------------------------------------------------
    $c.Add((New-ScriptItem 'flush-dns' 'Everyday fixes' 'Flush DNS cache' 'Changes' $false 'Clears the local DNS cache. Harmless; fixes sites that will not load after a DNS change.' 'ipconfig /flushdns' {
        Invoke-Native 'ipconfig.exe' @('/flushdns') }))
    $c.Add((New-ScriptItem 'restart-explorer' 'Everyday fixes' 'Restart Explorer' 'Changes' $false 'Restarts the Windows shell (taskbar, desktop, File Explorer windows). Open Explorer windows close; nothing is lost.' 'Stop-Process explorer (Windows restarts it)' {
        Get-Process -Name explorer -ErrorAction SilentlyContinue | Stop-Process -Force
        Start-Sleep -Seconds 2
        if (-not (Get-Process -Name explorer -ErrorAction SilentlyContinue)) { Start-Process explorer.exe }
        Write-Host 'Explorer restarted.' }))
    $c.Add((New-ScriptItem 'icon-cache' 'Everyday fixes' 'Rebuild icon and thumbnail cache' 'Changes' $false 'Deletes only the iconcache and thumbcache files in Explorer''s cache folder, then restarts Explorer. Windows rebuilds them; fixes blank or wrong icons.' 'del %LOCALAPPDATA%\Microsoft\Windows\Explorer\iconcache*.db, thumbcache*.db' {
        $ex = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Explorer'
        Get-Process -Name explorer -ErrorAction SilentlyContinue | Stop-Process -Force
        Start-Sleep -Seconds 1
        $n = 0
        foreach ($f in @(Get-ChildItem -LiteralPath $ex -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^(iconcache|thumbcache)_.*\.db$' })) {
            try { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop; $n++ } catch { Write-Host ("Skipped (in use): " + $f.Name) }
        }
        $ic = Join-Path $env:LOCALAPPDATA 'IconCache.db'
        if (Test-Path -LiteralPath $ic) { try { Remove-Item -LiteralPath $ic -Force -ErrorAction Stop; $n++ } catch {} }
        Start-Process explorer.exe
        Write-Host ("Removed {0} cache file(s). Explorer restarted." -f $n) }))
    $c.Add((New-ScriptItem 'store-reset' 'Everyday fixes' 'Reset Microsoft Store cache' 'Changes' $false 'Runs wsreset, which clears the Store cache (apps and settings are kept) and opens the Store.' 'wsreset.exe' {
        Start-Process -FilePath 'wsreset.exe' -Wait
        Write-Host 'Store cache reset.' }))
    $c.Add((New-ScriptItem 'defender-scan' 'Everyday fixes' 'Update virus definitions + quick scan' 'Changes' $false 'Updates Defender definitions and starts a quick scan. Never changes any Defender setting. Not available if another antivirus manages this PC.' 'Update-MpSignature; Start-MpScan -ScanType QuickScan' {
        Update-MpSignature -ErrorAction Stop
        Write-Host 'Definitions updated. Starting quick scan...'
        Start-MpScan -ScanType QuickScan -ErrorAction Stop
        $t = @(Get-MpThreat -ErrorAction SilentlyContinue)
        Write-Host ("Quick scan finished. Threats currently listed by Defender: {0}" -f $t.Count) }))

    # ---- Health reports (read-only) --------------------------------------------
    $c.Add((New-ScriptItem 'disk-smart' 'Health reports' 'Disk health and wear' 'ReadOnly' $false 'Health, status, temperature, wear and error counters of every physical disk. Some values need administrator rights and then say Unavailable.' 'Get-PhysicalDisk | Get-StorageReliabilityCounter' {
        $rows = foreach ($d in @(Get-PhysicalDisk)) {
            $r = $null; try { $r = $d | Get-StorageReliabilityCounter -ErrorAction Stop } catch {}
            [pscustomobject]@{ Disk = $d.FriendlyName; Type = $d.MediaType; Health = $d.HealthStatus; GB = [math]::Round($d.Size / 1GB)
                TempC = $(if ($r -and $r.Temperature) { $r.Temperature } else { 'Unavailable' })
                WearPct = $(if ($r -and $null -ne $r.Wear) { $r.Wear } else { 'Unavailable' })
                ReadErr = $(if ($r -and $null -ne $r.ReadErrorsTotal) { $r.ReadErrorsTotal } else { 'Unavailable' })
                Hours = $(if ($r -and $r.PowerOnHours) { $r.PowerOnHours } else { 'Unavailable' }) }
        }
        Show-Table $rows }))
    $c.Add((New-ScriptItem 'battery-report' 'Health reports' 'Battery report' 'ReadOnly' $false 'Creates an HTML battery report (capacity history, cycles, usage) and opens its folder. Laptops only.' 'powercfg /batteryreport' {
        $o = Join-Path (Get-ScriptsLogDir) 'battery-report.html'
        Invoke-Native 'powercfg.exe' @('/batteryreport', '/output', $o)
        Write-Host ("Report: " + $o) }))
    $c.Add((New-ScriptItem 'energy-report' 'Health reports' 'Energy and sleep diagnostics' 'ReadOnly' $true 'Observes the PC for 15 seconds and writes an HTML report of power problems (devices that block sleep, bad settings).' 'powercfg /energy /duration 15' {
        $o = Join-Path (Get-ScriptsLogDir) 'energy-report.html'
        Invoke-Native 'powercfg.exe' @('/energy', '/duration', '15', '/output', $o)
        Write-Host ("Report: " + $o) }))
    $c.Add((New-ScriptItem 'crash-history' 'Health reports' 'Crash and blue-screen history' 'ReadOnly' $false 'Blue screens (BugCheck) and unexpected shutdowns (Kernel-Power 41) in the last 30 days.' 'Get-WinEvent (System log)' {
        $since = (Get-Date).AddDays(-30)
        $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = $since; Id = 1001, 41 } -ErrorAction SilentlyContinue |
            Where-Object { ($_.Id -eq 41 -and $_.ProviderName -like '*Kernel-Power*') -or ($_.Id -eq 1001 -and $_.ProviderName -like '*WER-SystemErrorReporting*') })
        if (-not $ev.Count) { Write-Host 'No blue screens or unexpected shutdowns in the last 30 days.'; return }
        Show-Table ($ev | ForEach-Object { [pscustomobject]@{ Time = $_.TimeCreated.ToString('yyyy-MM-dd HH:mm'); Event = $(if ($_.Id -eq 41) { 'Unexpected shutdown' } else { 'Blue screen' }); Detail = (($_.Message -split "`r?`n")[0]) } }) 260 }))
    $c.Add((New-ScriptItem 'recent-errors' 'Health reports' 'Errors from the last 7 days' 'ReadOnly' $false 'Critical and error events in the System and Application logs, grouped by source, most frequent first.' 'Get-WinEvent (System, Application; level 1-2)' {
        $since = (Get-Date).AddDays(-7)
        $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'System', 'Application'; Level = 1, 2; StartTime = $since } -ErrorAction SilentlyContinue)
        if (-not $ev.Count) { Write-Host 'No critical or error events in the last 7 days.'; return }
        Write-Host ("{0} event(s). Top sources:" -f $ev.Count)
        Show-Table ($ev | Group-Object ProviderName | Sort-Object Count -Descending | Select-Object -First 25 | ForEach-Object {
            [pscustomobject]@{ Count = $_.Count; Source = $_.Name; Latest = ($_.Group | Sort-Object TimeCreated -Descending | Select-Object -First 1).TimeCreated.ToString('yyyy-MM-dd HH:mm') } }) }))
    $c.Add((New-ScriptItem 'license' 'Health reports' 'Windows activation status' 'ReadOnly' $false 'Shows whether Windows is activated and how (the product key itself is not shown).' 'Get-CimInstance SoftwareLicensingProduct' {
        $names = @{ 0 = 'Unlicensed'; 1 = 'Licensed (activated)'; 2 = 'Out-of-box grace'; 3 = 'Out-of-tolerance grace'; 4 = 'Non-genuine grace'; 5 = 'Notification'; 6 = 'Extended grace' }
        $p = @(Get-CimInstance SoftwareLicensingProduct -Filter "ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f' AND PartialProductKey IS NOT NULL" -ErrorAction Stop)
        Show-Table ($p | ForEach-Object { [pscustomobject]@{ Product = $_.Name; Status = $names[[int]$_.LicenseStatus]; Channel = $_.ProductKeyChannel } }) }))

    # ---- Inventory and analysis (read-only) ------------------------------------
    $c.Add((New-ScriptItem 'sysinfo' 'Inventory' 'Full system information' 'ReadOnly' $false 'Windows version, hardware, memory, BIOS, hotfixes and network adapters (systeminfo).' 'systeminfo' {
        Invoke-Native 'systeminfo.exe' @() }))
    $c.Add((New-ScriptItem 'top-processes' 'Inventory' 'Top processes (CPU and memory)' 'ReadOnly' $false 'The 15 processes using the most memory and the 15 with the most CPU time.' 'Get-Process' {
        $p = @(Get-Process | Where-Object { $_.ProcessName -ne 'Idle' })
        Write-Host 'By memory:'
        Show-Table ($p | Sort-Object WorkingSet64 -Descending | Select-Object -First 15 | ForEach-Object { [pscustomobject]@{ Name = $_.ProcessName; Id = $_.Id; MemoryMB = [math]::Round($_.WorkingSet64 / 1MB); CpuSeconds = [math]::Round([double]$_.CPU, 1) } })
        Write-Host ''
        Write-Host 'By CPU time since start:'
        Show-Table ($p | Sort-Object { [double]$_.CPU } -Descending | Select-Object -First 15 | ForEach-Object { [pscustomobject]@{ Name = $_.ProcessName; Id = $_.Id; CpuSeconds = [math]::Round([double]$_.CPU, 1); MemoryMB = [math]::Round($_.WorkingSet64 / 1MB) } }) }))
    $c.Add((New-ScriptItem 'startup-items' 'Inventory' 'Startup programs' 'ReadOnly' $false 'Everything that starts with Windows or at sign-in (Run keys, Startup folders).' 'Get-CimInstance Win32_StartupCommand' {
        Show-Table (Get-CimInstance Win32_StartupCommand | Sort-Object Name | ForEach-Object { [pscustomobject]@{ Name = $_.Name; User = $_.User; Command = $_.Command } }) 260 }))
    $c.Add((New-ScriptItem 'scheduled-tasks' 'Inventory' 'Non-Microsoft scheduled tasks' 'ReadOnly' $false 'Scheduled tasks created by programs other than Windows, with state and last run. Worth a look for software you forgot about.' 'Get-ScheduledTask' {
        $t = @(Get-ScheduledTask | Where-Object { $_.TaskPath -notlike '\Microsoft\*' })
        Show-Table ($t | ForEach-Object { $i = $_ | Get-ScheduledTaskInfo -ErrorAction SilentlyContinue
            [pscustomobject]@{ Task = ($_.TaskPath + $_.TaskName); State = $_.State; LastRun = $(if ($i -and $i.LastRunTime.Year -gt 2000) { $i.LastRunTime.ToString('yyyy-MM-dd HH:mm') } else { '-' }); Runs = (($_.Actions | ForEach-Object { $_.Execute }) -join '; ') } }) 260 }))
    $c.Add((New-ScriptItem 'services-stopped' 'Inventory' 'Automatic services that are stopped' 'ReadOnly' $false 'Services set to start automatically that are not running. Some stop by design after their job.' 'Get-CimInstance Win32_Service' {
        Show-Table (Get-CimInstance Win32_Service | Where-Object { $_.StartMode -eq 'Auto' -and $_.State -ne 'Running' } | Sort-Object DisplayName | ForEach-Object { [pscustomobject]@{ Service = $_.Name; Display = $_.DisplayName; State = $_.State; ExitCode = $_.ExitCode } }) 220 }))
    $c.Add((New-ScriptItem 'drivers' 'Inventory' 'Drivers (oldest and unsigned first)' 'ReadOnly' $false 'Signed driver list with version and date. Unsigned drivers and drivers older than 3 years are listed first.' 'Get-CimInstance Win32_PnPSignedDriver' {
        $d = @(Get-CimInstance Win32_PnPSignedDriver | Where-Object { $_.DeviceName -and $_.DriverDate })
        $old = (Get-Date).AddYears(-3)
        Show-Table ($d | Sort-Object @{ Expression = { if ($_.IsSigned) { 1 } else { 0 } } }, DriverDate | Select-Object -First 40 | ForEach-Object {
            [pscustomobject]@{ Device = $_.DeviceName; Maker = $_.Manufacturer; Version = $_.DriverVersion; Date = $_.DriverDate.ToString('yyyy-MM-dd'); Signed = $_.IsSigned; Old = ($_.DriverDate -lt $old) } }) 220
        Write-Host ("{0} drivers in total; the 40 most noteworthy are shown." -f $d.Count) }))
    $c.Add((New-ScriptItem 'open-ports' 'Inventory' 'Listening ports and their programs' 'ReadOnly' $false 'Which program listens for incoming connections on which port. Useful to spot something unexpected.' 'Get-NetTCPConnection -State Listen' {
        $pr = @{}; foreach ($p in Get-Process) { $pr[[int]$p.Id] = $p.ProcessName }
        Show-Table (Get-NetTCPConnection -State Listen | Sort-Object LocalPort | ForEach-Object {
            [pscustomobject]@{ Port = $_.LocalPort; Address = $_.LocalAddress; Program = $pr[[int]$_.OwningProcess]; Pid = $_.OwningProcess } }) }))
    $c.Add((New-ScriptItem 'hosts-proxy' 'Inventory' 'Hosts file and proxy check' 'ReadOnly' $false 'Shows custom lines in the hosts file and any proxy setting. Unexpected entries can redirect websites.' 'type hosts; netsh winhttp show proxy' {
        $h = Join-Path $env:windir 'System32\drivers\etc\hosts'
        $lines = @(Get-Content -LiteralPath $h -ErrorAction Stop | Where-Object { $_.Trim() -and -not $_.Trim().StartsWith('#') })
        if ($lines.Count) { Write-Host 'Active hosts file entries:'; $lines | ForEach-Object { Write-Host ('  ' + $_) } } else { Write-Host 'Hosts file has no custom entries (normal).' }
        Write-Host ''
        Write-Host 'System (WinHTTP) proxy:'; Invoke-Native 'netsh.exe' @('winhttp', 'show', 'proxy')
        $ie = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
        Write-Host ''
        Write-Host ("User proxy enabled: {0}  Server: {1}  Auto-config script: {2}" -f $ie.ProxyEnable, $ie.ProxyServer, $ie.AutoConfigURL) }))
    $c.Add((New-ScriptItem 'winget-upgrades' 'Inventory' 'Programs with updates (winget)' 'ReadOnly' $false 'Lists programs that have a newer version. Only lists; installs nothing. You can then tick programs in the result and update them (asks first).' 'winget upgrade' {
        $r = Get-WingetUpgrades
        foreach ($l in @(Get-WingetCleanLines $r.Text)) { if ($l.Trim()) { Write-Host $l } }
        # Structured rows for the result's Update buttons (1.12.0). The page itself stays plain text.
        Save-CatalogResult 'Upgrades.json' ([pscustomobject]@{ Finished = (Get-Date).ToString('o'); Rows = @($r.Rows) }) }))
    $c.Add((New-ScriptItem 'apps-export' 'Inventory' 'Export installed programs to CSV' 'ReadOnly' $false 'Writes a CSV of installed programs (name, version, publisher, size) to Logs\Scripts. Handy before a reset.' 'Read Uninstall registry keys' {
        $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
        $a = @(Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -and -not $_.SystemComponent } |
            Sort-Object DisplayName | Select-Object @{ n = 'Name'; e = { $_.DisplayName } }, @{ n = 'Version'; e = { $_.DisplayVersion } }, Publisher, @{ n = 'SizeMB'; e = { [math]::Round([double]$_.EstimatedSize / 1024, 1) } })
        $o = Join-Path (Get-ScriptsLogDir) ('Programs-' + (Get-Date -Format 'yyyyMMdd-HHmm') + '.csv')
        $a | Export-Csv -LiteralPath $o -NoTypeInformation -Encoding UTF8
        Write-Host ("{0} programs written to {1}" -f $a.Count, $o) }))

    # ---- Optimize (safe, supported commands; no registry edits, no service changes) ----
    $c.Add((New-ScriptItem 'optimize-advice' 'Optimize' 'Optimization advisor' 'ReadOnly' $false 'Checks power plan, free space, uptime, pending restart, SSD TRIM, startup load, memory, hibernation file and page file, then lists what is worth doing and which button does it. Changes nothing.' 'powercfg, fsutil, CIM (read only)' {
        $tips = 0
        $say = { param($ok, $text) Write-Host ('[{0}] {1}' -f $(if ($ok) { 'OK ' } else { 'TIP' }), $text); if (-not $ok) { $script:adviceTips++ } }
        $script:adviceTips = 0
        $plan = (& powercfg.exe /getactivescheme 2>&1 | Out-String)
        $g = [regex]::Match($plan, '[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}').Value.ToLowerInvariant()
        if ($g -eq 'a1841308-3541-4fab-bc81-f71556f20b4a') { & $say $false 'Power plan is Power saver, which slows the CPU. Use "Power plan: Balanced" (or High performance) in this group.' }
        elseif ($g) { & $say $true ('Power plan: ' + ($plan -replace '^.*\((.*)\).*$', '$1').Trim()) }
        $v = Get-Volume -DriveLetter C -ErrorAction SilentlyContinue
        if ($v) { $pct = 100.0 * $v.SizeRemaining / $v.Size; & $say ($pct -ge 15) ('C: has {0:N0}% ({1:N0} GB) free.{2}' -f $pct, ($v.SizeRemaining / 1GB), $(if ($pct -lt 15) { ' Low free space slows Windows and SSD writes: use Clean up and "Clean up component store".' } else { '' })) }
        $os = Get-CimInstance Win32_OperatingSystem
        $days = ((Get-Date) - $os.LastBootUpTime).TotalDays
        & $say ($days -lt 14) ('Last full restart {0:N0} day(s) ago.{1}' -f $days, $(if ($days -ge 14) { ' Restart to clear memory leaks and finish updates (Fast Startup can hide this: use Restart, not Shut down).' } else { '' }))
        $pend = $false
        foreach ($k in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending', 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')) { if (Test-Path -LiteralPath $k) { $pend = $true } }
        & $say (-not $pend) $(if ($pend) { 'A restart is pending to finish an update.' } else { 'No restart pending.' })
        try {
            $fs = (& fsutil.exe behavior query DisableDeleteNotify 2>&1 | Out-String)
            $m = [regex]::Match($fs, 'DisableDeleteNotify\s*=\s*(\d)')
            if ($m.Success) { & $say ($m.Groups[1].Value -eq '0') $(if ($m.Groups[1].Value -eq '0') { 'SSD TRIM is enabled.' } else { 'SSD TRIM looks disabled (check "fsutil behavior query DisableDeleteNotify").' }) }
        } catch {}
        $st = @(Get-CimInstance Win32_StartupCommand -ErrorAction SilentlyContinue).Count
        & $say ($st -le 15) ('{0} program(s) start with Windows.{1}' -f $st, $(if ($st -gt 15) { ' Review them with "Startup programs" and Settings, Apps, Startup.' } else { '' }))
        $freePct = 100.0 * $os.FreePhysicalMemory / $os.TotalVisibleMemorySize
        & $say ($freePct -ge 15) ('Memory: {0:N1} GB of {1:N1} GB free ({2:N0}%).{3}' -f ($os.FreePhysicalMemory / 1MB), ($os.TotalVisibleMemorySize / 1MB), $freePct, $(if ($freePct -lt 15) { ' Close big programs; see "Top processes".' } else { '' }))
        $hib = Get-Item -LiteralPath 'C:\hiberfil.sys' -Force -ErrorAction SilentlyContinue
        if ($hib) { & $say ($hib.Length -lt 8GB) ('Hibernation file is {0:N1} GB. (Optional: "powercfg /hibernate off" in an administrator terminal frees it but disables hibernate and Fast Startup.)' -f ($hib.Length / 1GB)) }
        $pf = @(Get-CimInstance Win32_PageFileUsage -ErrorAction SilentlyContinue)
        if ($pf.Count) { & $say $true ('Page file: {0} MB in use of {1} MB (system managed is best; leave it).' -f ($pf | Measure-Object CurrentUsage -Sum).Sum, ($pf | Measure-Object AllocatedBaseSize -Sum).Sum) }
        Write-Host ''
        Write-Host ('{0} suggestion(s). Nothing was changed.' -f $script:adviceTips) }))
    $c.Add((New-ScriptItem 'power-balanced' 'Optimize' 'Power plan: Balanced' 'Changes' $false 'Switches the active power plan to Balanced (the Windows default). Undo by choosing another plan in Settings, System, Power.' 'powercfg /setactive SCHEME_BALANCED' {
        Invoke-Native 'powercfg.exe' @('/setactive', 'SCHEME_BALANCED'); Invoke-Native 'powercfg.exe' @('/getactivescheme') }))
    $c.Add((New-ScriptItem 'power-high' 'Optimize' 'Power plan: High performance' 'Changes' $false 'Switches to High performance if this PC has that plan: faster response, more power and heat. Undo with "Power plan: Balanced". Some laptops only offer Balanced.' 'powercfg /setactive SCHEME_MIN' {
        & powercfg.exe /setactive SCHEME_MIN 2>&1 | ForEach-Object { Write-Host ([string]$_) }
        if ($LASTEXITCODE -ne 0) { throw 'This PC has no High performance plan (modern laptops often hide it). Use Balanced.' }
        Invoke-Native 'powercfg.exe' @('/getactivescheme') }))
    $c.Add((New-ScriptItem 'volume-analyze' 'Optimize' 'Analyze drive C: (fragmentation / TRIM)' 'ReadOnly' $true 'Reports whether C: would benefit from optimization. Analyze only.' 'Optimize-Volume -DriveLetter C -Analyze -Verbose' {
        Optimize-Volume -DriveLetter C -Analyze -Verbose 4>&1 | ForEach-Object { Write-Host ([string]$_) } }))
    $c.Add((New-ScriptItem 'retrim-ssd' 'Optimize' 'Re-TRIM SSD (C:)' 'Changes' $true 'Tells the SSD which blocks are free (Windows does this weekly anyway). Safe; takes seconds. Only for SSDs.' 'Optimize-Volume -DriveLetter C -ReTrim -Verbose' {
        $pd = @(Get-PhysicalDisk | Where-Object { $_.MediaType -eq 'SSD' })
        if (-not $pd.Count) { throw 'No SSD found; re-trim is only for SSDs.' }
        Optimize-Volume -DriveLetter C -ReTrim -Verbose 4>&1 | ForEach-Object { Write-Host ([string]$_) } }))
    $c.Add((New-ScriptItem 'delivery-cache' 'Optimize' 'Clear Delivery Optimization cache' 'Changes' $true 'Deletes the cached Windows and Store update files that Windows keeps to share with other PCs. They download again if needed. Uses the supported Windows command; does not change update settings.' 'Delete-DeliveryOptimizationCache -Force' {
        $before = 0; try { $before = (Get-DeliveryOptimizationStatus -ErrorAction Stop | Measure-Object FileSize -Sum).Sum } catch {}
        Delete-DeliveryOptimizationCache -Force -ErrorAction Stop
        Write-Host ('Cache cleared (was about {0:N0} MB of tracked files).' -f ([double]$before / 1MB)) }))
    $c.Add((New-ScriptItem 'crash-dumps' 'Optimize' 'Remove old crash dumps' 'Changes' $true 'Deletes only MEMORY.DMP and the *.dmp files in C:\Windows\Minidump (blue-screen dumps, often hundreds of MB). Keep them if you are still diagnosing a crash. Sizes are printed first.' 'del C:\Windows\MEMORY.DMP, C:\Windows\Minidump\*.dmp' {
        $files = @()
        $m = Join-Path $env:windir 'MEMORY.DMP'; if (Test-Path -LiteralPath $m) { $files += Get-Item -LiteralPath $m -Force }
        $d = Join-Path $env:windir 'Minidump'; if (Test-Path -LiteralPath $d) { $files += @(Get-ChildItem -LiteralPath $d -Filter '*.dmp' -File -Force) }
        if (-not $files.Count) { Write-Host 'No crash dumps found.'; return }
        $files | ForEach-Object { Write-Host ('{0,10:N1} MB  {1}' -f ($_.Length / 1MB), $_.FullName) }
        $freed = 0; foreach ($f in $files) { try { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop; $freed += $f.Length } catch { Write-Host ('Skipped (in use): ' + $f.FullName) } }
        Write-Host ('Freed {0:N1} MB.' -f ($freed / 1MB)) }))
    $c.Add((New-ScriptItem 'memory-status' 'Optimize' 'Memory and page file status' 'ReadOnly' $false 'RAM total/free, commit charge, page file use and the 10 biggest memory users.' 'Get-CimInstance Win32_OperatingSystem, Get-Process' {
        $os = Get-CimInstance Win32_OperatingSystem
        Write-Host ('RAM: {0:N1} GB total, {1:N1} GB free' -f ($os.TotalVisibleMemorySize / 1MB), ($os.FreePhysicalMemory / 1MB))
        Write-Host ('Virtual memory: {0:N1} GB total, {1:N1} GB free' -f ($os.TotalVirtualMemorySize / 1MB), ($os.FreeVirtualMemory / 1MB))
        Show-Table (Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 10 | ForEach-Object { [pscustomobject]@{ Name = $_.ProcessName; MemoryMB = [math]::Round($_.WorkingSet64 / 1MB); Id = $_.Id } }) }))

    # ---- Network fixes (used by the Wi-Fi page) ---------------------------------
    $c.Add((New-ScriptItem 'renew-ip' 'Network' 'Renew IP address' 'Changes' $true 'Releases and renews the IP address from the router. Connection drops for a few seconds.' 'ipconfig /release; ipconfig /renew' {
        Invoke-Native 'ipconfig.exe' @('/release'); Invoke-Native 'ipconfig.exe' @('/renew') }))
    $c.Add((New-ScriptItem 'restart-wifi' 'Network' 'Restart Wi-Fi adapter' 'Changes' $true 'Turns the Wi-Fi adapter off and on. Connection drops for a few seconds.' 'Restart-NetAdapter (Wi-Fi adapters only)' {
        $a = @(Get-NetAdapter -Physical -ErrorAction Stop | Where-Object { $_.PhysicalMediaType -eq 'Native 802.11' -or $_.PhysicalMediaType -like '*802.11*' })
        if (-not $a.Count) { throw 'No Wi-Fi adapter found.' }
        foreach ($x in $a) { Write-Host ("Restarting " + $x.Name); Restart-NetAdapter -Name $x.Name -Confirm:$false -ErrorAction Stop }
        Write-Host 'Done.' }))
    $c.Add((New-ScriptItem 'reset-netstack' 'Network' 'Reset network stack (Winsock + IP)' 'Changes' $true 'Resets Winsock and the TCP/IP stack to defaults. Fixes deep connection problems. Needs a restart; custom VPN or proxy filters may need reinstalling.' 'netsh winsock reset; netsh int ip reset' {
        Invoke-Native 'netsh.exe' @('winsock', 'reset'); Invoke-Native 'netsh.exe' @('int', 'ip', 'reset')
        Write-Host 'Restart Windows to finish the reset.' }))
    $c.Add((New-ScriptItem 'wlan-report' 'Network' 'Wi-Fi history report (3 days)' 'ReadOnly' $true 'Creates Windows'' own HTML report of Wi-Fi connects, disconnects and their reasons.' 'netsh wlan show wlanreport' {
        Invoke-Native 'netsh.exe' @('wlan', 'show', 'wlanreport')
        $r = Join-Path $env:ProgramData 'Microsoft\Windows\WlanReport\wlan-report-latest.html'
        Write-Host ("Report: " + $r) }))
    $c.ToArray()
}

function Get-ScriptById([string]$Id) {
    @(Get-ScriptCatalog | Where-Object { $_.Id -ceq $Id }) | Select-Object -First 1
}

# Runs one catalog entry. Refuses unknown ids and admin scripts in a non-elevated process.
# A catalog script may save structured rows next to its output (the task folder), so the result
# window can offer actions on exact ids instead of parsing display text.
$script:CatalogResultFolder = ''
function Save-CatalogResult([string]$FileName, $Object) {
    if (-not $script:CatalogResultFolder) { return }
    if ($FileName -notmatch '^[A-Za-z]+\.json$') { throw "Bad result file name: $FileName" }
    ConvertTo-Json -InputObject $Object -Depth 6 | Set-Content -LiteralPath (Join-Path $script:CatalogResultFolder $FileName) -Encoding UTF8
}

function Invoke-CatalogScript([string]$Id, [string]$ResultFolder = '') {
    $script:CatalogResultFolder = $(if ($ResultFolder -and (Test-Path -LiteralPath $ResultFolder -PathType Container)) { $ResultFolder } else { '' })
    $s = Get-ScriptById $Id
    if (-not $s) { throw "Unknown script id: $Id" }
    if ($s.Admin -and -not (Test-IsAdmin)) { throw "'$($s.Name)' needs administrator rights." }
    Write-Host ("== {0} ({1}{2}) ==" -f $s.Name, $s.Risk, $(if ($s.Admin) { ', administrator' } else { '' }))
    Write-Host ("Command: " + $s.Command)
    & $s.Body
    Write-Host ''
    Write-Host ("Finished: " + $s.Name)
}
