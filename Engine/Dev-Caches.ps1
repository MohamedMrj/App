#requires -Version 5.1
# Worker entry point: Dev tools -> Clean dev caches. Preview is read-only.
[CmdletBinding()]
param(
    [ValidateSet('Preview','Clean')][string]$Action = 'Preview',
    [string[]]$Ids = @(),
    [string]$ResultFolder
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Common.ps1"
. "$PSScriptRoot\DevStorage.ps1"
. "$PSScriptRoot\DevCaches.ps1"
$say = { param($m) Write-Host ("{0}  {1}" -f (Get-Date -Format 'HH:mm:ss'), $m) }
if ($Action -eq 'Preview') {
    & $say 'Checking developer caches. Nothing is changed.'
    $plan = @(Get-DevCachePlan -Progress $say)
    if ($ResultFolder) { Save-Json $plan (Join-Path $ResultFolder 'DevCaches.json') }
    foreach ($p in $plan) { & $say ('{0,-30} {1,9:N0} MB  {2}  {3}' -f $p.Name, ($p.Bytes / 1MB), $p.Status, $p.CacheDir) }
    return
}
if ($Ids.Count -eq 0) { throw 'No tools chosen.' }
$results = @(Invoke-DevCacheClean -Ids $Ids -Progress $say)
foreach ($r in $results) { & $say ("{0}: {1}, freed {2:N0} MB. {3}" -f $r.Id, $r.Outcome, ($r.FreedBytes / 1MB), $r.Detail) }
if ($ResultFolder) { Save-Json $results (Join-Path $ResultFolder 'DevCachesResult.json') }
if (@($results | Where-Object { $_.Outcome -eq 'Failed' }).Count) { throw 'At least one cache clean-up failed. See the log above.' }
