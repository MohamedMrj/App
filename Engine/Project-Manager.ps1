#requires -Version 5.1
# Project lifecycle entry point used by the dashboard worker and usable from a
# terminal. Read-only actions: Scan, Preflight, Verify. Changing actions:
# Archive (copy only), RemoveSource (requires -ConfirmName), Restore.
[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][ValidateSet('Scan','Preflight','Archive','Verify','RemoveSource','Restore','DeletePlan','DeleteProject')][string]$Action,
    [string]$Path,
    [ValidatePattern('^[A-Za-z0-9_-]*$')][string]$ArchiveId,
    [switch]$ExcludeDependencies,
    [string]$ConfirmName,
    [ValidateSet('RecycleBin','Permanent')][string]$Mode = 'RecycleBin',
    [switch]$AcknowledgeGit,
    [string]$TargetName,
    [string]$ResultFolder
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Common.ps1"
. "$PSScriptRoot\Projects.ps1"
. "$PSScriptRoot\Dependencies.ps1"
. "$PSScriptRoot\ProjectDelete.ps1"
$settings = Get-PccSettings
# Write-Host (information stream), never Write-Output: engine functions return
# objects, and pipeline output from a progress callback would corrupt them.
$progress = { param($m) Write-Host ("{0}  {1}" -f (Get-Date -Format 'HH:mm:ss'), $m) }
function Save-Result($obj,[string]$name) { if ($ResultFolder) { Save-Json $obj (Join-Path $ResultFolder $name) } }
$logDir = Join-Path (Get-ManagementRoot) 'Logs\Projects'
New-Item -ItemType Directory -Path $logDir -Force | Out-Null

switch ($Action) {
    'Scan' {
        $folders = @(Get-ProjectFolders $settings)
        & $progress "Scanning $($folders.Count) project folder(s). Read-only."
        $rows = New-Object 'System.Collections.Generic.List[object]'
        foreach ($f in $folders) {
            & $progress "  $($f.Path)"
            try { $rows.Add((Get-ProjectReport $f.Path $f.Location $settings.InactiveDays)) }
            catch { $rows.Add([pscustomobject]@{ Name=(Split-Path -Leaf $f.Path); Path=$f.Path; Location=$f.Location; Types='Scan failed'; GitState=''; ScanError=$_.Exception.Message; ScannedAt=(Get-Date).ToString('o') }) }
        }
        $index = [pscustomobject]@{ ScannedAt=(Get-Date).ToString('o'); ExternalOnline=(Test-ExternalDrive -NoCache); Projects=$rows.ToArray() }
        Write-JsonAtomic $index (Get-ProjectIndexPath)
        & $progress "Scan complete: $($rows.Count) project(s). Index: $(Get-ProjectIndexPath)"
    }
    'Preflight' {
        $pre = New-ArchivePreflight $Path $settings -ExcludeDependencies:$ExcludeDependencies
        Save-Result $pre 'Preflight.json'
        & $progress "Preflight for $($pre.ProjectName): $($pre.FileCount) files, $(Format-Bytes $pre.ArchiveBytes) to copy to $($pre.ArchivePath)"
        foreach ($b in $pre.Blockers) { & $progress "BLOCKER: $b" }
        foreach ($w in $pre.Warnings) { & $progress "Warning: $w" }
        if (-not $pre.Blockers.Count) { & $progress 'Preflight passed. Nothing was changed.' }
    }
    'Archive' {
        & $progress "Archiving $Path (copy + SHA-256 verification; the source is not modified)."
        $m = Invoke-ProjectArchive $Path $settings -ExcludeDependencies:$ExcludeDependencies -Progress $progress
        Save-Result $m 'Archive.json'
        & $progress "VERIFIED: $($m.FileCount) files, $(Format-Bytes $m.TotalBytes) at $($m.ArchivePath). Archive id: $($m.Id)"
        & $progress 'The project on C: is still in place. Removing it is a separate, explicit step.'
    }
    'Verify' {
        $m = Read-ArchiveManifest $ArchiveId
        $list = Test-ArchiveIntegrity $m $settings $progress
        & $progress "Archive $($m.Id) verified: $($list.Files.Count) files match their SHA-256 hashes."
    }
    'RemoveSource' {
        $m = Remove-ProjectSource $ArchiveId $settings $ConfirmName $progress
        Save-Result $m 'RemoveSource.json'
        & $progress "Local copy removed: $($m.SourcePath). Verified archive: $($m.ArchivePath)"
    }
    'DeletePlan' {
        $plan = Get-ProjectDeletePlan $Path $settings
        Save-Result $plan 'DeletePlan.json'
        & $progress "Plan for $($plan.Name): $(Format-Bytes $plan.TotalBytes) in $($plan.FileCount) files. Nothing was changed."
    }
    'DeleteProject' {
        $r = Remove-ProjectEntirely $Path $settings $ConfirmName $Mode -AcknowledgeGit:$AcknowledgeGit -Progress $progress
        Save-Result $r 'DeleteProject.json'
        & $progress "Done: $($r.Name) removed ($($r.Mode)). $($r.Note)"
    }
    'Restore' {
        $r = Invoke-ProjectRestore $ArchiveId $Path $settings $TargetName $progress
        Save-Result $r 'Restore.json'
        & $progress "RESTORED and verified: $($r.Files) files, $(Format-Bytes $r.Bytes) to $($r.RestoredTo). The external copy was kept."
    }
}
