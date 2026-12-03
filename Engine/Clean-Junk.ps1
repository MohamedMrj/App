#requires -Version 5.1
# Entry point for the Clean up page (worker) and terminal use.
# Preview is read-only. Clean removes temporary files older than MinAgeDays and
# optionally empties the Recycle Bin (permanent).
[CmdletBinding()]
param(
    [ValidateSet('Preview','Clean')][string]$Action = 'Preview',
    [ValidateRange(0,365)][int]$MinAgeDays = 2,
    [switch]$IncludeRecycleBin,
    [switch]$SkipTemp,
    [string]$ResultFolder
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Common.ps1"
. "$PSScriptRoot\Junk.ps1"
$progress = { param($m) Write-Host ("{0}  {1}" -f (Get-Date -Format 'HH:mm:ss'), $m) }
function Save-Result($obj,[string]$name) { if ($ResultFolder) { Save-Json $obj (Join-Path $ResultFolder $name) } }
$tempRoot = [IO.Path]::GetTempPath().TrimEnd('\')
if ($Action -eq 'Preview') {
    & $progress 'Looking for junk files. Nothing is deleted.'
    $tf = 0; $tb = [long]0; $recent = 0
    if (-not $SkipTemp) { $plan = Get-TempPlan $tempRoot $MinAgeDays; $tf = $plan.FileCount; $tb = $plan.Bytes; $recent = $plan.Recent }
    $bin = Get-RecycleBinInfo
    Save-Result ([pscustomobject]@{ TempRoot = $tempRoot; MinAgeDays = $MinAgeDays; TempFiles = $tf; TempBytes = $tb; TempRecent = $recent; BinItems = $bin.Items; BinBytes = $bin.Bytes }) 'Junk.json'
    & $progress "Temporary files older than $MinAgeDays day(s): $tf files, $([math]::Round($tb / 1MB)) MB. Recycle Bin: $($bin.Items) item(s), $([math]::Round($bin.Bytes / 1MB)) MB."
    return
}
$run = New-RunFolder (Join-Path (Get-ManagementRoot) 'Logs\Cleanup') 'Junk'
$freedTemp = [long]0; $deleted = 0; $skipped = 0; $binBytes = [long]0; $binItems = 0
if (-not $SkipTemp) {
    & $progress "Removing temporary files older than $MinAgeDays day(s) from $tempRoot (files in use are skipped)."
    $r = Invoke-TempCleanup $tempRoot $MinAgeDays $progress
    $freedTemp = $r.Bytes; $deleted = $r.Deleted; $skipped = $r.Skipped
    & $progress "Removed $($r.Deleted) files ($([math]::Round($r.Bytes / 1MB)) MB). Skipped $($r.Skipped) (in use or changed)."
}
if ($IncludeRecycleBin) {
    & $progress 'Emptying the Recycle Bin.'
    $b = Clear-RecycleBinSafe
    $binBytes = $b.Bytes; $binItems = $b.Items
    & $progress "Recycle Bin emptied: $($b.Items) item(s), $([math]::Round($b.Bytes / 1MB)) MB."
}
$result = [pscustomobject]@{ Finished = (Get-Date).ToString('o'); TempDeleted = $deleted; TempBytes = $freedTemp; TempSkipped = $skipped; BinItems = $binItems; BinBytes = $binBytes }
Save-Json $result (Join-Path $run 'Result.json')
Save-Result $result 'JunkResult.json'
& $progress "Done. Freed about $([math]::Round(($freedTemp + $binBytes) / 1MB)) MB. Record: $run"
