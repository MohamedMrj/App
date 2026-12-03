#requires -Version 5.1
# Duplicate file finder. Finding is read-only. Removal sends extra copies to the Recycle Bin
# (recoverable), keeps one copy of every group, and re-verifies content right before each move.
# Pipeline: group by size -> hash first 64 KB -> full SHA-256. Hard links to the same data are
# not duplicates (deleting one frees nothing). Links/junctions are never followed.
# ASCII-only on purpose.

if (-not ('PCC.FileId' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
namespace PCC {
    public static class FileId {
        [StructLayout(LayoutKind.Sequential)]
        struct BY_HANDLE_FILE_INFORMATION {
            public uint FileAttributes; public System.Runtime.InteropServices.ComTypes.FILETIME CreationTime, LastAccessTime, LastWriteTime;
            public uint VolumeSerialNumber, FileSizeHigh, FileSizeLow, NumberOfLinks, FileIndexHigh, FileIndexLow;
        }
        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        static extern SafeFileHandle CreateFile(string name, uint access, uint share, IntPtr sec, uint disp, uint flags, IntPtr tmpl);
        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool GetFileInformationByHandle(SafeFileHandle h, out BY_HANDLE_FILE_INFORMATION info);
        // "volume-index" identity of the data, or "" when it cannot be read.
        public static string Get(string path, out uint links) {
            links = 1;
            using (SafeFileHandle h = CreateFile(@"\\?\" + path, 0, 7, IntPtr.Zero, 3, 0x02000000, IntPtr.Zero)) {
                if (h.IsInvalid) return "";
                BY_HANDLE_FILE_INFORMATION i;
                if (!GetFileInformationByHandle(h, out i)) return "";
                links = i.NumberOfLinks;
                return i.VolumeSerialNumber.ToString("x") + "-" + i.FileIndexHigh.ToString("x") + i.FileIndexLow.ToString("x8");
            }
        }
    }
}
'@
}

# Folders that must never be scanned for duplicates (system and program files).
function Test-DuplicateRootAllowed([string]$Path) {
    if (-not $Path -or -not [IO.Path]::IsPathRooted($Path)) { return $false }
    $full = [IO.Path]::GetFullPath($Path).TrimEnd('\')
    if ($full.Length -le 3) { return $false }   # whole drives are too broad
    $blocked = @($env:SystemRoot, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData, (Join-Path $env:SystemDrive 'Recovery'), (Join-Path $env:SystemDrive '$Recycle.Bin')) | Where-Object { $_ }
    foreach ($b in $blocked) {
        $bb = $b.TrimEnd('\')
        if ($full.Equals($bb, 'OrdinalIgnoreCase') -or $full.StartsWith($bb + '\', 'OrdinalIgnoreCase')) { return $false }
    }
    $di = New-Object IO.DirectoryInfo $full
    if (-not $di.Exists) { return $false }
    if (($di.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { return $false }
    $true
}

function Get-DefaultDuplicateRoots {
    $p = [Environment]::GetFolderPath('UserProfile')
    foreach ($n in 'Downloads', 'Documents', 'Pictures', 'Videos', 'Music', 'Desktop') {
        $d = Join-Path $p $n
        if ([IO.Directory]::Exists($d)) { $d }
    }
}

function Get-FileSha256([string]$Path, [long]$MaxBytes = -1) {
    $sha = [Security.Cryptography.SHA256]::Create()
    $fs = New-Object IO.FileStream($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite, 65536)
    try {
        if ($MaxBytes -ge 0) {
            $buf = New-Object byte[] $MaxBytes; $n = $fs.Read($buf, 0, $MaxBytes)
            return ([BitConverter]::ToString($sha.ComputeHash($buf, 0, $n))).Replace('-', '')
        }
        ([BitConverter]::ToString($sha.ComputeHash($fs))).Replace('-', '')
    } finally { $fs.Dispose(); $sha.Dispose() }
}

# Read-only. Returns groups: @{ Hash; Size; Files = @(@{Path; Modified}) }, wasted bytes = Size * (count-1).
function Find-DuplicateFiles {
    param([Parameter(Mandatory)][string[]]$Roots, [long]$MinBytes = 1MB, [scriptblock]$Progress, [int]$MaxFiles = 500000)
    $bySize = @{}
    $seen = 0; $skipped = 0
    foreach ($root in $Roots) {
        if (-not (Test-DuplicateRootAllowed $root)) { if ($Progress) { & $Progress "Skipped (not allowed): $root" }; continue }
        $stack = New-Object Collections.Generic.Stack[string]; $stack.Push([IO.Path]::GetFullPath($root).TrimEnd('\'))
        while ($stack.Count -gt 0) {
            $dir = $stack.Pop()
            try { $entries = (New-Object IO.DirectoryInfo $dir).GetFileSystemInfos() } catch { $skipped++; continue }
            foreach ($e in $entries) {
                if (($e.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                if (($e.Attributes -band [IO.FileAttributes]::Directory) -ne 0) { $stack.Push($e.FullName); continue }
                $seen++
                if ($seen -gt $MaxFiles) { throw "More than $MaxFiles files: choose narrower folders." }
                $len = ([IO.FileInfo]$e).Length
                if ($len -lt $MinBytes) { continue }
                if (-not $bySize.ContainsKey($len)) { $bySize[$len] = New-Object Collections.Generic.List[object] }
                $bySize[$len].Add($e)
            }
        }
        if ($Progress) { & $Progress "Listed $root ($seen files so far)" }
    }
    $groups = New-Object Collections.Generic.List[object]
    $cands = @($bySize.Keys | Where-Object { $bySize[$_].Count -gt 1 })
    $i = 0
    foreach ($size in $cands) {
        $i++
        if ($Progress -and ($i % 25 -eq 0)) { & $Progress "Comparing same-size files: $i of $($cands.Count) sizes" }
        # drop hard links that point at the same data
        $byId = @{}
        foreach ($f in $bySize[$size]) {
            $links = [uint32]0
            $id = try { [PCC.FileId]::Get($f.FullName, [ref]$links) } catch { '' }
            if (-not $id) { $skipped++; continue }
            if (-not $byId.ContainsKey($id)) { $byId[$id] = $f }
        }
        $files = @($byId.Values)
        if ($files.Count -lt 2) { continue }
        $byPartial = @{}
        foreach ($f in $files) {
            try { $h = Get-FileSha256 $f.FullName 65536 } catch { $skipped++; continue }
            if (-not $byPartial.ContainsKey($h)) { $byPartial[$h] = New-Object Collections.Generic.List[object] }
            $byPartial[$h].Add($f)
        }
        foreach ($pg in $byPartial.Values) {
            if ($pg.Count -lt 2) { continue }
            $byFull = @{}
            foreach ($f in $pg) {
                try { $h = Get-FileSha256 $f.FullName } catch { $skipped++; continue }
                if (-not $byFull.ContainsKey($h)) { $byFull[$h] = New-Object Collections.Generic.List[object] }
                $byFull[$h].Add($f)
            }
            foreach ($k in $byFull.Keys) {
                $g = $byFull[$k]
                if ($g.Count -lt 2) { continue }
                $groups.Add([pscustomobject]@{
                    Hash = $k; Size = [long]$size
                    Files = @($g | Sort-Object { $_.LastWriteTimeUtc }, { $_.FullName } | ForEach-Object { [pscustomobject]@{ Path = $_.FullName; Modified = $_.LastWriteTimeUtc.ToString('o') } })
                })
            }
        }
    }
    [pscustomobject]@{ Groups = $groups.ToArray(); FilesSeen = $seen; Skipped = $skipped }
}

function Get-DuplicateWaste($Groups) {
    $t = [long]0
    foreach ($g in $Groups) { $t += [long]$g.Size * ([Math]::Max(0, @($g.Files).Count - 1)) }
    $t
}

# Orders one group so the copy to KEEP comes first. Ties fall back to oldest, then path, so the
# result is deterministic. PreferFolder: copies inside that folder win; a group with none inside
# it falls back to the oldest copy.
function Get-KeepOrder($Files, [string]$Rule = 'Oldest', [string]$PreferFolder = '') {
    $f = @($Files)
    $oldest = { [datetime]$_.Modified }
    switch ($Rule) {
        'Newest'       { return @($f | Sort-Object @{ Expression = $oldest; Descending = $true }, @{ Expression = { $_.Path } }) }
        'ShortestPath' { return @($f | Sort-Object @{ Expression = { $_.Path.Length } }, @{ Expression = $oldest }, @{ Expression = { $_.Path } }) }
        'PreferFolder' {
            $pf = if ($PreferFolder) { [IO.Path]::GetFullPath($PreferFolder).TrimEnd([char]92) + [char]92 } else { '' }
            return @($f | Sort-Object @{ Expression = { if ($pf -and ([string]$_.Path).StartsWith($pf, 'OrdinalIgnoreCase')) { 0 } else { 1 } } }, @{ Expression = $oldest }, @{ Expression = { $_.Path } })
        }
        default        { return @($f | Sort-Object @{ Expression = $oldest }, @{ Expression = { $_.Path } }) }
    }
}

# Sends all but the first (oldest) file of each group to the Recycle Bin. Before each move
# the file and the kept copy are re-hashed; any mismatch or missing file means no deletion.
function Remove-DuplicateExtras {
    param([Parameter(Mandatory)]$Groups, [scriptblock]$Progress, [ValidateSet('Oldest','Newest','ShortestPath','PreferFolder')][string]$KeepRule = 'Oldest', [string]$PreferFolder = '', [scriptblock]$Recycle = { param($p) Add-Type -AssemblyName Microsoft.VisualBasic; [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($p, 'OnlyErrorDialogs', 'SendToRecycleBin') })
    $moved = 0; $freed = [long]0; $refused = 0
    foreach ($g in $Groups) {
        $files = @(Get-KeepOrder $g.Files $KeepRule $PreferFolder)
        if ($files.Count -lt 2) { continue }
        $keep = [string]$files[0].Path
        if (-not [IO.File]::Exists($keep)) { $refused += ($files.Count - 1); continue }
        try { $keepHash = Get-FileSha256 $keep } catch { $refused += ($files.Count - 1); continue }
        if ($keepHash -ne $g.Hash) { $refused += ($files.Count - 1); continue }
        foreach ($f in $files[1..($files.Count - 1)]) {
            $p = [string]$f.Path
            try {
                if (-not [IO.File]::Exists($p)) { $refused++; continue }
                if ($p.Equals($keep, 'OrdinalIgnoreCase')) { $refused++; continue }
                $fi = New-Object IO.FileInfo $p
                if (($fi.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { $refused++; continue }
                $links = [uint32]0; [void][PCC.FileId]::Get($p, [ref]$links)
                if ($links -gt 1) { $refused++; continue }   # hard link: removing it frees nothing and may surprise
                if ((Get-FileSha256 $p) -ne $g.Hash) { $refused++; continue }
                & $Recycle $p
                $moved++; $freed += [long]$g.Size
            } catch { $refused++ }
        }
        if ($Progress) { & $Progress "Moved $moved file(s) to the Recycle Bin so far." }
    }
    [pscustomobject]@{ Moved = $moved; FreedBytes = $freed; Refused = $refused }
}
