#requires -Version 5.1
# Started by Task Scheduler. Runs a quick (C: only) or, with -Full, a full (all connected drives) storage check, tidies old checks with the
# normal retention rules, looks at free space and writes Logs\Scheduled\Last.json.
# A balloon notification appears only when something needs attention. Nothing else is changed.
[CmdletBinding()]param([switch]$NoNotify, [switch]$SkipAudit, [switch]$Full)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Common.ps1"
. "$PSScriptRoot\Scheduled.ps1"
. "$PSScriptRoot\Dependencies.ps1"
. "$PSScriptRoot\EnvCheck.ps1"
$root = Get-ManagementRoot
$outDir = Join-Path $root 'Logs\Scheduled'
New-Item -ItemType Directory -Path $outDir -Force | Out-Null
$result = [ordered]@{ Started = (Get-Date).ToString('o'); Finished = ''; Outcome = 'Failed'; Alerts = @(); Message = ''; Removed = 0 }
try {
    $auditRoot = Join-Path $root 'Logs\Audits'
    New-Item -ItemType Directory -Path $auditRoot -Force | Out-Null
    if (-not $SkipAudit) {
        if ($Full) { & "$PSScriptRoot\Audit-PC.ps1" -ReportRoot $auditRoot | Out-Null } else { & "$PSScriptRoot\Audit-PC.ps1" -LocalOnly -ReportRoot $auditRoot | Out-Null }
    }
    # Same retention as the Settings button: newest 10, the first one and named checks stay.
    $named = @()
    $labels = Join-Path $root 'Configuration\AuditLabels.json'
    if (Test-Path -LiteralPath $labels) { $d = ConvertFrom-Json -InputObject (Get-Content -LiteralPath $labels -Raw); if ($null -ne $d) { $named = @($d.PSObject.Properties | ForEach-Object { $_.Name }) } }
    $plan = @(Get-AuditPrunePlan $auditRoot 10 $named)
    if ($plan.Count) { $r = Remove-AuditRuns $plan $auditRoot; $result.Removed = $r.Removed }
    try { . "$PSScriptRoot\Retention.ps1"; $lr = Invoke-LogRetention $root 10 $named; $result.Removed += [int]$lr.Removed } catch { }
    $s = Get-PccSettings
    $alerts = @(Get-FreeSpaceAlerts @(Get-DriveSnapshot -LocalOnly:(-not $Full)) $s.AlertFreePercent $s.AlertFreeGB)
    $result.Alerts = $alerts
    # Refresh the read-only environment and dependency results (feeds Home and Apps). A failure here never fails the storage check.
    try {
        Write-CheckCache 'Dependencies' @(Get-ProjectDependencies -ProjectRoots @((Get-DependencyScanRoots $s $Full).Roots) -DevRoot $s.DevRoot) @{ ExternalIncluded = [bool]($Full -and (Test-ExternalDrive -NoCache)) }
        Write-CheckCache 'Environment' @(Get-EnvCheck)
    } catch { }
    $result.Outcome = 'Succeeded'
    $result.Message = if ($alerts.Count) { $alerts -join ' ' } else { 'Storage check finished. Free space is fine.' }
} catch {
    $result.Message = $_.Exception.Message
}
$result.Finished = (Get-Date).ToString('o')
Save-Json ([pscustomobject]$result) (Join-Path $outDir 'Last.json')
if (-not $NoNotify -and ($result.Outcome -ne 'Succeeded' -or @($result.Alerts).Count)) {
    try {
        Add-Type -AssemblyName System.Windows.Forms, System.Drawing
        $n = New-Object Windows.Forms.NotifyIcon
        $n.Icon = [Drawing.SystemIcons]::Information; $n.Visible = $true
        $n.BalloonTipTitle = 'PC Control Center'
        $n.BalloonTipText = if ($result.Outcome -ne 'Succeeded') { 'The automatic storage check did not finish. Open PC Control Center for details.' } else { ($result.Alerts -join ' ') }
        $n.ShowBalloonTip(10000)
        Start-Sleep -Seconds 11
        $n.Visible = $false; $n.Dispose()
    } catch { }
}
if ($result.Outcome -ne 'Succeeded') { exit 1 }
