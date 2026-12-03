#requires -Version 5.1
# Worker entry point: System -> Health check. Read-only.
[CmdletBinding()]param([string]$ResultFolder)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Common.ps1"
. "$PSScriptRoot\SystemHealth.ps1"
Write-Host 'Checking system health. Nothing is changed and no administrator rights are used.'
$rows = @(Get-SystemHealth)
if ($ResultFolder) { Save-Json $rows (Join-Path $ResultFolder 'SystemHealth.json') }
foreach ($r in $rows) { Write-Host ('[{0}] {1}: {2} - {3}' -f $r.Status, $r.Area, $r.Item, $r.Detail) }
$bad = @($rows | Where-Object { $_.Status -eq 'Attention' }).Count
$warn = @($rows | Where-Object { $_.Status -eq 'Warning' }).Count
Write-Host ("Result: {0} need attention, {1} worth a look." -f $bad, $warn)
