# Everyday junk: temporary files of the current user and the Recycle Bin.
# Windows PowerShell 5.1; requires Common.ps1. Keep this file ASCII-only.
# Rules: only files older than MinAgeDays are removed, links are never
# followed or removed, files in use are skipped (never forced), and only the
# current user's Temp folder is allowed as a target.

function Test-TempRootAllowed([string]$Root) {
    if (-not $Root -or -not [IO.Path]::IsPathRooted($Root) -or $Root.StartsWith('\\')) { return $false }
    $full = [IO.Path]::GetFullPath($Root).TrimEnd('\')
    if ((Split-Path -Leaf $full) -ne 'Temp') { return $false }
    foreach ($base in @($env:LOCALAPPDATA, $env:USERPROFILE)) { if ($base -and (Test-PathUnder $full $base)) { return $true } }
    $false
}
function Assert-TempRoot([string]$Root) {
    if (-not (Test-TempRootAllowed $Root)) { throw "Not an allowed temporary folder: $Root" }
    if (-not (Test-Path -LiteralPath $Root -PathType Container)) { throw "Temporary folder not found: $Root" }
    if (Test-Link (Get-Item -LiteralPath $Root -Force)) { throw "Temporary folder is a link: $Root" }
}
function Get-TempPlan([string]$Root,[int]$MinAgeDays = 2) {
    Assert-TempRoot $Root
    $cutoff = (Get-Date).ToUniversalTime().AddDays(-$MinAgeDays)
    $files = New-Object 'System.Collections.Generic.List[object]'; $dirs = New-Object 'System.Collections.Generic.List[object]'
    $bytes = [long]0; $young = 0; $links = 0; $unreadable = 0
    $stack = New-Object 'System.Collections.Generic.Stack[object]'
    $stack.Push((New-Object IO.DirectoryInfo $Root))
    while ($stack.Count -gt 0) {
        $d = $stack.Pop()
        try { $entries = $d.GetFileSystemInfos() } catch { $unreadable++; continue }
        foreach ($e in $entries) {
            if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) { $links++; continue }
            if ($e -is [IO.DirectoryInfo]) { $stack.Push($e); if ($e.LastWriteTimeUtc -lt $cutoff) { $dirs.Add($e) }; continue }
            if ($e.LastWriteTimeUtc -lt $cutoff -and $e.CreationTimeUtc -lt $cutoff) { $files.Add($e); $bytes += [long]$e.Length } else { $young++ }
        }
    }
    [pscustomobject]@{ Root = $Root; MinAgeDays = $MinAgeDays; Cutoff = $cutoff; Files = $files.ToArray(); Dirs = $dirs.ToArray(); FileCount = $files.Count; Bytes = $bytes; Recent = $young; Links = $links; Unreadable = $unreadable }
}
function Invoke-TempCleanup([string]$Root,[int]$MinAgeDays = 2,[scriptblock]$Progress = $null) {
    $plan = Get-TempPlan $Root $MinAgeDays
    $deleted = 0; $freed = [long]0; $skipped = 0; $n = 0
    foreach ($f in $plan.Files) {
        $n++
        try {
            $f.Refresh()
            if (-not $f.Exists -or ($f.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $f.LastWriteTimeUtc -ge $plan.Cutoff) { $skipped++; continue }
            $len = [long]$f.Length
            if ($f.IsReadOnly) { $f.IsReadOnly = $false }
            [IO.File]::Delete($f.FullName)
            $deleted++; $freed += $len
        } catch { $skipped++ }
        if ($Progress -and ($n % 500) -eq 0) { & $Progress "Checked $n of $($plan.FileCount) files, freed $([math]::Round($freed / 1MB)) MB" }
    }
    # Remove old folders that are now empty, deepest first.
    $removedDirs = 0
    foreach ($d in @($plan.Dirs | Sort-Object { $_.FullName.Length } -Descending)) {
        try { $d.Refresh(); if ($d.Exists -and -not ($d.Attributes -band [IO.FileAttributes]::ReparsePoint) -and @($d.GetFileSystemInfos()).Count -eq 0) { $d.Delete(); $removedDirs++ } } catch { }
    }
    [pscustomobject]@{ Deleted = $deleted; Bytes = $freed; Skipped = $skipped; FoldersRemoved = $removedDirs }
}
# Size of the Recycle Bin (all mounted drives), via the Windows shell.
function Get-RecycleBinInfo {
    try {
        $bin = (New-Object -ComObject Shell.Application).NameSpace(10)
        $items = 0; $bytes = [long]0
        foreach ($i in @($bin.Items())) { $items++; $bytes += [long]$i.Size }
        [pscustomobject]@{ Items = $items; Bytes = $bytes }
    } catch { [pscustomobject]@{ Items = 0; Bytes = [long]0; Error = $_.Exception.Message } }
}
function Clear-RecycleBinSafe {
    $before = Get-RecycleBinInfo
    if ($before.Items -eq 0) { return $before }
    Clear-RecycleBin -Force -ErrorAction Stop
    $before
}
