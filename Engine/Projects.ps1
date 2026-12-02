# Project lifecycle engine (Windows PowerShell 5.1). Requires Common.ps1.
#
# Safety model (see SAFETY.md):
#  * Discovery and scanning are read-only.
#  * Archive = copy to a staging folder while hashing (SHA-256), re-read and
#    re-hash the destination, confirm the source did not change, then rename
#    the staging folder. The source is NOT touched by Archive.
#  * Remove-ProjectSource is a separate step. Immediately before deleting it
#    re-verifies every archived file against the manifest and confirms the
#    source still matches the manifest exactly. Any difference -> refuse.
#  * Links (junctions/symlinks) are never followed. Links inside the part of
#    a project that would be archived make archiving refuse.
#  * Restore copies into a staging folder and verifies against the manifest;
#    an existing destination is never overwritten. The archive is kept.

$script:GeneratedNames = @{
    'node_modules'='Node dependencies'; '__pycache__'='Python caches'; '.pytest_cache'='Python caches'
    '.mypy_cache'='Python caches'; '.ruff_cache'='Python caches'; '.tox'='Python caches'; '.ipynb_checkpoints'='Python caches'
    '.next'='Build caches'; '.nuxt'='Build caches'; '.svelte-kit'='Build caches'; '.parcel-cache'='Build caches'
    '.turbo'='Build caches'; '.angular'='Build caches'; '.gradle'='Gradle caches'
}
$script:SensitivePattern = '^(\.env(\.(?!example$|sample$|template$|dist$)[^.]+)*|id_(rsa|dsa|ecdsa|ed25519)(\.pub)?|.*credential.*|.*secret.*|.*\.(pem|key|pfx|p12|jks|keystore|kdbx|tfstate|db|sqlite|sqlite3|mdb|accdb|mdf|ldf))$'

# --- External processes ------------------------------------------------------
# Native stderr under $ErrorActionPreference='Stop' raises NativeCommandError
# in Windows PowerShell 5.1, so native tools run through Process directly.
function ConvertTo-NativeArgument([string]$a) {
    if ($a -notmatch '[\s"]' -and $a.Length -gt 0) { return $a }
    '"' + ($a -replace '(\\*)"','$1$1\"' -replace '(\\+)$','$1$1') + '"'
}
function Invoke-NativeCapture([string]$File,[string[]]$Arguments,[int]$TimeoutSeconds=60) {
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $File
    $psi.Arguments = (@($Arguments | ForEach-Object { ConvertTo-NativeArgument $_ }) -join ' ')
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8; $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $p = [Diagnostics.Process]::Start($psi)
    $errTask = $p.StandardError.ReadToEndAsync()
    $out = $p.StandardOutput.ReadToEnd()
    if (-not $p.WaitForExit($TimeoutSeconds * 1000)) { try { $p.Kill() } catch { }; throw "$File timed out." }
    [pscustomobject]@{ ExitCode = $p.ExitCode; Output = $out; Error = $errTask.Result }
}

# --- Project discovery -------------------------------------------------------
function Get-ProjectTypeInfo([string]$Path) {
    $has = { param($n) Test-Path -LiteralPath (Join-Path $Path $n) }
    $types = New-Object 'System.Collections.Generic.List[string]'
    $pm = ''; $lock = New-Object 'System.Collections.Generic.List[string]'
    if ((& $has 'pyproject.toml') -or (& $has 'requirements.txt') -or (& $has 'setup.py') -or (& $has 'uv.lock')) { $types.Add('Python') }
    if (& $has 'package.json') {
        $types.Add('Node.js')
        foreach ($pair in @(@('pnpm-lock.yaml','pnpm'),@('yarn.lock','yarn'),@('package-lock.json','npm'),@('npm-shrinkwrap.json','npm'),@('bun.lock','bun'),@('bun.lockb','bun'))) {
            if (& $has $pair[0]) { if (-not $pm) { $pm = $pair[1] }; $lock.Add($pair[0]) }
        }
    }
    foreach ($l in @('uv.lock','poetry.lock','Pipfile.lock','requirements.txt')) { if (& $has $l) { $lock.Add($l) } }
    if (@(Get-ChildItem -LiteralPath $Path -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @('.sln','.csproj','.fsproj','.vbproj') }).Count) { $types.Add('.NET') }
    if (& $has 'pom.xml') { $types.Add('Java (Maven)') }
    if ((& $has 'build.gradle') -or (& $has 'build.gradle.kts')) { $types.Add('Java/Kotlin (Gradle)') }
    $unity = ''
    $pv = Join-Path $Path 'ProjectSettings\ProjectVersion.txt'
    if (Test-Path -LiteralPath $pv -PathType Leaf) {
        $types.Add('Unity')
        try { $m = Select-String -LiteralPath $pv -Pattern '^m_EditorVersion:\s*(\S+)' | Select-Object -First 1; if ($m) { $unity = $m.Matches[0].Groups[1].Value } } catch { }
    }
    if (& $has 'Cargo.toml') { $types.Add('Rust') }
    if (& $has 'go.mod') { $types.Add('Go') }
    if (& $has 'CMakeLists.txt') { $types.Add('C/C++ (CMake)') }
    if ($types.Count -eq 0) { $types.Add('Other') }
    [pscustomobject]@{ Types = ($types -join ', '); PackageManager = $pm; Lockfiles = ($lock -join ', '); UnityVersion = $unity }
}

function Get-GitExe { $c = Get-Command git.exe -ErrorAction SilentlyContinue | Select-Object -First 1; if ($c) { $c.Source } else { $null } }

# Parse `git status --porcelain=v2 --branch` output.
function ConvertFrom-GitStatus([string]$Text) {
    $r = [ordered]@{ Branch=''; Upstream=''; Ahead=0; Behind=0; Changed=0; Untracked=0; Conflicts=0 }
    foreach ($line in ($Text -split "`n")) {
        $line = $line.TrimEnd("`r")
        if ($line -match '^# branch\.head (.+)$') { $r.Branch = $Matches[1] }
        elseif ($line -match '^# branch\.upstream (.+)$') { $r.Upstream = $Matches[1] }
        elseif ($line -match '^# branch\.ab \+(\d+) -(\d+)$') { $r.Ahead = [int]$Matches[1]; $r.Behind = [int]$Matches[2] }
        elseif ($line -match '^[12] ') { $r.Changed++ }
        elseif ($line -match '^u ') { $r.Conflicts++ }
        elseif ($line -match '^\? ') { $r.Untracked++ }
    }
    [pscustomobject]$r
}

# Read-only. fsmonitor is disabled so repository config cannot launch a
# helper program during status. Ownership protection is left enabled.
function Get-GitInfo([string]$Path) {
    $none = [pscustomobject]@{ IsRepo=$false; State='No Git'; Branch=''; Upstream=''; Ahead=0; Behind=0; Changed=0; Untracked=0; Conflicts=0; Stashes=0; LastCommit=''; Error='' }
    if (-not (Test-Path -LiteralPath (Join-Path $Path '.git'))) { return $none }
    $git = Get-GitExe
    if (-not $git) { $none.State = 'Git not installed'; $none.IsRepo = $true; return $none }
    $base = @('-C',$Path,'-c','core.fsmonitor=false','-c','core.untrackedCache=false','-c','color.ui=false')
    try {
        $st = Invoke-NativeCapture $git ($base + @('status','--porcelain=v2','--branch'))
        if ($st.ExitCode -ne 0) {
            $msg = ($st.Error -split "`n" | Where-Object { $_ -match '\S' } | Select-Object -First 1)
            $state = if ($st.Error -match 'dubious ownership') { 'Unreadable (folder owned by another account)' } else { 'Git error' }
            return [pscustomobject]@{ IsRepo=$true; State=$state; Branch=''; Upstream=''; Ahead=0; Behind=0; Changed=0; Untracked=0; Conflicts=0; Stashes=0; LastCommit=''; Error=[string]$msg }
        }
        $s = ConvertFrom-GitStatus $st.Output
        $stash = Invoke-NativeCapture $git ($base + @('stash','list'))
        $stashes = @($stash.Output -split "`n" | Where-Object { $_ -match '\S' }).Count
        $log = Invoke-NativeCapture $git ($base + @('log','-1','--format=%cI'))
        $last = if ($log.ExitCode -eq 0) { $log.Output.Trim() } else { '' }
        $parts = New-Object 'System.Collections.Generic.List[string]'
        if ($s.Changed) { $parts.Add("$($s.Changed) changed") }
        if ($s.Untracked) { $parts.Add("$($s.Untracked) untracked") }
        if ($s.Conflicts) { $parts.Add("$($s.Conflicts) conflicts") }
        if ($s.Ahead) { $parts.Add("$($s.Ahead) unpushed") }
        if ($s.Behind) { $parts.Add("$($s.Behind) behind") }
        if ($stashes) { $parts.Add("$stashes stashed") }
        if (-not $s.Upstream -and $last) { $parts.Add('no upstream') }
        $state = if ($parts.Count) { $parts -join ', ' } else { 'Clean' }
        [pscustomobject]@{ IsRepo=$true; State=$state; Branch=$s.Branch; Upstream=$s.Upstream; Ahead=$s.Ahead; Behind=$s.Behind; Changed=$s.Changed; Untracked=$s.Untracked; Conflicts=$s.Conflicts; Stashes=$stashes; LastCommit=$last; Error='' }
    } catch {
        [pscustomobject]@{ IsRepo=$true; State='Git error'; Branch=''; Upstream=''; Ahead=0; Behind=0; Changed=0; Untracked=0; Conflicts=0; Stashes=0; LastCommit=''; Error=$_.Exception.Message }
    }
}

# Classify a directory as generated/dependency content, or $null for source.
# $Rel is relative to the project root; $Parent is the parent directory path.
function Get-GeneratedKind([string]$Name,[string]$FullPath,[string]$ParentPath,[bool]$AtRoot,[bool]$IsUnity) {
    if ($Name -eq '.git') { return 'Git history' }
    if ($script:GeneratedNames.ContainsKey($Name)) { return $script:GeneratedNames[$Name] }
    if ($Name -in @('.venv','venv','env','.env') -and (Test-Path -LiteralPath (Join-Path $FullPath 'pyvenv.cfg') -PathType Leaf)) { return 'Python environment' }
    if ($AtRoot -and $IsUnity -and $Name -in @('Library','Temp','Obj','obj','Logs','Build','Builds')) { return 'Unity generated' }
    if ($Name -in @('bin','obj') -and @(Get-ChildItem -LiteralPath $ParentPath -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @('.csproj','.fsproj','.vbproj') }).Count) { return '.NET build output' }
    if ($Name -eq 'target' -and ((Test-Path -LiteralPath (Join-Path $ParentPath 'Cargo.toml')) -or (Test-Path -LiteralPath (Join-Path $ParentPath 'pom.xml')))) { return 'Build output' }
    if ($Name -eq 'build' -and ((Test-Path -LiteralPath (Join-Path $ParentPath 'build.gradle')) -or (Test-Path -LiteralPath (Join-Path $ParentPath 'build.gradle.kts')))) { return 'Build output' }
    return $null
}

# Single read-only walk. Never follows links. Sizes are logical bytes.
# Returns totals split into source / generated / Git history, plus findings
# relevant to archiving (links, long paths, unreadable folders, secrets).
function Measure-ProjectTree([string]$Path) {
    $root = [IO.Path]::GetFullPath($Path).TrimEnd('\')
    $isUnity = Test-Path -LiteralPath (Join-Path $root 'ProjectSettings\ProjectVersion.txt') -PathType Leaf
    $r = [ordered]@{
        TotalBytes=[long]0; SourceBytes=[long]0; GeneratedBytes=[long]0; GitBytes=[long]0
        FileCount=0; SourceFileCount=0; NewestSourceUtc=[DateTime]::MinValue
        Generated=(New-Object 'System.Collections.Generic.List[object]'); GeneratedDirs=(New-Object 'System.Collections.Generic.List[object]')
        LinksInSource=(New-Object 'System.Collections.Generic.List[string]'); LinksInGenerated=0
        LongPaths=(New-Object 'System.Collections.Generic.List[string]'); Unreadable=(New-Object 'System.Collections.Generic.List[string]')
        Sensitive=(New-Object 'System.Collections.Generic.List[string]')
    }
    # Per-kind totals: a local lookup feeding a list of records. A hashtable is
    # not exposed on the result: PS 5.1's binder fails ("Argument types do not
    # match") when such nested Keys are enumerated inside other functions.
    $kindTotals = @{}
    # Stack frames: path, kind (null = source), owning generated-dir record.
    $stack = New-Object 'System.Collections.Generic.Stack[object]'
    $stack.Push(@{ Path=$root; Kind=$null; Rec=$null })
    while ($stack.Count) {
        $f = $stack.Pop()
        try { $entries = @((New-Object IO.DirectoryInfo $f.Path).EnumerateFileSystemInfos()) }
        catch [IO.PathTooLongException] { $r.LongPaths.Add($f.Path); continue }
        catch { $r.Unreadable.Add($f.Path + ' : ' + $_.Exception.InnerException.Message); continue }
        foreach ($e in $entries) {
            $full = $e.FullName
            if ($full.Length -ge 248) { $r.LongPaths.Add($full) }
            $rel = $full.Substring($root.Length + 1)
            if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                if ($null -eq $f.Kind) { $r.LinksInSource.Add($rel) } else { $r.LinksInGenerated++ }
                continue
            }
            if ($e -is [IO.DirectoryInfo]) {
                if ($null -eq $f.Kind) {
                    $kind = Get-GeneratedKind $e.Name $full $f.Path ($f.Path -eq $root) $isUnity
                    if ($kind) {
                        $rec = [pscustomobject]@{ Path=$rel; Kind=$kind; Bytes=[long]0 }
                        $r.GeneratedDirs.Add($rec)
                        $stack.Push(@{ Path=$full; Kind=$kind; Rec=$rec })
                        continue
                    }
                }
                $stack.Push(@{ Path=$full; Kind=$f.Kind; Rec=$f.Rec })
                continue
            }
            $len = [long]$e.Length
            $r.TotalBytes += $len; $r.FileCount++
            if ($null -eq $f.Kind) {
                $r.SourceBytes += $len; $r.SourceFileCount++
                if ($e.LastWriteTimeUtc -gt $r.NewestSourceUtc) { $r.NewestSourceUtc = $e.LastWriteTimeUtc }
                if ($e.Name -match $script:SensitivePattern -and $r.Sensitive.Count -lt 200) { $r.Sensitive.Add($rel) }
            } else {
                $f.Rec.Bytes += $len
                if ($f.Kind -eq 'Git history') { $r.GitBytes += $len } else { $r.GeneratedBytes += $len }
                if (-not $kindTotals.ContainsKey($f.Kind)) {
                    $kindTotals[$f.Kind] = [pscustomobject]@{ Kind=$f.Kind; Bytes=[long]0 }
                    $r.Generated.Add($kindTotals[$f.Kind])
                }
                $kindTotals[$f.Kind].Bytes += $len
            }
        }
    }
    [pscustomobject]$r
}

# StrictMode-safe sum (Measure-Object returns nothing for empty input).
function Get-Sum($Items,[string]$Property) {
    $t = [long]0
    foreach ($i in $Items) { if ($null -ne $i) { $t += [long]$i.$Property } }
    $t
}
function Format-Bytes([long]$b) {
    if ($b -ge 1GB) { '{0:N2} GB' -f ($b/1GB) } elseif ($b -ge 1MB) { '{0:N1} MB' -f ($b/1MB) } elseif ($b -ge 1KB) { '{0:N0} KB' -f ($b/1KB) } else { "$b B" }
}

# Full read-only report for one project folder.
function Get-ProjectReport([string]$Path,[string]$Location,[int]$InactiveDays=90) {
    $t = Get-ProjectTypeInfo $Path
    $g = Get-GitInfo $Path
    $m = Measure-ProjectTree $Path
    $lastUtc = $m.NewestSourceUtc
    if ($g.LastCommit) { try { $c = [DateTime]::Parse($g.LastCommit).ToUniversalTime(); if ($c -gt $lastUtc) { $lastUtc = $c } } catch { } }
    $inactive = ($lastUtc -ne [DateTime]::MinValue -and ([DateTime]::UtcNow - $lastUtc).TotalDays -gt $InactiveDays)
    [pscustomobject]@{
        Name = Split-Path -Leaf $Path; Path = $Path; Location = $Location
        Types = $t.Types; PackageManager = $t.PackageManager; Lockfiles = $t.Lockfiles; UnityVersion = $t.UnityVersion
        Git = $g.IsRepo; GitBranch = $g.Branch; GitState = $g.State; GitChanged = $g.Changed; GitUntracked = $g.Untracked
        GitUnpushed = $g.Ahead; GitStashes = $g.Stashes; GitNoUpstream = ($g.IsRepo -and -not $g.Upstream); GitError = $g.Error
        TotalBytes = $m.TotalBytes; SourceBytes = $m.SourceBytes; GeneratedBytes = $m.GeneratedBytes; GitBytes = $m.GitBytes
        FileCount = $m.FileCount
        Generated = $m.Generated.ToArray()
        # .ToArray(), not @(): PS 5.1's array binder throws "Argument types do
        # not match" on @($obj.GenericListProperty) inside compiled functions.
        GeneratedDirs = $m.GeneratedDirs.ToArray()
        LastActivity = if ($lastUtc -eq [DateTime]::MinValue) { '' } else { $lastUtc.ToLocalTime().ToString('yyyy-MM-dd HH:mm') }
        Inactive = $inactive
        LinksInSource = $m.LinksInSource.ToArray(); LongPaths = $m.LongPaths.Count; Unreadable = $m.Unreadable.ToArray(); Sensitive = $m.Sensitive.ToArray()
        ScannedAt = (Get-Date).ToString('o')
    }
}

# Direct child folders of the configured project roots. External roots are
# included only when the registered external drive is verified online.
function Get-ProjectFolders($Settings) {
    $roots = @(foreach ($r in $Settings.ActiveProjectRoots) { [pscustomobject]@{ Root=$r; Location='Active (C:)' } })
    if (Test-ExternalDrive) {
        foreach ($r in $Settings.ExternalProjectRoots) {
            $loc = if ($r -eq $Settings.ArchiveRoot) { 'Archived (external)' } else { 'External' }
            $roots += [pscustomobject]@{ Root=$r; Location=$loc }
        }
    }
    foreach ($r in $roots) {
        if (-not (Test-Path -LiteralPath $r.Root -PathType Container)) { continue }
        foreach ($d in @(Get-ChildItem -LiteralPath $r.Root -Directory -Force -ErrorAction SilentlyContinue)) {
            if (Test-Link $d) { continue }
            if ($d.Name.StartsWith('.pcc-')) { continue }   # our own staging / manifests
            [pscustomobject]@{ Path=$d.FullName; Location=$r.Location; Root=$r.Root }
        }
    }
}

function Get-ProjectIndexPath { Join-Path (Get-ManagementRoot) 'Logs\Projects\ProjectIndex.json' }

# --- Hashing / copying -------------------------------------------------------
function Get-FileSha256([string]$Path) {
    $sha = [Security.Cryptography.SHA256]::Create()
    $fs = [IO.File]::Open($Path, 'Open', 'Read', 'Read')
    try { ([BitConverter]::ToString($sha.ComputeHash($fs))).Replace('-','') } finally { $fs.Dispose(); $sha.Dispose() }
}
# Copy one file while hashing the bytes actually read. CreateNew guarantees
# that an existing destination is never overwritten.
function Copy-FileHashed([string]$Source,[string]$Destination,[long]$ExpectedLength) {
    $sha = [Security.Cryptography.SHA256]::Create()
    $in = [IO.File]::Open($Source, 'Open', 'Read', 'Read')
    try {
        $out = [IO.File]::Open($Destination, 'CreateNew', 'Write', 'None')
        try {
            $buf = New-Object byte[] 1048576; $total = [long]0
            while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) {
                [void]$sha.TransformBlock($buf, 0, $n, $null, 0); $out.Write($buf, 0, $n); $total += $n
            }
            [void]$sha.TransformFinalBlock($buf, 0, 0)
        } finally { $out.Dispose() }
    } finally { $in.Dispose() }
    if ($total -ne $ExpectedLength) { throw "Source changed while copying: $Source" }
    $hash = ([BitConverter]::ToString($sha.Hash)).Replace('-',''); $sha.Dispose()
    $hash
}

# Enumerate files and directories under $Root (relative paths), skipping the
# relative directories in $Exclude. Throws on links, long paths or unreadable
# folders, because a faithful copy is then impossible.
function Get-TreeListing([string]$Root,[string[]]$Exclude=@()) {
    $root = [IO.Path]::GetFullPath($Root).TrimEnd('\')
    $ex = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($e in $Exclude) { if ($e) { [void]$ex.Add($e.TrimEnd('\')) } }
    $files = New-Object 'System.Collections.Generic.List[object]'
    $dirs = New-Object 'System.Collections.Generic.List[string]'
    $stack = New-Object 'System.Collections.Generic.Stack[string]'; $stack.Push($root)
    while ($stack.Count) {
        $p = $stack.Pop()
        try { $entries = @((New-Object IO.DirectoryInfo $p).EnumerateFileSystemInfos()) }
        catch { throw "Cannot read folder '$p': $($_.Exception.InnerException.Message)" }
        foreach ($e in $entries) {
            $rel = $e.FullName.Substring($root.Length + 1)
            if ($e.FullName.Length -ge 248) { throw "Path too long for safe copying (enable Windows long paths or shorten): $($e.FullName)" }
            if ($e -is [IO.DirectoryInfo] -and $ex.Contains($rel)) { continue }
            if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Link (junction or symbolic link) found; refusing: $($e.FullName)" }
            if ($e -is [IO.DirectoryInfo]) { $dirs.Add($rel); $stack.Push($e.FullName) }
            else { $files.Add([pscustomobject]@{ Rel=$rel; Length=[long]$e.Length; Ticks=$e.LastWriteTimeUtc.Ticks; Attributes=$e.Attributes }) }
        }
    }
    [pscustomobject]@{ Files=$files; Directories=$dirs }
}

# Files.tsv: one entry per line: F<TAB>length<TAB>utcTicks<TAB>sha256<TAB>relpath
# or D<TAB><TAB><TAB><TAB>relpath. Windows file names cannot contain tabs.
function Write-FileList([string]$Path,$Directories,$Files) {
    $w = New-Object IO.StreamWriter($Path, $false, (New-Object Text.UTF8Encoding $false))
    try {
        foreach ($d in $Directories) { $w.WriteLine("D`t`t`t`t$d") }
        foreach ($f in $Files) { $w.WriteLine("F`t$($f.Length)`t$($f.Ticks)`t$($f.Hash)`t$($f.Rel)") }
    } finally { $w.Dispose() }
}
function Read-FileList([string]$Path) {
    $files = New-Object 'System.Collections.Generic.List[object]'; $dirs = New-Object 'System.Collections.Generic.List[string]'
    foreach ($line in [IO.File]::ReadLines($Path)) {
        if (-not $line) { continue }
        $c = $line.Split("`t")
        if ($c.Count -ne 5) { throw "Corrupt manifest line in $Path" }
        if ($c[0] -eq 'D') { $dirs.Add($c[4]) }
        elseif ($c[0] -eq 'F') { $files.Add([pscustomobject]@{ Rel=$c[4]; Length=[long]$c[1]; Ticks=[long]$c[2]; Hash=$c[3] }) }
        else { throw "Corrupt manifest line in $Path" }
    }
    [pscustomobject]@{ Files=$files; Directories=$dirs }
}

# Copy a listing from $Source into $Destination (which must not exist),
# hashing during copy, then re-read and verify every destination file.
# $Expected (optional) maps rel -> hash that the copied bytes must match.
function Copy-TreeVerified([string]$Source,[string]$Destination,$Listing,[hashtable]$Expected,[scriptblock]$Progress) {
    if (Test-Path -LiteralPath $Destination) { throw "Destination already exists: $Destination" }
    New-Item -ItemType Directory -Path $Destination -ErrorAction Stop | Out-Null
    foreach ($d in $Listing.Directories) { [void][IO.Directory]::CreateDirectory((Join-Path $Destination $d)) }
    $i = 0; $n = $Listing.Files.Count; $copied = [long]0
    foreach ($f in $Listing.Files) {
        $i++
        $src = Join-Path $Source $f.Rel; $dst = Join-Path $Destination $f.Rel
        $h = Copy-FileHashed $src $dst $f.Length
        if ($Expected -and $Expected[$f.Rel] -ne $h) { throw "Content does not match the manifest: $($f.Rel)" }
        $f | Add-Member -NotePropertyName Hash -NotePropertyValue $h -Force
        [IO.File]::SetLastWriteTimeUtc($dst, (New-Object DateTime ([long]$f.Ticks, [DateTimeKind]::Utc)))
        if ($f.PSObject.Properties['Attributes']) {
            $keep = [IO.FileAttributes]($f.Attributes -band ([IO.FileAttributes]::ReadOnly -bor [IO.FileAttributes]::Hidden -bor [IO.FileAttributes]::System -bor [IO.FileAttributes]::Archive))
            if ($keep) { [IO.File]::SetAttributes($dst, $keep) }
        }
        $copied += $f.Length
        if ($Progress -and ($i % 500 -eq 0 -or $i -eq $n)) { & $Progress "Copied $i of $n files ($(Format-Bytes $copied))" }
    }
    # Verification pass: re-read every destination file from disk.
    $i = 0
    foreach ($f in $Listing.Files) {
        $i++
        $dst = Join-Path $Destination $f.Rel
        $fi = New-Object IO.FileInfo $dst
        if (-not $fi.Exists -or $fi.Length -ne $f.Length) { throw "Verification failed (size): $($f.Rel)" }
        if ((Get-FileSha256 $dst) -ne $f.Hash) { throw "Verification failed (SHA-256): $($f.Rel)" }
        if ($Progress -and ($i % 500 -eq 0 -or $i -eq $n)) { & $Progress "Verified $i of $n files" }
    }
    $extra = Get-TreeListing $Destination
    if ($extra.Files.Count -ne $n) { throw "Verification failed: destination has $($extra.Files.Count) files, expected $n." }
    [pscustomobject]@{ Files=$n; Bytes=$copied }
}

# --- Archive / restore -------------------------------------------------------
function Get-ArchiveStoreRoot { Join-Path (Get-ManagementRoot) 'Archives' }
function New-OperationId([string]$Name) { '{0}-{1}-{2}' -f ($Name -replace '[^A-Za-z0-9_-]','_'), (Get-Date -Format 'yyyyMMdd-HHmmss'), ([guid]::NewGuid().ToString('N').Substring(0,6)) }
function Read-ArchiveManifest([string]$Id) {
    if ($Id -notmatch '^[A-Za-z0-9_-]+$') { throw 'Invalid archive id.' }
    $dir = Join-Path (Get-ArchiveStoreRoot) $Id
    $m = ConvertFrom-Json -InputObject (Get-Content -LiteralPath (Join-Path $dir 'Manifest.json') -Raw)
    $m | Add-Member -NotePropertyName LocalRecord -NotePropertyValue $dir -Force
    $m
}
function Get-ArchiveRecords {
    $root = Get-ArchiveStoreRoot
    if (-not (Test-Path -LiteralPath $root)) { return }
    foreach ($d in @(Get-ChildItem -LiteralPath $root -Directory | Sort-Object Name -Descending)) {
        try { Read-ArchiveManifest $d.Name } catch { Write-Warning "Unreadable archive record $($d.Name): $($_.Exception.Message)" }
    }
}
function Save-ArchiveManifest($Manifest) {
    $copy = $Manifest | Select-Object * -ExcludeProperty LocalRecord
    Write-JsonAtomic $copy (Join-Path (Join-Path (Get-ArchiveStoreRoot) $Manifest.Id) 'Manifest.json')
    # Best-effort mirror beside the archive so the external drive is
    # self-describing. Failure here never affects the local record.
    if ($Manifest.ArchivePath -and (Test-Path -LiteralPath (Split-Path -Parent $Manifest.ArchivePath))) {
        try {
            $mirror = Join-Path (Split-Path -Parent $Manifest.ArchivePath) ('.pcc-manifests\' + $Manifest.Id)
            New-Item -ItemType Directory -Path $mirror -Force | Out-Null
            Save-Json $copy (Join-Path $mirror 'Manifest.json')
            $tsv = Join-Path (Join-Path (Get-ArchiveStoreRoot) $Manifest.Id) 'Files.tsv'
            if (Test-Path -LiteralPath $tsv) { Copy-Item -LiteralPath $tsv -Destination (Join-Path $mirror 'Files.tsv') -Force }
        } catch { Write-Warning "Could not update the manifest copy on the archive drive: $($_.Exception.Message)" }
    }
}

function Assert-ProjectFolder([string]$Path,[string[]]$Roots) {
    if (-not $Path -or -not [IO.Path]::IsPathRooted($Path)) { throw 'A complete project path is required.' }
    $full = [IO.Path]::GetFullPath($Path).TrimEnd('\')
    $ok = $false
    foreach ($r in $Roots) {
        if ((Test-PathUnder $full $r) -and ((Split-Path -Parent $full).TrimEnd('\') -ieq [IO.Path]::GetFullPath($r).TrimEnd('\'))) { $ok = $true }
    }
    if (-not $ok) { throw "Not a direct project folder under an approved root: $full" }
    Assert-NoReparseAncestors $full
    if (-not (Test-Path -LiteralPath $full -PathType Container)) { throw "Project folder not found: $full" }
    $full
}

# Directories that may be left out of an archive: only top-level-of-their-tree
# dependency folders that Cleanup also accepts (marker + lockfile present).
function Get-ExcludableDependencies([string]$ProjectPath,$Report) {
    foreach ($g in $Report.GeneratedDirs) {
        $full = Join-Path $ProjectPath $g.Path
        $kind = Get-ProjectCandidate $full
        if (-not $kind) { continue }
        $parent = Split-Path -Parent $full
        $locked = switch ($kind) {
            'Node dependencies' { @('package-lock.json','npm-shrinkwrap.json','pnpm-lock.yaml','yarn.lock','bun.lock','bun.lockb') | Where-Object { Test-Path -LiteralPath (Join-Path $parent $_) -PathType Leaf } }
            'Python environment' { @('uv.lock','poetry.lock','requirements.txt') | Where-Object { Test-Path -LiteralPath (Join-Path $parent $_) -PathType Leaf } }
            'Unity generated Library' { 'ProjectSettings' }
        }
        if (@($locked).Count) { [pscustomobject]@{ Path=$g.Path; Kind=$kind; Bytes=$g.Bytes } }
    }
}

# Read-only preflight: what an archive would contain and every reason to
# stop or think twice. Blockers prevent archiving; warnings need consent.
function New-ArchivePreflight([string]$ProjectPath,$Settings,[switch]$ExcludeDependencies) {
    $src = Assert-ProjectFolder $ProjectPath $Settings.ActiveProjectRoots
    $report = Get-ProjectReport $src 'Active (C:)' $Settings.InactiveDays
    $blockers = New-Object 'System.Collections.Generic.List[string]'; $warnings = New-Object 'System.Collections.Generic.List[string]'
    $excl = @(); if ($ExcludeDependencies) { $excl = @(Get-ExcludableDependencies $src $report) }
    $exclPaths = @($excl | ForEach-Object { $_.Path })
    $exclBytes = (Get-Sum $excl Bytes)
    # Links are only acceptable inside folders that will be excluded.
    if ($report.LinksInSource.Count) { $blockers.Add("$($report.LinksInSource.Count) link(s) in project files, e.g. $($report.LinksInSource[0]). Links cannot be archived faithfully.") }
    $genWithLinks = @($report.GeneratedDirs | Where-Object { $_.Path -notin $exclPaths })
    if ($report.LongPaths) { $blockers.Add("$($report.LongPaths) path(s) are 248+ characters. Windows long paths are disabled; shorten them or exclude dependencies.") }
    if ($report.Unreadable.Count) { $blockers.Add("$($report.Unreadable.Count) folder(s) cannot be read: $($report.Unreadable[0])") }
    $archiveRoot = $Settings.ArchiveRoot
    $online = $true
    try { Assert-ExternalPath $archiveRoot -NoCache } catch { $online = $false; $blockers.Add($_.Exception.Message) }
    $needed = [long]($report.TotalBytes - $exclBytes)
    $free = [long]0
    if ($online) {
        $vol = Get-VolumeIdentity $archiveRoot.Substring(0,1)
        if ($null -eq $vol) { $blockers.Add('Archive volume unavailable.') }
        else {
            $free = $vol.FreeBytes
            if ($free -lt ($needed + [long]($needed * 0.05) + 1GB)) { $blockers.Add("Not enough free space on the archive drive: needs $(Format-Bytes $needed) plus margin, $(Format-Bytes $free) free.") }
        }
    }
    if ($report.Git) {
        if ($report.GitError) { $warnings.Add("Git status unavailable: $($report.GitError)") }
        if ($report.GitChanged -or $report.GitUntracked) { $warnings.Add("Uncommitted work: $($report.GitChanged) changed, $($report.GitUntracked) untracked file(s). They WILL be archived exactly as they are.") }
        if ($report.GitUnpushed) { $warnings.Add("$($report.GitUnpushed) unpushed commit(s). The archive holds the only copy outside this PC's remote.") }
        if ($report.GitStashes) { $warnings.Add("$($report.GitStashes) stash entr(ies). Stashes are inside .git and will be archived.") }
        if ($report.GitNoUpstream) { $warnings.Add('Branch has no upstream remote. The archive may be the only backup.') }
    } else { $warnings.Add('Not a Git repository. The archive will be the only copy of this project.') }
    if ($report.Sensitive.Count) { $warnings.Add("$($report.Sensitive.Count) credential/database-like file(s), e.g. $($report.Sensitive[0]). They are copied, not discarded; the archive drive is not encrypted by this tool.") }
    if ($excl.Count) { $warnings.Add("Excluded regeneratable dependencies ($(Format-Bytes $exclBytes)): $($exclPaths -join ', '). They will NOT be in the archive and must be restored from lockfiles.") }
    $dest = Join-Path $archiveRoot $report.Name
    if (Test-Path -LiteralPath $dest) { $dest = Join-Path $archiveRoot ($report.Name + '-' + (Get-Date -Format 'yyyyMMdd-HHmmss')); $warnings.Add("An archive named $($report.Name) already exists; this one will be $dest.") }
    [pscustomobject]@{
        ProjectPath=$src; ProjectName=$report.Name; ArchivePath=$dest; ArchiveRoot=$archiveRoot
        TotalBytes=$report.TotalBytes; ArchiveBytes=$needed; FileCount=$report.FileCount; FreeBytes=$free
        Excluded=@($excl); Blockers=@($blockers); Warnings=@($warnings); Report=$report; CreatedAt=(Get-Date).ToString('o')
    }
}

function Invoke-ProjectArchive([string]$ProjectPath,$Settings,[switch]$ExcludeDependencies,[scriptblock]$Progress) {
    $pre = New-ArchivePreflight $ProjectPath $Settings -ExcludeDependencies:$ExcludeDependencies
    if ($pre.Blockers.Count) { throw ("Archive refused:`r`n - " + ($pre.Blockers -join "`r`n - ")) }
    $src = $pre.ProjectPath
    $exclude = @($pre.Excluded | ForEach-Object { $_.Path })
    $listing = Get-TreeListing $src $exclude
    $id = New-OperationId $pre.ProjectName
    $local = Join-Path (Get-ArchiveStoreRoot) $id
    New-Item -ItemType Directory -Path $local -Force | Out-Null
    $vol = Get-VolumeIdentity $pre.ArchiveRoot.Substring(0,1)
    $manifest = [pscustomobject][ordered]@{
        Schema=1; Id=$id; ProjectName=$pre.ProjectName; SourcePath=$src; ArchivePath=$pre.ArchivePath
        ArchiveVolumeGuid=$vol.VolumeGuid; ArchiveVolumeSerial=$vol.SerialNumber
        Status='Copying'; Started=(Get-Date).ToString('o'); Completed=''; FileCount=$listing.Files.Count
        TotalBytes=(Get-Sum $listing.Files Length); ExcludedDirectories=$exclude
        Git=[pscustomobject]@{ Branch=$pre.Report.GitBranch; State=$pre.Report.GitState }
        SourceRemoved=$false; SourceRemovedAt=''; Restores=@(); Warnings=@($pre.Warnings)
    }
    $manifest | Add-Member -NotePropertyName LocalRecord -NotePropertyValue $local   # not persisted
    Save-ArchiveManifest $manifest
    if (-not (Test-Path -LiteralPath $pre.ArchiveRoot)) { New-Item -ItemType Directory -Path $pre.ArchiveRoot -ErrorAction Stop | Out-Null }
    $staging = Join-Path $pre.ArchiveRoot ('.pcc-staging-' + $id)
    try {
        $r = Copy-TreeVerified $src $staging $listing $null $Progress
        # Confirm the source did not change while it was being copied.
        $after = Get-TreeListing $src $exclude
        $diff = Compare-Listing $listing $after
        if ($diff) { throw "The project changed during archiving ($diff). The source is untouched; close editors and try again." }
        Assert-ExternalPath $pre.ArchiveRoot -NoCache
        if (Test-Path -LiteralPath $pre.ArchivePath) { throw "Destination appeared during archiving: $($pre.ArchivePath)" }
        [IO.Directory]::Move($staging, $pre.ArchivePath)
        Write-FileList (Join-Path $local 'Files.tsv') $listing.Directories $listing.Files
        $manifest.Status = 'Verified'; $manifest.Completed = (Get-Date).ToString('o')
        Save-ArchiveManifest $manifest
        $manifest
    } catch {
        $manifest.Status = 'Failed'; $manifest.Completed = (Get-Date).ToString('o')
        $manifest | Add-Member -NotePropertyName Error -NotePropertyValue $_.Exception.Message -Force
        $manifest | Add-Member -NotePropertyName StagingPath -NotePropertyValue $staging -Force
        try { Save-ArchiveManifest $manifest } catch { }
        throw "Archive failed; the project on C: was not modified. Partial copy (if any): $staging. $($_.Exception.Message)"
    }
}

# Returns '' when both listings describe the same files (path, size, time).
function Compare-Listing($A,$B) {
    $map = @{}
    foreach ($f in $A.Files) { $map[$f.Rel.ToLowerInvariant()] = $f }
    $changed = 0; $added = 0
    foreach ($f in $B.Files) {
        $k = $f.Rel.ToLowerInvariant()
        if (-not $map.ContainsKey($k)) { $added++; continue }
        $o = $map[$k]
        if ($o.Length -ne $f.Length -or $o.Ticks -ne $f.Ticks) { $changed++ }
        $map.Remove($k)
    }
    $removed = $map.Count
    if ($changed -or $added -or $removed) { "$changed changed, $added new, $removed missing" } else { '' }
}

# Re-hash every archived file against the manifest. Read-only.
function Test-ArchiveIntegrity($Manifest,[scriptblock]$Progress) {
    Assert-ExternalPath $Manifest.ArchivePath -NoCache
    $vol = Get-VolumeIdentity $Manifest.ArchivePath.Substring(0,1)
    if ($null -eq $vol -or $vol.VolumeGuid -ne $Manifest.ArchiveVolumeGuid) { throw 'The archive drive is not the volume recorded in the manifest.' }
    if (-not (Test-Path -LiteralPath $Manifest.ArchivePath -PathType Container)) { throw "Archive folder missing: $($Manifest.ArchivePath)" }
    Assert-NoReparseAncestors $Manifest.ArchivePath
    $list = Read-FileList (Join-Path $Manifest.LocalRecord 'Files.tsv')
    $actual = Get-TreeListing $Manifest.ArchivePath
    $diff = Compare-Listing $list $actual
    if ($diff) { throw "Archive differs from its manifest ($diff)." }
    $i = 0; $n = $list.Files.Count
    foreach ($f in $list.Files) {
        $i++
        if ((Get-FileSha256 (Join-Path $Manifest.ArchivePath $f.Rel)) -ne $f.Hash) { throw "Archive file corrupted or modified: $($f.Rel)" }
        if ($Progress -and ($i % 500 -eq 0 -or $i -eq $n)) { & $Progress "Re-verified $i of $n archived files" }
    }
    $list
}

# Delete a tree without following links: links are removed as entries, their
# targets are never visited. Returns the list of entries that failed.
function Remove-TreeNoFollow([string]$Path) {
    $failures = New-Object 'System.Collections.Generic.List[string]'
    $root = New-Object IO.DirectoryInfo $Path
    if ($root.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Refusing: root is a link: $Path" }
    # Post-order traversal.
    $stack = New-Object 'System.Collections.Generic.Stack[object]'
    $stack.Push(@{ Dir=$root; Done=$false })
    while ($stack.Count) {
        $f = $stack.Pop()
        if ($f.Done) {
            try { $f.Dir.Attributes = [IO.FileAttributes]::Directory; $f.Dir.Delete($false) } catch { $failures.Add("$($f.Dir.FullName) : $($_.Exception.InnerException.Message)") }
            continue
        }
        $stack.Push(@{ Dir=$f.Dir; Done=$true })
        try { $entries = @($f.Dir.EnumerateFileSystemInfos()) } catch { $failures.Add("$($f.Dir.FullName) : $($_.Exception.InnerException.Message)"); continue }
        foreach ($e in $entries) {
            try {
                if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                    # Removes only the link itself (junction / symlink).
                    if ($e -is [IO.DirectoryInfo]) { [IO.Directory]::Delete($e.FullName, $false) } else { [IO.File]::Delete($e.FullName) }
                } elseif ($e -is [IO.DirectoryInfo]) { $stack.Push(@{ Dir=$e; Done=$false }) }
                else { if ($e.Attributes -band [IO.FileAttributes]::ReadOnly) { $e.Attributes = [IO.FileAttributes]::Normal }; $e.Delete() }
            } catch { $failures.Add("$($e.FullName) : $($_.Exception.InnerException.Message)") }
        }
    }
    , $failures
}

function Remove-ProjectSource([string]$ArchiveId,$Settings,[string]$ConfirmName,[scriptblock]$Progress) {
    if (-not $Progress) { $Progress = { param($x) } }
    $m = Read-ArchiveManifest $ArchiveId
    if ($m.Status -ne 'Verified') { throw "Archive status is '$($m.Status)'; only verified archives allow removing the local copy." }
    if ($m.SourceRemoved) { throw 'The local copy was already removed.' }
    if ($ConfirmName -cne $m.ProjectName) { throw 'Confirmation name does not match the project name.' }
    $src = Assert-ProjectFolder $m.SourcePath $Settings.ActiveProjectRoots
    if ($null -ne (Get-Process -ErrorAction SilentlyContinue | Where-Object { try { $_.Path -and (Test-PathUnder $_.Path $src) } catch { $false } } | Select-Object -First 1)) { throw 'A program is running from inside the project folder. Close it first.' }
    & $Progress 'Re-verifying the archive against its manifest (full SHA-256)...'
    $list = Test-ArchiveIntegrity $m $Progress
    & $Progress 'Checking that the project on C: is unchanged since archiving...'
    $now = Get-TreeListing $src @($m.ExcludedDirectories)
    $diff = Compare-Listing $list $now
    if ($diff) { throw "The project on C: changed after archiving ($diff). Nothing was deleted. Archive it again." }
    # Final identity re-check immediately before deletion.
    $src = Assert-ProjectFolder $m.SourcePath $Settings.ActiveProjectRoots
    & $Progress "Deleting $src (permanent; the verified archive is the backup)..."
    $failures = Remove-TreeNoFollow $src
    $m.SourceRemoved = ($failures.Count -eq 0 -and -not (Test-Path -LiteralPath $src))
    $m.SourceRemovedAt = (Get-Date).ToString('o')
    if (-not $m.SourceRemoved) { $m | Add-Member -NotePropertyName SourceRemovalFailures -NotePropertyValue @($failures | Select-Object -First 200) -Force }
    Save-ArchiveManifest $m
    if ($failures.Count) { throw "Local copy only PARTIALLY removed: $($failures.Count) entr(ies) failed, e.g. $($failures[0]). The archive is intact." }
    $m
}

# Restore a verified archive (by id) or copy any external project folder to
# the restore root. Never overwrites; the source on the external drive is kept.
function Invoke-ProjectRestore([string]$ArchiveId,[string]$ExternalPath,$Settings,[string]$TargetName,[scriptblock]$Progress) {
    $m = $null
    if ($ArchiveId) {
        $m = Read-ArchiveManifest $ArchiveId
        if ($m.Status -ne 'Verified') { throw "Archive status is '$($m.Status)'; cannot restore." }
        $src = $m.ArchivePath
        Assert-ExternalPath $src -NoCache
        $vol = Get-VolumeIdentity $src.Substring(0,1)
        if ($null -eq $vol -or $vol.VolumeGuid -ne $m.ArchiveVolumeGuid) { throw 'The archive drive is not the volume recorded in the manifest.' }
        $name = if ($TargetName) { $TargetName } else { $m.ProjectName }
    } else {
        $src = Assert-ProjectFolder $ExternalPath $Settings.ExternalProjectRoots
        Assert-ExternalPath $src -NoCache
        $name = if ($TargetName) { $TargetName } else { Split-Path -Leaf $src }
    }
    if ($name -notmatch '^[A-Za-z0-9][A-Za-z0-9 ._()-]{0,99}$') { throw 'Invalid target folder name.' }
    Assert-NoReparseAncestors $src
    $restoreRoot = $Settings.RestoreRoot
    if ($restoreRoot -notmatch '^C:\\') { throw 'Restore root must be on the internal drive.' }
    New-Item -ItemType Directory -Path $restoreRoot -Force | Out-Null
    Assert-NoReparseAncestors $restoreRoot
    $target = Join-Path $restoreRoot $name
    if (Test-Path -LiteralPath $target) { throw "Target already exists and will not be overwritten: $target" }
    $listing = Get-TreeListing $src
    $expected = $null
    if ($m) {
        $list = Read-FileList (Join-Path $m.LocalRecord 'Files.tsv')
        $diff = Compare-Listing $list $listing
        if ($diff) { throw "Archive differs from its manifest ($diff); restore refused. Inspect the archive folder." }
        $expected = @{}; foreach ($f in $list.Files) { $expected[$f.Rel] = $f.Hash }
    }
    $bytes = (Get-Sum $listing.Files Length)
    $c = Get-VolumeIdentity 'C'
    if ($c.FreeBytes -lt ($bytes + [long]($bytes * 0.05) + 5GB)) { throw "Not enough free space on C: ($(Format-Bytes $bytes) needed plus 5 GB reserve)." }
    $id = New-OperationId $name
    $staging = Join-Path $restoreRoot ('.pcc-staging-' + $id)
    try {
        $r = Copy-TreeVerified $src $staging $listing $expected $Progress
        if (Test-Path -LiteralPath $target) { throw "Target appeared during restore: $target" }
        [IO.Directory]::Move($staging, $target)
    } catch {
        throw "Restore failed; nothing was overwritten. Partial copy (if any): $staging. $($_.Exception.Message)"
    }
    $record = [pscustomobject]@{ RestoredTo=$target; RestoredAt=(Get-Date).ToString('o'); Files=$r.Files; Bytes=$r.Bytes; Source=$src }
    if ($m) { $m.Restores = @($m.Restores) + $record; Save-ArchiveManifest $m }
    $record
}
