#requires -Version 5.1
# Delete a whole project from this PC: its folder with source, .venv, node_modules and Git history.
# Planning is read-only. Deleting needs the typed project name, goes to the Recycle Bin by default
# (permanent only when asked), refuses when the folder is in use, never follows links, and never
# touches anything outside the project folder: shared tools (global Python, Node, uv, caches) stay.
# Needs Common.ps1, Projects.ps1 and Dependencies.ps1 to be loaded. ASCII-only on purpose.

function Get-ProjectDeletePlan {
    [CmdletBinding()]
    param([string]$Path, $Settings, [switch]$SkipShared, $DepRows = $null)
    $src = Assert-ProjectFolder $Path $Settings.ActiveProjectRoots
    $name = Split-Path -Leaf $src
    $rep = Get-ProjectReport $src 'Active (C:)' $Settings.InactiveDays
    $blockers = New-Object System.Collections.Generic.List[string]
    $warnings = New-Object System.Collections.Generic.List[string]
    $keeps = New-Object System.Collections.Generic.List[string]

    $links = @(@($rep.Problems) | Where-Object { $_ -and $_.Kind -eq 'Link' }).Count
    $gitRisk = $false
    if ($rep.Git) {
        $bits = New-Object System.Collections.Generic.List[string]
        if ($rep.GitChanged) { $bits.Add("$($rep.GitChanged) changed file(s)") }
        if ($rep.GitUntracked) { $bits.Add("$($rep.GitUntracked) untracked file(s)") }
        if ($rep.GitUnpushed) { $bits.Add("$($rep.GitUnpushed) commit(s) not pushed") }
        if ($rep.GitStashes) { $bits.Add("$($rep.GitStashes) stash(es)") }
        if ($rep.GitNoUpstream) { $bits.Add('no remote branch to push to') }
        if ($rep.GitError) { $bits.Add("Git could not be read ($($rep.GitError))") }
        if ($bits.Count) { $gitRisk = $true; $warnings.Add('Git work exists only on this PC: ' + ($bits -join ', ') + '. Deleting the folder deletes it for good.') }
    }
    $sens = @(@($rep.Sensitive) | Where-Object { $_ })
    if ($sens.Count) { $warnings.Add('Credential or database-like files will be deleted too: ' + (($sens | Select-Object -First 5) -join ', ') + $(if ($sens.Count -gt 5) { " and $($sens.Count - 5) more" } else { '' }) + '.') }

    $archive = $null
    try { $archive = @(Get-ArchiveRecords | Where-Object { $_ -and $_.Status -eq 'Verified' -and -not $_.SourceRemoved -and ([string]$_.SourcePath).TrimEnd('\') -ieq $src } | Select-Object -First 1)[0] } catch { }
    $archiveInfo = if ($archive) { "A verified archive exists on the external drive ($($archive.ArchivePath), made $($archive.Completed))." } else { 'No backup of this project exists. After deleting, it cannot be brought back (unless the Recycle Bin is used).' }
    if (-not $archive) { $warnings.Add('No archive of this project exists on the external drive.') }

    if (-not $SkipShared) {
        try {
            if ($null -eq $DepRows) { $DepRows = @(Get-ProjectDependencies -ProjectRoots @($Settings.ActiveProjectRoots) -DevRoot $Settings.DevRoot) }
            $mine = @(@($DepRows) | Where-Object { $_.Project -eq $name -or $_.Project -like ($name + '\*') })
            $others = @(@($DepRows) | Where-Object { $_.Project -ne $name -and $_.Project -notlike ($name + '\*') })
            $done = @{}
            foreach ($r in $mine) {
                if ($r.Needs -eq '(nothing detected)' -or $r.Needs -eq 'Git' -or $done.ContainsKey([string]$r.Needs)) { continue }
                $p = Get-DepProvidedPath ([string]$r.ProvidedBy)
                if (-not $p -or (Test-DepUnder $p $src)) { continue }
                $done[[string]$r.Needs] = $true
                $users = @(@($others | Where-Object { $_.Needs -eq $r.Needs } | ForEach-Object { $_.Project } | Select-Object -Unique))
                if ($users.Count) { $keeps.Add("$($r.Needs): stays, also used by $($users -join ', ')") }
                else { $keeps.Add("$($r.Needs): stays, no other project uses it (remove it on the Apps page if you no longer need it)") }
            }
        } catch { $keeps.Add("(Shared tools could not be listed: $($_.Exception.Message))") }
    }
    [pscustomobject]@{
        Name = $name; Path = $src; TotalBytes = [long]$rep.TotalBytes; SourceBytes = [long]$rep.SourceBytes; GeneratedBytes = [long]$rep.GeneratedBytes; GitBytes = [long]$rep.GitBytes
        FileCount = [int]$rep.FileCount; Generated = @($rep.Generated); GitState = [string]$rep.GitState; GitRisk = $gitRisk; LinkCount = $links
        HasArchive = [bool]$archive; ArchiveInfo = $archiveInfo
        Blockers = $blockers.ToArray(); Warnings = $warnings.ToArray(); Keeps = $keeps.ToArray()
    }
}

# Remove the project from the stored project list so the dashboard does not show it until the next scan.
function Remove-ProjectFromIndex([string]$Path) {
    $p = Get-ProjectIndexPath
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { return }
    try {
        $idx = ConvertFrom-Json -InputObject (Get-Content -LiteralPath $p -Raw)
        $keep = @(@($idx.Projects) | Where-Object { $_ -and ([string]$_.Path).TrimEnd('\') -ine $Path.TrimEnd('\') })
        $idx.Projects = $keep
        Write-JsonAtomic $idx $p
    } catch { }
}

function Remove-ProjectEntirely {
    [CmdletBinding()]
    param([string]$Path, $Settings, [string]$ConfirmName,
          [ValidateSet('RecycleBin', 'Permanent')][string]$Mode = 'RecycleBin',
          [switch]$AcknowledgeGit, [scriptblock]$Progress,
          [scriptblock]$Recycle = { param($p) Add-Type -AssemblyName Microsoft.VisualBasic; [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($p, [Microsoft.VisualBasic.FileIO.UIOption]::AllDialogs, [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin, [Microsoft.VisualBasic.FileIO.UICancelOption]::ThrowException) })
    if (-not $Progress) { $Progress = { param($x) } }
    $src = Assert-ProjectFolder $Path $Settings.ActiveProjectRoots
    $name = Split-Path -Leaf $src
    if ($ConfirmName -cne $name) { throw 'The typed name does not match the project name. Nothing was deleted.' }
    & $Progress 'Checking the project again (read-only)...'
    $plan = Get-ProjectDeletePlan $src $Settings -SkipShared
    if ($Mode -eq 'RecycleBin' -and $plan.LinkCount) { throw "The project contains $($plan.LinkCount) link(s) (junctions or symlinks). The Recycle Bin cannot handle them safely: choose permanent deletion, which removes the links without touching what they point to. Nothing was deleted." }
    if ($plan.GitRisk -and -not $AcknowledgeGit) { throw 'The project has Git work that exists only on this PC, and that was not acknowledged. Nothing was deleted.' }
    # In-use check: Windows refuses to rename a folder while a program has a file open or uses it as its working folder.
    $parking = Join-Path (Split-Path -Parent $src) ('.pcc-deleting-' + (New-OperationId $name))
    try { [IO.Directory]::Move($src, $parking) }
    catch { throw "The project folder is in use (an open file, terminal, editor or server). Close everything using it and try again. Nothing was deleted. ($(Get-ErrorText $_))" }
    $result = [ordered]@{ Name = $name; Path = $src; Mode = $Mode; Bytes = $plan.TotalBytes; Files = $plan.FileCount; Removed = $false; Leftover = ''; Note = '' }
    if ($Mode -eq 'RecycleBin') {
        try { [IO.Directory]::Move($parking, $src) }
        catch { throw "The folder could not be put back after the in-use check; it is complete at $parking. Rename it to $name manually. Nothing was deleted. ($(Get-ErrorText $_))" }
        & $Progress "Sending $name to the Recycle Bin ($(Format-Bytes $plan.TotalBytes), $($plan.FileCount) files). If Windows says it is too large for the Recycle Bin it will ask whether to delete it permanently; answer No to keep it."
        $err = ''
        try { & $Recycle $src } catch { $err = Get-ErrorText $_ }
        $gone = -not (Test-Path -LiteralPath $src)
        $result.Removed = $gone
        if ($gone) { $result.Note = 'Sent to the Recycle Bin. If Windows asked about permanent deletion and you said Yes, it is gone for good.' }
        else { $result.Leftover = $src; $result.Note = "Not deleted ($err)." }
        if (-not $gone) { throw "The project was not removed: $err Any files still in place are at $src." }
    } else {
        & $Progress "Deleting $name permanently (links are removed as links, never followed)..."
        $failures = Remove-TreeNoFollow $parking
        $result.Removed = ($failures.Count -eq 0 -and -not (Test-Path -LiteralPath $parking))
        if (-not $result.Removed) {
            $result.Leftover = $parking
            Write-ProjectDeleteLog $result
            throw "Only PARTIALLY deleted: $($failures.Count) entr(ies) failed, e.g. $($failures[0]). The rest is in $parking."
        }
        $result.Note = 'Deleted permanently.'
    }
    Write-ProjectDeleteLog $result
    Remove-ProjectFromIndex $src
    [pscustomobject]$result
}

function Write-ProjectDeleteLog($Result) {
    try {
        $dir = Join-Path (Get-ManagementRoot) 'Logs\Projects'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $line = '{0} | {1} | {2} | {3} | {4} files | {5}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Result.Mode, $Result.Path, (Format-Bytes ([long]$Result.Bytes)), $Result.Files, $(if ($Result.Removed) { 'removed' } else { 'NOT fully removed' })
        [IO.File]::AppendAllText((Join-Path $dir 'Deleted.log'), $line + "`r`n")
    } catch { }
}
