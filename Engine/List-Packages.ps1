#requires -Version 5.1
# Worker entry point: Packages page. Read-only: reads folders, runs no package tool.
[CmdletBinding()]param([string]$ResultFolder)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Common.ps1"
. "$PSScriptRoot\Packages.ps1"
$say = { param($m) Write-Host ("{0}  {1}" -f (Get-Date -Format 'HH:mm:ss'), $m) }
$s = Get-PccSettings
& $say 'Reading installed packages (read-only; no package tool is run).'
$rows = @(Get-PackageInventory -ProjectRoots @($s.ActiveProjectRoots) -DevRoot $s.DevRoot -Progress $say)
if ($ResultFolder) { Save-Json $rows (Join-Path $ResultFolder 'Packages.json') }
$by = $rows | Group-Object Ecosystem | Sort-Object Count -Descending
foreach ($g in $by) { & $say ("{0}: {1} package(s)" -f $g.Name, $g.Count) }
& $say ("Done: {0} packages found. Nothing was changed." -f $rows.Count)
