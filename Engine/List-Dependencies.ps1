#requires -Version 5.1
# Worker entry point: Projects -> What projects depend on. Read-only: reads project files, runs no tool.
[CmdletBinding()]param([string]$ResultFolder)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Common.ps1"
. "$PSScriptRoot\Dependencies.ps1"
$say = { param($m) Write-Host ("{0}  {1}" -f (Get-Date -Format 'HH:mm:ss'), $m) }
$s = Get-PccSettings
& $say 'Reading project files (read-only; no tool is run, nothing is changed).'
$rows = @(Get-ProjectDependencies -ProjectRoots @($s.ActiveProjectRoots) -DevRoot $s.DevRoot -Progress $say)
if ($ResultFolder) { Save-Json $rows (Join-Path $ResultFolder 'Dependencies.json') }
$bad = @($rows | Where-Object { $_.Status -in @('Broken', 'Missing') }).Count
$note = @($rows | Where-Object { $_.Status -eq 'Note' }).Count
& $say ("Done: {0} dependencies in {1} project(s). {2} broken or missing, {3} worth knowing." -f $rows.Count, @($rows | ForEach-Object { $_.Project } | Select-Object -Unique).Count, $bad, $note)
