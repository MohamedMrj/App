#requires -Version 5.1
# Worker entry point: Dev tools -> Check environment. Read-only.
[CmdletBinding()]param([string]$ResultFolder)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Common.ps1"
. "$PSScriptRoot\EnvCheck.ps1"
Write-Host 'Checking the development environment. Nothing is changed or installed.'
$rows = @(Get-EnvCheck)
if ($ResultFolder) { Save-Json $rows (Join-Path $ResultFolder 'EnvCheck.json') }
Write-CheckCache 'Environment' $rows
foreach ($r in $rows) { Write-Host ('[{0}] {1}: {2}' -f $r.Status, $r.Item, $r.Detail) }
$warn = @($rows | Where-Object { $_.Status -eq 'Warning' }).Count
Write-Host ("Result: {0} worth a look." -f $warn)
