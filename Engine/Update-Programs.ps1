#requires -Version 5.1
# Worker entry point: Update selected / Update all (result of "Programs with updates", Apps page Update).
# The dashboard passes only package ids. This script never trusts the old report:
#   1. every id must match the id pattern;
#   2. the update list is read again from winget, and ids that are no longer in it (or are pinned) are refused;
#   3. ids run ONE AT A TIME through Install-Tracked.ps1 -Action upgrade (never winget's update-everything switch),
#      so each one is verified by reading its version back and one failure does not hide the others.
# Writes UpdateResult.json (one row per id) to -ResultFolder and prints a summary table.
[CmdletBinding()]param(
    [Parameter(Mandatory)][string[]]$Ids,
    [string]$ResultFolder,
    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })][string]$WingetPath
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Common.ps1"
. "$PSScriptRoot\Winget.ps1"

$wanted = New-Object 'System.Collections.Generic.List[string]'
foreach ($raw in $Ids) { foreach ($x in ([string]$raw -split ',')) { $x = $x.Trim(); if ($x -and -not ($wanted -contains $x)) { $wanted.Add($x) } } }
if (-not $wanted.Count) { throw 'No programs were chosen.' }
if ($wanted.Count -gt 60) { throw 'Too many programs in one run (at most 60).' }

Write-Host ("Checking the current update list before changing anything ({0} program(s) chosen)..." -f $wanted.Count)
$fresh = @((Get-WingetUpgrades $WingetPath).Rows)
$results = New-Object 'System.Collections.Generic.List[object]'
$n = 0
foreach ($id in $wanted) {
    $n++
    $row = [pscustomobject]@{ Id = $id; Program = $id; Before = ''; After = ''; Available = ''; Result = ''; Note = '' }
    if (-not (Test-WingetId $id)) { $row.Result = 'Refused'; $row.Note = 'Not a valid package id.'; $results.Add($row); continue }
    $f = @($fresh | Where-Object { $_.Id -eq $id }) | Select-Object -First 1
    if (-not $f) { $row.Result = 'Refused'; $row.Note = 'No longer in the update list (already updated, or removed). Nothing was run.'; $results.Add($row); continue }
    $row.Program = $f.Name; $row.Before = $f.Version; $row.Available = $f.Available
    if (-not $f.Selectable) { $row.Result = 'Refused'; $row.Note = $f.Note; $results.Add($row); continue }
    Write-Host ''
    Write-Host ("[{0}/{1}] Updating {2} ({3}) from {4} to {5}" -f $n, $wanted.Count, $f.Name, $id, $f.Version, $f.Available)
    $rf = Join-Path ([IO.Path]::GetTempPath()) ('pcc-upgrade-' + [guid]::NewGuid().ToString('N') + '.json')
    try {
        $a = @{ Id = $id; Action = 'upgrade'; Apply = $true; DashboardConfirmed = $true; ResultFile = $rf }
        if ($f.Unknown) { $a.IncludeUnknown = $true }
        if ($WingetPath) { $a.WingetPath = $WingetPath }
        & "$PSScriptRoot\Install-Tracked.ps1" @a | Out-Host
        if (-not (Test-Path -LiteralPath $rf)) { throw 'The update ended without a result record.' }
        $o = ConvertFrom-Json (Get-Content -LiteralPath $rf -Raw)
        $row.Result = [string]$o.Result; $row.After = [string]$o.After
        if ($o.Before) { $row.Before = [string]$o.Before }
        $row.Note = [string]$o.Note
        if ($row.Result -eq 'Succeeded' -and $row.After -ne $f.Available -and -not $row.Note) { $row.Note = "winget offered $($f.Available)." }
    } catch {
        $row.Result = 'Failed'; $row.Note = $_.Exception.Message
    } finally { Remove-Item -LiteralPath $rf -ErrorAction SilentlyContinue }
    $results.Add($row)
}

$all = $results.ToArray()
if ($ResultFolder) { Save-Json ([pscustomobject]@{ Finished = (Get-Date).ToString('o'); Rows = $all }) (Join-Path $ResultFolder 'UpdateResult.json') }
$ok = @($all | Where-Object { $_.Result -eq 'Succeeded' }).Count
Write-Host ''
Write-Host 'Summary:'
($all | ForEach-Object { [pscustomobject]@{ Program = $_.Program; Before = $_.Before; After = $(if ($_.After) { $_.After } else { '-' }); Result = $_.Result; Note = $_.Note } } | Format-Table -AutoSize -Wrap | Out-String -Width 400).TrimEnd() | Write-Host
Write-Host ''
Write-Host ("Updated {0} of {1}. Each result was checked by reading the installed version back." -f $ok, $all.Count)
if ($ok -eq 0 -and @($all | Where-Object { $_.Result -in @('Failed') }).Count) { throw 'None of the chosen programs was updated.' }
