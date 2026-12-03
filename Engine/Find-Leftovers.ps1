#requires -Version 5.1
# Worker entry point: Apps -> Find leftovers. Report only: nothing is deleted or changed.
[CmdletBinding()]param([string]$ResultFolder)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Common.ps1"
. "$PSScriptRoot\Leftovers.ps1"
$say = { param($m) Write-Host ("{0}  {1}" -f (Get-Date -Format 'HH:mm:ss'), $m) }
& $say 'Looking for folders that no installed program accounts for. Report only: nothing is deleted.'
$installed = @(Get-InstalledEvidence)
$previous = @(Get-PreviousAppNames (Get-ManagementRoot))
& $say ("Installed programs: {0}. Programs seen in earlier inventories: {1}." -f $installed.Count, $previous.Count)
$rows = @(Find-LeftoverCandidates -Installed $installed -PreviousNames $previous -Progress $say)
$rows = @($rows | Sort-Object @{ Expression = { if ($_.Confidence -eq 'High') { 0 } else { 1 } } }, @{ Expression = { $_.Bytes }; Descending = $true })
if ($ResultFolder) { Save-Json ([pscustomobject]@{ Finished = (Get-Date).ToString('o'); Installed = $installed.Count; Rows = $rows }) (Join-Path $ResultFolder 'Leftovers.json') }
foreach ($r in $rows) { & $say ("[{0}] {1:N0} MB  {2}  ({3})" -f $r.Confidence, ($r.Bytes / 1MB), $r.Path, $r.Reason) }
& $say ("Done: {0} possible leftover folder(s). These are questions for you, not verdicts. Nothing was changed." -f $rows.Count)
