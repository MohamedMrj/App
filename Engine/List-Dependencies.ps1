#requires -Version 5.1
# Worker entry point: Projects -> What projects depend on. Read-only: reads project files, runs no tool.
[CmdletBinding()]param([string]$ResultFolder)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Common.ps1"
. "$PSScriptRoot\Dependencies.ps1"
$say = { param($m) Write-Host ("{0}  {1}" -f (Get-Date -Format 'HH:mm:ss'), $m) }
$s = Get-PccSettings
& $say 'Reading project files (read-only; no tool is run, nothing is changed).'
$roots = @($s.ActiveProjectRoots)
if (Test-ExternalDrive -NoCache) {
    # Verified external drive (GUID + serial): include its project folders, labelled.
    foreach ($r in @($s.ExternalProjectRoots)) {
        $loc = if ($r -eq $s.ArchiveRoot) { 'Archived (external)' } else { 'External' }
        $roots += [pscustomobject]@{ Root = $r; Location = $loc }
    }
    & $say 'External drive is connected: its projects are included.'
} else {
    & $say 'External drive is offline: only projects on this PC are listed. Connect it and run again to include the others.'
}
$rows = @(Get-ProjectDependencies -ProjectRoots $roots -DevRoot $s.DevRoot -Progress $say)
if ($ResultFolder) { Save-Json $rows (Join-Path $ResultFolder 'Dependencies.json') }
$bad = @($rows | Where-Object { $_.Status -in @('Broken', 'Missing') }).Count
$note = @($rows | Where-Object { $_.Status -eq 'Note' }).Count
& $say ("Done: {0} dependencies in {1} project(s). {2} broken or missing, {3} worth knowing." -f $rows.Count, @($rows | ForEach-Object { $_.Project } | Select-Object -Unique).Count, $bad, $note)
