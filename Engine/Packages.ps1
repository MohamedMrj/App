#requires -Version 5.1
# Package inventory: libraries and tools installed for coding projects, on the whole PC.
# READ ONLY and it never runs pip, npm, uv or any other tool: it only reads the folders those
# tools leave behind (dist-info, package.json, extension folders). So it is fast, safe, works
# when the tools are missing, and cannot change anything. No network code lives here (the
# optional online check is in PackagesOnline.ps1). ASCII-only on purpose.

# Folder = the package's own folder (for Python: its dist-info folder), used for sizes.
function New-PackageRow([string]$Ecosystem, [string]$Name, [string]$Version, [string]$Scope, [string]$Owner, [string]$Location, [string]$Folder = '') {
    [pscustomobject]@{ Ecosystem = $Ecosystem; Name = $Name; Version = $Version; Scope = $Scope; Owner = $Owner; Location = $Location; Folder = $Folder }
}

# "typing_extensions-4.12.2.dist-info" -> name, version (version never contains a dash).
function ConvertFrom-DistInfoName([string]$Folder) {
    if ($Folder -notmatch '^(?<n>.+)-(?<v>[^-]+)\.dist-info$') { return $null }
    [pscustomobject]@{ Name = $Matches['n']; Version = $Matches['v'] }
}

# "ms-python.python-2024.1.0-win32-x64" -> id, version (a platform suffix is dropped).
function ConvertFrom-ExtensionFolder([string]$Folder) {
    if ($Folder -notmatch '^(?<id>[^.\s]+\.[^\s]+?)-(?<v>\d+(\.\d+)*)(-[A-Za-z0-9_.]+)*$') { return $null }
    [pscustomobject]@{ Id = $Matches['id']; Version = $Matches['v'] }
}

function Get-DirectoryNames([string]$Path) {
    if (-not [IO.Directory]::Exists($Path)) { return @() }
    try { @((New-Object IO.DirectoryInfo $Path).GetDirectories()) } catch { @() }
}

# Python packages of one environment (a .venv, a uv tool, a pipx venv, or a site-packages folder).
function Get-PythonPackages([string]$SitePackages, [string]$Scope, [string]$Owner) {
    foreach ($d in (Get-DirectoryNames $SitePackages)) {
        $p = ConvertFrom-DistInfoName $d.Name
        if ($p) { New-PackageRow 'Python' $p.Name $p.Version $Scope $Owner $SitePackages $d.FullName }
    }
}

# Node packages directly inside one node_modules folder (scoped @x/y included).
# Only the top level is read: for pnpm this is the project's own dependencies.
function Get-NodePackages([string]$NodeModules, [string]$Scope, [string]$Owner, [int]$Max = 3000) {
    $count = 0
    foreach ($d in (Get-DirectoryNames $NodeModules)) {
        if ($d.Name.StartsWith('.')) { continue }
        $targets = if ($d.Name.StartsWith('@')) { @(Get-DirectoryNames $d.FullName) } else { @($d) }
        foreach ($t in $targets) {
            $count++; if ($count -gt $Max) { return }
            $name = if ($d.Name.StartsWith('@')) { $d.Name + '/' + $t.Name } else { $t.Name }
            $ver = ''
            $pj = Join-Path $t.FullName 'package.json'
            if ([IO.File]::Exists($pj)) {
                try { $j = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($pj)); if ($j.PSObject.Properties['version']) { $ver = [string]$j.version } } catch { }
            }
            New-PackageRow 'Node' $name $ver $Scope $Owner $NodeModules $t.FullName
        }
    }
}

function Get-EditorExtensions([string]$ExtensionsDir) {
    foreach ($d in (Get-DirectoryNames $ExtensionsDir)) {
        $e = ConvertFrom-ExtensionFolder $d.Name
        if ($e) { New-PackageRow 'VS Code' $e.Id $e.Version 'Editor' 'VS Code' $ExtensionsDir $d.FullName }
    }
}

function Get-NuGetPackages([string]$PackagesDir) {
    foreach ($d in (Get-DirectoryNames $PackagesDir)) {
        $vers = @(Get-DirectoryNames $d.FullName | ForEach-Object { $_.Name })
        New-PackageRow '.NET (NuGet)' $d.Name ($vers -join ', ') 'Cache' 'NuGet' $PackagesDir $d.FullName
    }
}

# uv-managed Python interpreters: folder names like cpython-3.12.4-windows-x86_64-none.
function Get-PythonInterpreters([string]$Dir) {
    foreach ($d in (Get-DirectoryNames $Dir)) {
        if ($d.Name -match '^(?<impl>[a-z]+)-(?<v>\d+(\.\d+)*)') { New-PackageRow 'Python' ($Matches['impl'] + ' (interpreter)') $Matches['v'] 'Interpreter' 'uv' $Dir $d.FullName }
    }
}

# Other places Python packages live: pipx apps, pip --user, conda and similar environments.
# Returns @{ Site; Scope; Owner } entries (only folders that exist). Injectable like everything else.
function Get-PythonExtraPlaces {
    param([string]$UserProfile, [string]$AppData, [string]$LocalAppData, [string]$PipxHome)
    $seen = @{}
    $out = New-Object Collections.Generic.List[object]
    $add = {
        param($site, $scope, $owner)
        $k = $site.ToLowerInvariant()
        if (-not $seen.ContainsKey($k) -and [IO.Directory]::Exists($site)) { $seen[$k] = $true; $out.Add(@{ Site = $site; Scope = $scope; Owner = $owner }) }
    }
    # pipx: each app has its own virtual environment under ...\venvs\<app>.
    $venvDirs = @()
    if ($PipxHome) { $venvDirs += [IO.Path]::Combine($PipxHome, 'venvs') }
    if ($UserProfile) { $venvDirs += [IO.Path]::Combine($UserProfile, '.local', 'pipx', 'venvs') }
    if ($LocalAppData) { $venvDirs += [IO.Path]::Combine($LocalAppData, 'pipx', 'pipx', 'venvs') }
    foreach ($vd in $venvDirs) {
        foreach ($v in (Get-DirectoryNames $vd)) { & $add ([IO.Path]::Combine($v.FullName, 'Lib', 'site-packages')) 'Tool' ('pipx: ' + $v.Name) }
    }
    # pip install --user: %APPDATA%\Python\Python312\site-packages
    if ($AppData) {
        foreach ($v in (Get-DirectoryNames ([IO.Path]::Combine($AppData, 'Python')))) {
            & $add ([IO.Path]::Combine($v.FullName, 'site-packages')) 'User' ('pip --user (' + $v.Name + ')')
        }
    }
    # conda / mamba installs and their named environments.
    $bases = @()
    foreach ($hd in @($UserProfile, $LocalAppData)) {
        if (-not $hd) { continue }
        foreach ($n in 'miniconda3', 'anaconda3', 'miniforge3', 'mambaforge', 'micromamba') { $bases += [IO.Path]::Combine($hd, $n) }
    }
    foreach ($b in $bases) {
        if (-not [IO.Directory]::Exists($b)) { continue }
        $bn = [IO.Path]::GetFileName($b)
        & $add ([IO.Path]::Combine($b, 'Lib', 'site-packages')) 'Environment' ('conda: ' + $bn + ' (base)')
        foreach ($e in (Get-DirectoryNames ([IO.Path]::Combine($b, 'envs')))) { & $add ([IO.Path]::Combine($e.FullName, 'Lib', 'site-packages')) 'Environment' ('conda: ' + $bn + '\' + $e.Name) }
    }
    if ($UserProfile) {
        foreach ($e in (Get-DirectoryNames ([IO.Path]::Combine($UserProfile, '.conda', 'envs')))) { & $add ([IO.Path]::Combine($e.FullName, 'Lib', 'site-packages')) 'Environment' ('conda: ' + $e.Name) }
    }
    $out.ToArray()
}

# The whole inventory. Every location is injectable so tests need no real PC state.
function Get-PackageInventory {
    param($ProjectRoots, [string]$DevRoot, [string]$UserProfile = [Environment]::GetFolderPath('UserProfile'), [string]$AppData = $env:APPDATA,
          [string]$LocalAppData = $env:LOCALAPPDATA, [string]$PipxHome = $env:PIPX_HOME, [scriptblock]$Progress)
    # 1. Projects: each direct child of a project root, its .venv and node_modules.
    foreach ($root in @($ProjectRoots)) {
        foreach ($proj in (Get-DirectoryNames $root)) {
            if (($proj.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or $proj.Name.StartsWith('.')) { continue }
            if ($Progress) { & $Progress "Reading $($proj.Name)" }
            # The project folder itself, and one level below it (a folder that groups several projects).
            $spots = @(@{ Dir = $proj.FullName; Owner = $proj.Name })
            foreach ($sub in (Get-DirectoryNames $proj.FullName)) {
                if (($sub.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or $sub.Name.StartsWith('.') -or $sub.Name -eq 'node_modules') { continue }
                $spots += @{ Dir = $sub.FullName; Owner = ($proj.Name + [char]92 + $sub.Name) }
            }
            foreach ($spot in $spots) {
                foreach ($venv in '.venv', 'venv') {
                    $site = [IO.Path]::Combine($spot.Dir, $venv, 'Lib', 'site-packages')
                    if ([IO.Directory]::Exists($site)) { Get-PythonPackages $site 'Project' $spot.Owner }
                }
                $nm = [IO.Path]::Combine($spot.Dir, 'node_modules')
                if ([IO.Directory]::Exists($nm)) { Get-NodePackages $nm 'Project' $spot.Owner }
            }
        }
    }
    # 2. Python tools installed with uv (each tool is its own environment).
    if ($DevRoot) {
        $tools = [IO.Path]::Combine($DevRoot, 'Environments', 'uv-tools')
        foreach ($t in (Get-DirectoryNames $tools)) {
            $site = [IO.Path]::Combine($t.FullName, 'Lib', 'site-packages')
            if ([IO.Directory]::Exists($site)) { Get-PythonPackages $site 'Tool' ('uv tool: ' + $t.Name) }
        }
        Get-PythonInterpreters ([IO.Path]::Combine($DevRoot, 'SDKs', 'Python'))
        # 3. Global npm packages (configured folder first, then the npm default).
        Get-NodePackages ([IO.Path]::Combine($DevRoot, 'Environments', 'npm-global', 'node_modules')) 'Global' 'npm global'
        Get-NuGetPackages ([IO.Path]::Combine($DevRoot, 'Caches', 'nuget'))
    }
    if ($AppData) { Get-NodePackages ([IO.Path]::Combine($AppData, 'npm', 'node_modules')) 'Global' 'npm global (default)' }
    if ($UserProfile) {
        Get-EditorExtensions ([IO.Path]::Combine($UserProfile, '.vscode', 'extensions'))
        Get-NuGetPackages ([IO.Path]::Combine($UserProfile, '.nuget', 'packages'))
    }
    # 4. Python installed system-wide for the user (python.org installer layout).
    if ($LocalAppData) {
        $py = [IO.Path]::Combine($LocalAppData, 'Programs', 'Python')
        foreach ($v in (Get-DirectoryNames $py)) {
            $site = [IO.Path]::Combine($v.FullName, 'Lib', 'site-packages')
            if ([IO.Directory]::Exists($site)) { Get-PythonPackages $site 'Global' ('Python ' + $v.Name) }
        }
    }
    # 5. Python in other places: pipx apps, pip --user, conda environments.
    foreach ($pl in @(Get-PythonExtraPlaces -UserProfile $UserProfile -AppData $AppData -LocalAppData $LocalAppData -PipxHome $PipxHome)) {
        if ($Progress) { & $Progress ('Reading ' + $pl.Owner) }
        Get-PythonPackages $pl.Site $pl.Scope $pl.Owner
    }
}

# ---- Versions: duplicates and "older" (only among versions found on this PC; no network) ----

# Python treats - _ . as the same character and ignores case; Node and others only ignore case.
function Get-PackageKey($Row) {
    $n = ([string]$Row.Name).ToLowerInvariant()
    if ([string]$Row.Ecosystem -eq 'Python') { $n = [regex]::Replace($n, '[-_.]+', '-') }
    ([string]$Row.Ecosystem) + '|' + $n
}

# -1, 0 or 1. Numbers compare as numbers (1.10 is newer than 1.9); a pre-release (1.0rc1, 2.0-beta)
# is older than the plain release. Anything unparsable compares as text.
function Compare-PackageVersion([string]$A, [string]$B) {
    $pa = [regex]::Match($A, '^[vV]?(?<core>\d+(\.\d+)*)(?<rest>.*)$'); $pb = [regex]::Match($B, '^[vV]?(?<core>\d+(\.\d+)*)(?<rest>.*)$')
    if (-not $pa.Success -or -not $pb.Success) { return [Math]::Sign([string]::Compare($A, $B, [StringComparison]::OrdinalIgnoreCase)) }
    $xa = @($pa.Groups['core'].Value.Split('.')); $xb = @($pb.Groups['core'].Value.Split('.'))
    for ($i = 0; $i -lt [Math]::Max($xa.Count, $xb.Count); $i++) {
        $sa = if ($i -lt $xa.Count) { $xa[$i].TrimStart('0') } else { '' }; $sb = if ($i -lt $xb.Count) { $xb[$i].TrimStart('0') } else { '' }
        if ($sa.Length -ne $sb.Length) { return $(if ($sa.Length -lt $sb.Length) { -1 } else { 1 }) }
        $c = [string]::CompareOrdinal($sa, $sb); if ($c -ne 0) { return [Math]::Sign($c) }
    }
    $pre = '^[-.]?(a|b|c|rc|alpha|beta|pre|preview|dev)\d*'
    $ra = $pa.Groups['rest'].Value; $rb = $pb.Groups['rest'].Value
    $prea = $ra -match $pre; $preb = $rb -match $pre
    if ($prea -and -not $preb) { return -1 }
    if ($preb -and -not $prea) { return 1 }
    if ($prea -and $preb) { return [Math]::Sign([string]::Compare($ra, $rb, [StringComparison]::OrdinalIgnoreCase)) }
    0
}

# Places that count for duplicates. Caches keep several versions on purpose, interpreters are not libraries.
function Test-PackageInVersionScope($Row) {
    $s = [string]$Row.Scope
    ($s -ne 'Cache' -and $s -ne 'Interpreter' -and [string]$Row.Version -ne '')
}

# Same rows plus Status and Newest. Status is empty when a package has one version (or only one place);
# "Newest of 3 versions" / "Older: 2.31.0 (newest on this PC: 2.32.0)" when it appears at several versions.
function Add-PackageStatus($Rows) {
    $groups = @{}
    foreach ($r in @($Rows)) { if (Test-PackageInVersionScope $r) { $k = Get-PackageKey $r; if (-not $groups.ContainsKey($k)) { $groups[$k] = @() }; $groups[$k] += $r } }
    $info = @{}
    foreach ($k in $groups.Keys) {
        $vers = @($groups[$k] | ForEach-Object { [string]$_.Version } | Sort-Object -Unique)
        $newest = $vers[0]; foreach ($v in $vers) { if ((Compare-PackageVersion $v $newest) -gt 0) { $newest = $v } }
        $info[$k] = @{ Count = $vers.Count; Newest = $newest }
    }
    foreach ($r in @($Rows)) {
        $o = [ordered]@{}; foreach ($p in $r.PSObject.Properties) { $o[$p.Name] = $p.Value }
        $status = ''; $newest = ''
        if (Test-PackageInVersionScope $r) {
            $i = $info[(Get-PackageKey $r)]
            if ($i.Count -gt 1) {
                $newest = $i.Newest
                $status = if ((Compare-PackageVersion ([string]$r.Version) $i.Newest) -ge 0) { 'Newest of ' + $i.Count + ' versions' } else { 'Older: newest on this PC is ' + $i.Newest }
            }
        }
        $o['Status'] = $status; $o['Newest'] = $newest
        [pscustomobject]$o
    }
}

# Every place a package is used (same ecosystem and name), as rows sorted by place.
function Get-PackageUsers($Rows, $Row) {
    $key = Get-PackageKey $Row
    @(@($Rows) | Where-Object { (Get-PackageKey $_) -eq $key } | Sort-Object { [string]$_.Scope }, { [string]$_.Owner })
}

# Plain-text answer to "which projects use this package?".
function Get-PackageUsageText($Rows, $Row) {
    $users = @(Get-PackageUsers $Rows $Row)
    $lines = New-Object Collections.Generic.List[string]
    $lines.Add(([string]$Row.Name) + '  (' + [string]$Row.Ecosystem + ')')
    $lines.Add(('Found in {0} place(s) on this PC:' -f $users.Count))
    $lines.Add('')
    foreach ($u in $users) {
        $v = if ([string]$u.Version) { [string]$u.Version } else { 'version unknown' }
        $lines.Add(('  {0}   {1}   [{2}]' -f ([string]$u.Owner).PadRight(34), $v.PadRight(14), [string]$u.Scope))
    }
    $vers = @($users | Where-Object { Test-PackageInVersionScope $_ } | ForEach-Object { [string]$_.Version } | Sort-Object -Unique)
    $lines.Add('')
    if ($vers.Count -gt 1) { $lines.Add(('{0} different versions are installed: {1}. Only versions found on this PC are compared; nothing was looked up online.' -f $vers.Count, ($vers -join ', '))) }
    elseif ($vers.Count -eq 1) { $lines.Add('Every place has the same version.') }
    $lines -join "`r`n"
}

# ---- Sizes (on demand, never during the scan) ----

# Folder or file size. Links are not followed. Stops after MaxEntries files and then says Partial.
function Measure-PackagePath([string]$Path, [int]$MaxEntries = 100000) {
    $r = [pscustomobject]@{ Bytes = [long]0; Partial = $false; Link = $false }
    if ([IO.File]::Exists($Path)) { try { $r.Bytes = ([IO.FileInfo]$Path).Length } catch { $r.Partial = $true }; return $r }
    if (-not [IO.Directory]::Exists($Path)) { return $r }
    try { if (((New-Object IO.DirectoryInfo $Path).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { $r.Link = $true; return $r } } catch { $r.Partial = $true; return $r }
    $stack = New-Object Collections.Generic.Stack[string]; $stack.Push($Path); $seen = 0
    while ($stack.Count -gt 0) {
        $dir = $stack.Pop()
        try { $entries = (New-Object IO.DirectoryInfo $dir).GetFileSystemInfos() } catch { $r.Partial = $true; continue }
        foreach ($e in $entries) {
            $seen++; if ($seen -gt $MaxEntries) { $r.Partial = $true; return $r }
            if (($e.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
            if (($e.Attributes -band [IO.FileAttributes]::Directory) -ne 0) { $stack.Push($e.FullName) } else { $r.Bytes += ([IO.FileInfo]$e).Length }
        }
    }
    $r
}

# The folders that make up one Python package: its dist-info plus the folders or modules named in
# top_level.txt (older tools) or, failing that, the folder named like the package.
function Get-PythonPackageFolders([string]$DistInfo, [string]$Name) {
    $site = [IO.Path]::GetDirectoryName($DistInfo)
    $found = New-Object Collections.Generic.List[string]; $found.Add($DistInfo)
    $tops = @()
    $tl = [IO.Path]::Combine($DistInfo, 'top_level.txt')
    if ([IO.File]::Exists($tl)) { try { $tops = @([IO.File]::ReadAllLines($tl) | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -notmatch '[\\/:]' }) } catch { $tops = @() } }
    if (-not $tops.Count) { $tops = @(($Name -replace '[-.]+', '_'), ($Name -replace '[-.]+', '_').ToLowerInvariant()) }
    foreach ($t in ($tops | Select-Object -Unique)) {
        foreach ($c in ([IO.Path]::Combine($site, $t)), ([IO.Path]::Combine($site, $t + '.py'))) {
            if (([IO.Directory]::Exists($c) -or [IO.File]::Exists($c)) -and -not $found.Contains($c)) { $found.Add($c) }
        }
    }
    $found.ToArray()
}

# Size of one package row: Bytes, Partial (true = a lower bound; Note says why) and a short Text.
function Get-PackageSize($Row, [int]$MaxEntries = 100000) {
    $folder = if ($Row.PSObject.Properties["Folder"]) { [string]$Row.Folder } else { "" }
    $res = [pscustomobject]@{ Bytes = [long]0; Partial = $false; Note = ''; Text = '' }
    if (-not $folder -or -not ([IO.Directory]::Exists($folder) -or [IO.File]::Exists($folder))) { $res.Text = 'Not found'; $res.Note = 'The folder is no longer there.'; return $res }
    $paths = @($folder)
    if ($folder.EndsWith('.dist-info', [StringComparison]::OrdinalIgnoreCase)) {
        $paths = @(Get-PythonPackageFolders $folder ([string]$Row.Name))
        if ($paths.Count -le 1) { $res.Partial = $true; $res.Note = 'Only the package record was found; its library files could not be located.' }
    }
    $left = $MaxEntries; $link = $false
    foreach ($p in $paths) {
        $m = Measure-PackagePath $p $left
        $res.Bytes += $m.Bytes; if ($m.Partial) { $res.Partial = $true; $res.Note = 'Very large: counted only the first part.' }
        if ($m.Link) { $link = $true }
        if ($res.Partial -and $m.Partial) { break }
    }
    if ($link -and $res.Bytes -eq 0) { $res.Text = 'Link'; $res.Partial = $true; $res.Note = 'A link into a shared store (pnpm): the files are stored once for all projects, so no size is counted here.'; return $res }
    $mb = $res.Bytes / 1MB
    $res.Text = if ($res.Bytes -ge 1GB) { ('{0:N1} GB' -f ($res.Bytes / 1GB)) } elseif ($mb -ge 1) { ('{0:N1} MB' -f $mb) } else { ('{0:N0} KB' -f [Math]::Max(1, $res.Bytes / 1KB)) }
    if ($res.Partial) { $res.Text = '>= ' + $res.Text }
    $res
}
