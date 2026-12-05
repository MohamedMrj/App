#requires -Version 5.1
# Read-only system health check: disks, protection, updates, restart state, startup apps.
# Needs no administrator rights. A check that cannot be read says "Unavailable" - never "OK".
# ASCII-only on purpose.

function New-HealthRow([string]$Area, [string]$Item, [string]$Status, [string]$Detail) {
    [pscustomobject]@{ Area = $Area; Item = $Item; Status = $Status; Detail = $Detail }
}

# Pure rules (unit-tested): age in days -> status.
function Get-AgeStatus([double]$Days, [double]$WarnDays, [double]$BadDays) {
    if ($Days -ge $BadDays) { return 'Attention' }
    if ($Days -ge $WarnDays) { return 'Warning' }
    'OK'
}

function Get-DiskHealthRows {
    try {
        foreach ($d in @(Get-PhysicalDisk -ErrorAction Stop)) {
            $s = if ($d.HealthStatus -eq 'Healthy') { 'OK' } elseif ($d.HealthStatus -eq 'Warning') { 'Warning' } else { 'Attention' }
            New-HealthRow 'Disks' $d.FriendlyName $s ("{0} {1:N0} GB, health {2}, status {3}" -f $d.MediaType, ($d.Size / 1GB), $d.HealthStatus, $d.OperationalStatus)
        }
    } catch { New-HealthRow 'Disks' 'Disk health' 'Unavailable' $_.Exception.Message }
}

function Get-ProtectionRows {
    try {
        $m = Get-MpComputerStatus -ErrorAction Stop
        $s = if ($m.AntivirusEnabled -and $m.RealTimeProtectionEnabled) { 'OK' } else { 'Attention' }
        New-HealthRow 'Protection' 'Microsoft Defender' $s ("Antivirus on: {0}, real-time protection on: {1}" -f $m.AntivirusEnabled, $m.RealTimeProtectionEnabled)
        $age = ((Get-Date) - $m.AntivirusSignatureLastUpdated).TotalDays
        New-HealthRow 'Protection' 'Virus definitions' (Get-AgeStatus $age 3 14) ("Updated {0:N0} day(s) ago" -f $age)
    } catch { New-HealthRow 'Protection' 'Microsoft Defender' 'Unavailable' 'Not readable (another antivirus may manage this PC).' }
    try {
        $off = @(Get-NetFirewallProfile -ErrorAction Stop | Where-Object { -not $_.Enabled })
        if ($off.Count) { New-HealthRow 'Protection' 'Firewall' 'Attention' ("Off for: " + (($off | ForEach-Object { $_.Name }) -join ', ')) }
        else { New-HealthRow 'Protection' 'Firewall' 'OK' 'On for all network types' }
    } catch { New-HealthRow 'Protection' 'Firewall' 'Unavailable' $_.Exception.Message }
}

function Get-UpdateRows {
    try {
        $h = @(Get-HotFix -ErrorAction Stop | Where-Object { $_.InstalledOn } | Sort-Object { $_.InstalledOn } -Descending | Select-Object -First 1)
        if ($h.Count) {
            $age = ((Get-Date) - $h[0].InstalledOn).TotalDays
            New-HealthRow 'Updates' 'Last Windows update' (Get-AgeStatus $age 45 90) ("{0} installed {1:N0} day(s) ago" -f $h[0].HotFixID, $age)
        } else { New-HealthRow 'Updates' 'Last Windows update' 'Unavailable' 'No update history found.' }
    } catch { New-HealthRow 'Updates' 'Last Windows update' 'Unavailable' $_.Exception.Message }
    $pending = $false
    foreach ($k in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending', 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')) {
        if (Test-Path -LiteralPath $k) { $pending = $true }
    }
    New-HealthRow 'Updates' 'Restart needed' $(if ($pending) { 'Warning' } else { 'OK' }) $(if ($pending) { 'Windows is waiting for a restart to finish an update.' } else { 'No restart is pending.' })
}

function Get-UptimeRows {
    try {
        $b = (Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).LastBootUpTime
        $days = ((Get-Date) - $b).TotalDays
        New-HealthRow 'System' 'Time since restart' (Get-AgeStatus $days 14 45) ("{0:N1} day(s). Windows Fast Startup can make this look longer than it is." -f $days)
    } catch { New-HealthRow 'System' 'Time since restart' 'Unavailable' $_.Exception.Message }
}

function Get-StartupRows {
    try {
        $items = @(Get-CimInstance Win32_StartupCommand -ErrorAction Stop)
        $s = if ($items.Count -gt 20) { 'Warning' } else { 'OK' }
        New-HealthRow 'Startup' 'Programs that start with Windows' $s ("{0} item(s)" -f $items.Count)
        foreach ($i in ($items | Sort-Object Name)) { New-HealthRow 'Startup' $i.Name 'Info' ([string]$i.Command) }
    } catch { New-HealthRow 'Startup' 'Startup programs' 'Unavailable' $_.Exception.Message }
}

function Get-SystemHealth {
    @(Get-DiskHealthRows) + @(Get-ProtectionRows) + @(Get-UpdateRows) + @(Get-UptimeRows) + @(Get-StartupRows)
}

# Which harmless fix a row points to (1.12.0; the result window shows one button per fix that applies).
# Only rows that are not OK get a fix. Fix ids: security | update | disk-scan | startup | '' (none).
# Nothing here changes anything: each fix only opens a Windows page, the Startup page or a catalog script
# that keeps its own confirmation.
function Get-HealthFixId($Row) {
    if ($null -eq $Row -or $Row.Status -in @('OK', 'Info')) { return '' }
    switch ([string]$Row.Area) {
        'Protection' { return 'security' }
        'Updates'    { return 'update' }
        'Disks'      { return 'disk-scan' }
        'Startup'    { return 'startup' }
    }
    ''
}
