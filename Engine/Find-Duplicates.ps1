#requires -Version 5.1
# Worker entry point: Clean up -> Find duplicate files. Scan is read-only.
# Remove sends extra copies to the Recycle Bin; one copy per group always stays (KeepRule).
[CmdletBinding()]
param(
    [ValidateSet('Scan','Remove')][string]$Action = 'Scan',
    [string[]]$Roots = @(),
    [ValidateRange(1,1048576)][int]$MinKB = 1024,
    [string]$ResultFolder,
    [string]$GroupsFile,
    [ValidateSet('Oldest','Newest','ShortestPath','PreferFolder')][string]$KeepRule = 'Oldest',
    [string]$PreferFolder = ''
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Common.ps1"
. "$PSScriptRoot\Duplicates.ps1"
$say = { param($m) Write-Host ("{0}  {1}" -f (Get-Date -Format 'HH:mm:ss'), $m) }
if ($Action -eq 'Scan') {
    if ($Roots.Count -eq 0) { $Roots = @(Get-DefaultDuplicateRoots) }
    & $say ('Looking for duplicate files (read-only) in: ' + ($Roots -join '; '))
    $r = Find-DuplicateFiles -Roots $Roots -MinBytes ([long]$MinKB * 1KB) -Progress $say
    $waste = Get-DuplicateWaste $r.Groups
    if ($ResultFolder) { Save-Json ([pscustomobject]@{ Roots = $Roots; MinKB = $MinKB; FilesSeen = $r.FilesSeen; Skipped = $r.Skipped; WasteBytes = $waste; Groups = $r.Groups }) (Join-Path $ResultFolder 'Duplicates.json') }
    & $say ("Done: {0} group(s) of identical files, {1:N0} MB could be freed. Files checked: {2}. Unreadable: {3}." -f @($r.Groups).Count, ($waste / 1MB), $r.FilesSeen, $r.Skipped)
    return
}
if (-not $GroupsFile -or -not (Test-Path -LiteralPath $GroupsFile -PathType Leaf)) { throw 'The scan result is missing. Scan again.' }
$data = ConvertFrom-Json -InputObject (Get-Content -LiteralPath $GroupsFile -Raw)
$groups = @(foreach ($g in $data.Groups) { [pscustomobject]@{ Hash = [string]$g.Hash; Size = [long]$g.Size; Files = @(foreach ($f in $g.Files) { [pscustomobject]@{ Path = [string]$f.Path; Modified = [string]$f.Modified } }) } })
& $say "Moving extra copies to the Recycle Bin. One copy of every group stays (rule: $KeepRule). Each file is re-checked first."
$res = Remove-DuplicateExtras -Groups $groups -Progress $say -KeepRule $KeepRule -PreferFolder $PreferFolder
if ($ResultFolder) { Save-Json $res (Join-Path $ResultFolder 'DuplicatesResult.json') }
& $say ("Done: {0} file(s) moved to the Recycle Bin (about {1:N0} MB). Left alone because they changed or were unsafe: {2}." -f $res.Moved, ($res.FreedBytes / 1MB), $res.Refused)
