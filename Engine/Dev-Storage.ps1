#requires -Version 5.1
# Worker entry point for Dev tools -> Measure dev storage. Read-only.
[CmdletBinding()]param([string]$ResultFolder)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Common.ps1"
. "$PSScriptRoot\DevStorage.ps1"
$say = { param($m) Write-Host ("{0}  {1}" -f (Get-Date -Format 'HH:mm:ss'), $m) }
& $say 'Measuring development storage. Nothing is changed.'
$rows = @(Get-DevStorageReport -Progress $say)
if ($ResultFolder) { Save-Json $rows (Join-Path $ResultFolder 'DevStorage.json') }
foreach ($r in ($rows | Sort-Object { $_.Bytes } -Descending)) {
    & $say ('{0,-26} {1,10:N1} MB  {2,8} files  {3}  [{4}]' -f $r.Name, ($r.Bytes / 1MB), $r.Files, $r.Path, $r.Status)
}
& $say ('Total measured: {0:N2} GB' -f (([long]($rows | ForEach-Object { $_.Bytes } | Measure-Object -Sum).Sum) / 1GB))
