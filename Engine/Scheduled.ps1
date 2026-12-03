#requires -Version 5.1
# Automatic storage check through Windows Task Scheduler (no service, no admin rights).
# The task runs as the current user, only while that user is signed in, and only ever starts
# Run-Scheduled.ps1 from this app. Only the one task this app created can be changed or removed.
# ASCII-only on purpose.

$script:ScheduleFolder = '\PCControlCenter\'
$script:ScheduleName = 'Storage check'

# Pure validation (unit-tested). Returns an error text, or '' when the spec is fine.
function Test-ScheduleSpec([string]$Frequency, [string]$Day, [string]$Time) {
    if ($Frequency -notin @('Daily', 'Weekly')) { return 'Choose Daily or Weekly.' }
    if ($Time -notmatch '^([01]?\d|2[0-3]):[0-5]\d$') { return 'Enter the time as HH:MM, for example 12:30.' }
    if ($Frequency -eq 'Weekly' -and $Day -notin @('Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday')) { return 'Choose a weekday.' }
    ''
}

# Pure alert rules (unit-tested): warn under either threshold.
function Get-FreeSpaceAlerts($Drives, [double]$MinPercent = 15, [double]$MinGB = 30) {
    foreach ($d in @($Drives)) {
        if ($null -eq $d -or [double]$d.TotalBytes -le 0) { continue }
        $pct = [double]$d.FreeBytes / [double]$d.TotalBytes * 100
        $gb = [double]$d.FreeBytes / 1GB
        if ($pct -lt $MinPercent -or $gb -lt $MinGB) {
            ("Drive {0}: only {1:N0} GB free ({2:N0}% of {3:N0} GB)." -f $d.Drive, $gb, $pct, ([double]$d.TotalBytes / 1GB))
        }
    }
}

function Get-ScheduleInfo {
    param([string]$Folder = $script:ScheduleFolder, [string]$Name = $script:ScheduleName)
    $r = [pscustomobject]@{ Registered = $false; Enabled = $false; NextRun = $null; LastRun = $null; LastResult = $null; Summary = 'Off'; Full = $false }
    try {
        $t = Get-ScheduledTask -TaskPath $Folder -TaskName $Name -ErrorAction Stop
        $i = Get-ScheduledTaskInfo -InputObject $t -ErrorAction Stop
        $r.Registered = $true; $r.Enabled = ($t.State -ne 'Disabled'); $r.Full = ([string]$t.Actions[0].Arguments -match ' -Full\b')
        if ($i.NextRunTime -and $i.NextRunTime.Year -gt 2000) { $r.NextRun = $i.NextRunTime }
        if ($i.LastRunTime -and $i.LastRunTime.Year -gt 2000) { $r.LastRun = $i.LastRunTime; $r.LastResult = $i.LastTaskResult }
        $r.Summary = if ($r.Enabled) { 'On' } else { 'Paused' }
    } catch { }
    $r
}

function Register-StorageSchedule {
    param(
        [Parameter(Mandatory)][string]$Frequency, [string]$Day = 'Monday', [Parameter(Mandatory)][string]$Time,
        [Parameter(Mandatory)][string]$ScriptPath, [switch]$Full,
        [string]$Folder = $script:ScheduleFolder, [string]$Name = $script:ScheduleName
    )
    $err = Test-ScheduleSpec $Frequency $Day $Time
    if ($err) { throw $err }
    if (-not (Test-Path -LiteralPath $ScriptPath -PathType Leaf)) { throw "Script not found: $ScriptPath" }
    $at = [datetime]::ParseExact($Time, 'H:mm', [Globalization.CultureInfo]::InvariantCulture)
    $trigger = if ($Frequency -eq 'Daily') { New-ScheduledTaskTrigger -Daily -At $at } else { New-ScheduledTaskTrigger -Weekly -DaysOfWeek $Day -At $at }
    $arg = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $ScriptPath + '"' + $(if ($Full) { ' -Full' } else { '' })
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $arg
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Hours 2)
    $principal = New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel Limited
    $desc = 'PC Control Center: read-only storage check, keeps the newest checks, warns when space runs low. Remove it in the app (Settings) or here.'
    [void](Register-ScheduledTask -TaskPath $Folder -TaskName $Name -Trigger $trigger -Action $action -Settings $settings -Principal $principal -Description $desc -Force)
}

function Unregister-StorageSchedule {
    param([string]$Folder = $script:ScheduleFolder, [string]$Name = $script:ScheduleName)
    # Fixed names only: this app never touches other scheduled tasks.
    if (-not $Folder.TrimEnd('\').StartsWith('\PCControlCenter', 'OrdinalIgnoreCase')) { throw 'Refusing to remove a task outside the PCControlCenter folder.' }
    Unregister-ScheduledTask -TaskPath $Folder -TaskName $Name -Confirm:$false -ErrorAction Stop
}

function Get-LastScheduledResult {
    $p = Join-Path (Get-ManagementRoot) 'Logs\Scheduled\Last.json'
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { return $null }
    try { ConvertFrom-Json -InputObject (Get-Content -LiteralPath $p -Raw) } catch { $null }
}
