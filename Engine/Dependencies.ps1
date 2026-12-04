#requires -Version 5.1
# Read-only map of what each project depends on: runtimes, package managers, tools, editors' interpreter settings.
# It reads project files only (pyvenv.cfg, package.json, global.json, *.csproj, go.mod, Cargo.toml, ...).
# It never runs a tool, installs anything or changes anything. ASCII-only on purpose.
#
# One row per project and dependency: Project, Needs, Detail (what the project asks for and where that is written),
# ProvidedBy (the real file or folder that satisfies it, or why nothing does), Status.
# Status: OK, Note (works, but worth knowing, e.g. depends on a global install), Broken (points at something that is gone),
#         Missing (the tool is not installed or not visible).

function New-DepRow([string]$Project, [string]$Needs, [string]$Detail, [string]$ProvidedBy, [string]$Status) {
    [pscustomobject]@{ Project = $Project; Needs = $Needs; Detail = $Detail; ProvidedBy = $ProvidedBy; Status = $Status }
}

function Read-DepText([string]$Path) {
    try { if ([IO.File]::Exists($Path)) { return [IO.File]::ReadAllText($Path) } } catch { }
    ''
}

function Get-DepJsonValue($Obj, [string[]]$Path) {
    $cur = $Obj
    foreach ($p in $Path) {
        if ($null -eq $cur) { return $null }
        $prop = $cur.PSObject.Properties[$p]
        if ($null -eq $prop) { return $null }
        $cur = $prop.Value
    }
    $cur
}

function Find-DepTool([string]$Name) {
    $c = Get-Command $Name -ErrorAction SilentlyContinue | Where-Object { $_.CommandType -eq 'Application' } | Select-Object -First 1
    if ($c) { $c.Source } else { '' }
}

function Test-DepUnder([string]$Path, [string]$Folder) {
    if (-not $Path -or -not $Folder) { return $false }
    $a = $Path.TrimEnd('\').ToLowerInvariant(); $b = $Folder.TrimEnd('\').ToLowerInvariant()
    $a -eq $b -or $a.StartsWith($b + '\')
}

# Who provides a tool: found on PATH, or missing.
function New-ToolRow([string]$Project, [string]$Needs, [string]$Detail, [string]$Exe, [scriptblock]$Resolve) {
    $p = & $Resolve $Exe
    if ($p) { New-DepRow $Project $Needs $Detail $p 'OK' }
    else { New-DepRow $Project $Needs $Detail ("$Exe is not on PATH for this dashboard (not installed, or restart the dashboard)") 'Missing' }
}

# A Python environment: where does its interpreter live, and is it still there?
function Get-VenvRows([string]$Project, [string]$VenvDir, [string]$DevRoot) {
    $cfg = Read-DepText (Join-Path $VenvDir 'pyvenv.cfg')
    if (-not $cfg) { return }
    $home_ = ''; $ver = ''
    foreach ($line in ($cfg -split "`r?`n")) {
        if ($line -match '^\s*home\s*=\s*(.+?)\s*$') { $home_ = $Matches[1] }
        elseif ($line -match '^\s*version(_info)?\s*=\s*(.+?)\s*$' -and -not $ver) { $ver = $Matches[2] }
    }
    $name = Split-Path -Leaf $VenvDir
    $detail = if ($ver) { "Python $ver, environment $name\" } else { "Python environment $name\" }
    if (-not $home_) { return (New-DepRow $Project 'Python interpreter' $detail 'pyvenv.cfg does not say which Python it was made from' 'Note') }
    $exe = Join-Path $home_ 'python.exe'
    if (-not [IO.File]::Exists($exe)) {
        return (New-DepRow $Project 'Python interpreter' $detail "$home_ no longer exists. The environment is broken; recreate it (uv sync, or delete $name\ and set it up again)." 'Broken')
    }
    $uvDir = Join-Path $DevRoot 'SDKs\Python'
    $label = if ($ver) { "Python $ver" } else { 'Python' }
    if (Test-DepUnder $home_ $uvDir) { New-DepRow $Project "$label (uv-managed)" $detail "uv-managed: $exe" 'OK' }
    else { New-DepRow $Project "$label (global install)" $detail "Global Python: $exe (this project stops working if that Python is removed)" 'Note' }
}

function Get-FolderDependencies {
    param([string]$Project, [string]$Dir, [string]$DevRoot, [scriptblock]$Resolve, [string]$UnityEditorRoot)
    $has = { param($n) [IO.File]::Exists((Join-Path $Dir $n)) }
    $rows = New-Object System.Collections.Generic.List[object]

    # Python
    $isPy = (& $has 'pyproject.toml') -or (& $has 'requirements.txt') -or (& $has 'setup.py') -or (& $has 'uv.lock') -or (& $has 'Pipfile') -or (& $has '.python-version')
    $venvFound = $false
    foreach ($v in '.venv', 'venv') {
        $vd = Join-Path $Dir $v
        if ([IO.File]::Exists((Join-Path $vd 'pyvenv.cfg'))) { $venvFound = $true; foreach ($r in @(Get-VenvRows $Project $vd $DevRoot)) { if ($r) { $rows.Add($r) } } }
    }
    if ($isPy) {
        $want = ''
        $pv = (Read-DepText (Join-Path $Dir '.python-version')).Trim()
        if ($pv) { $want = "$pv (.python-version)" }
        elseif ((Read-DepText (Join-Path $Dir 'pyproject.toml')) -match '(?m)^\s*requires-python\s*=\s*["'']([^"'']+)["'']') { $want = "$($Matches[1]) (pyproject.toml)" }
        if (-not $venvFound) {
            $rows.Add((New-DepRow $Project 'Python interpreter' ($(if ($want) { "Asks for Python $want" } else { 'Python project' })) 'No environment yet (uv sync creates .venv)' 'Note'))
        } elseif ($want) {
            $rows.Add((New-DepRow $Project 'Python version wanted' "Python $want" '' 'OK'))
        }
        if (& $has 'uv.lock') { $rows.Add((New-ToolRow $Project 'uv' 'uv.lock' 'uv.exe' $Resolve)) }
        elseif (& $has 'Pipfile') { $rows.Add((New-ToolRow $Project 'pipenv' 'Pipfile' 'pipenv.exe' $Resolve)) }
        elseif (& $has 'poetry.lock') { $rows.Add((New-ToolRow $Project 'poetry' 'poetry.lock' 'poetry.exe' $Resolve)) }
    }
    # Editor setting that pins an interpreter
    $vs = Read-DepText (Join-Path $Dir '.vscode\settings.json')
    if ($vs -match '"python\.(defaultInterpreterPath|pythonPath)"\s*:\s*"([^"]+)"') {
        $ip = $Matches[2] -replace '\\\\', '\'
        if ($ip -notmatch '\$\{') {
            if ([IO.File]::Exists($ip)) { $rows.Add((New-DepRow $Project 'VS Code interpreter setting' '.vscode\settings.json' $ip $(if ((Test-DepUnder $ip $Dir) -or (Test-DepUnder $ip (Join-Path $DevRoot 'SDKs\Python'))) { 'OK' } else { 'Note' }))) }
            else { $rows.Add((New-DepRow $Project 'VS Code interpreter setting' '.vscode\settings.json' "$ip does not exist" 'Broken')) }
        }
    }

    # Node.js and its package manager
    if (& $has 'package.json') {
        $pj = $null
        try { $pj = ConvertFrom-Json -InputObject (Read-DepText (Join-Path $Dir 'package.json')) } catch { }
        $nodeWant = ''
        $eng = Get-DepJsonValue $pj @('engines', 'node')
        if ($eng) { $nodeWant = "$eng (package.json engines)" }
        foreach ($f in '.nvmrc', '.node-version') { $t = (Read-DepText (Join-Path $Dir $f)).Trim(); if ($t -and -not $nodeWant) { $nodeWant = "$t ($f)" } }
        $rows.Add((New-ToolRow $Project 'Node.js' ($(if ($nodeWant) { "Asks for $nodeWant" } else { 'package.json' })) 'node.exe' $Resolve))
        $pm = ''; $pmDetail = ''
        $field = Get-DepJsonValue $pj @('packageManager')
        if ($field -and ([string]$field) -match '^([a-z]+)@') { $pm = $Matches[1]; $pmDetail = "packageManager field: $field" }
        if (-not $pm) {
            foreach ($pair in @(@('pnpm-lock.yaml', 'pnpm'), @('yarn.lock', 'yarn'), @('bun.lockb', 'bun'), @('bun.lock', 'bun'), @('package-lock.json', 'npm'))) {
                if (& $has $pair[0]) { $pm = $pair[1]; $pmDetail = $pair[0]; break }
            }
        }
        if ($pm) {
            $exe = switch ($pm) { 'bun' { 'bun.exe' } default { "$pm.cmd" } }
            $rows.Add((New-ToolRow $Project $pm $pmDetail $exe $Resolve))
        }
    }

    # .NET
    $proj = @(Get-ChildItem -LiteralPath $Dir -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @('.csproj', '.fsproj', '.vbproj') } | Select-Object -First 5)
    $gj = Read-DepText (Join-Path $Dir 'global.json')
    if ($proj.Count -or $gj) {
        $tfm = New-Object System.Collections.Generic.List[string]
        foreach ($p in $proj) { if ((Read-DepText $p.FullName) -match '<TargetFrameworks?>([^<]+)</TargetFrameworks?>') { $tfm.Add($Matches[1]) } }
        $sdk = ''; if ($gj -match '"version"\s*:\s*"([^"]+)"') { $sdk = " (global.json SDK $($Matches[1]))" }
        $d = if ($tfm.Count) { 'Targets ' + (($tfm | Select-Object -Unique) -join ', ') + $sdk } elseif ($sdk) { $sdk.Trim() } else { '.NET project' }
        $rows.Add((New-ToolRow $Project '.NET SDK' $d 'dotnet.exe' $Resolve))
    }

    # Java, Rust, Go, C++, Docker, Git
    if ((& $has 'pom.xml') -or (& $has 'build.gradle') -or (& $has 'build.gradle.kts')) {
        $src = if (& $has 'pom.xml') { 'pom.xml' } else { 'build.gradle' }
        $rows.Add((New-ToolRow $Project 'Java (JDK)' $src 'java.exe' $Resolve))
    }
    if (& $has 'Cargo.toml') {
        $tc = ''; foreach ($f in 'rust-toolchain.toml', 'rust-toolchain') { if (-not $tc -and (Read-DepText (Join-Path $Dir $f)) -match 'channel\s*=\s*"([^"]+)"|^\s*(stable|beta|nightly[\w-]*|\d[\d.]*)\s*$') { $tc = "Asks for toolchain $($Matches[1])$($Matches[2]) ($f)" } }
        $rows.Add((New-ToolRow $Project 'Rust (cargo)' $(if ($tc) { $tc } else { 'Cargo.toml' }) 'cargo.exe' $Resolve))
    }
    if (& $has 'go.mod') {
        $g = if ((Read-DepText (Join-Path $Dir 'go.mod')) -match '(?m)^go\s+(\S+)') { "Asks for Go $($Matches[1]) (go.mod)" } else { 'go.mod' }
        $rows.Add((New-ToolRow $Project 'Go' $g 'go.exe' $Resolve))
    }
    if (& $has 'CMakeLists.txt') { $rows.Add((New-ToolRow $Project 'CMake' 'CMakeLists.txt' 'cmake.exe' $Resolve)) }
    if ((& $has 'Dockerfile') -or (& $has 'docker-compose.yml') -or (& $has 'docker-compose.yaml') -or (& $has 'compose.yaml')) {
        $rows.Add((New-ToolRow $Project 'Docker' 'Dockerfile or compose file' 'docker.exe' $Resolve))
    }
    $uv = Read-DepText (Join-Path $Dir 'ProjectSettings\ProjectVersion.txt')
    if ($uv -match '(?m)^m_EditorVersion:\s*(\S+)') {
        $ver = $Matches[1]
        $ed = if ($UnityEditorRoot) { Join-Path $UnityEditorRoot "$ver\Editor\Unity.exe" } else { '' }
        if ($ed -and [IO.File]::Exists($ed)) { $rows.Add((New-DepRow $Project 'Unity Editor' "Version $ver (ProjectVersion.txt)" $ed 'OK')) }
        else { $rows.Add((New-DepRow $Project 'Unity Editor' "Version $ver (ProjectVersion.txt)" "Editor $ver not found under $UnityEditorRoot (install it in Unity Hub)" 'Missing')) }
    }
    if ([IO.Directory]::Exists((Join-Path $Dir '.git'))) { $rows.Add((New-ToolRow $Project 'Git' 'Repository (.git)' 'git.exe' $Resolve)) }
    $rows.ToArray()
}

function Get-ProjectDependencies {
    param($ProjectRoots, [string]$DevRoot,
          [scriptblock]$Resolve = { param($n) Find-DepTool $n },
          [string]$UnityEditorRoot = (Join-Path $env:ProgramFiles 'Unity\Hub\Editor'),
          [scriptblock]$Progress)
    $all = New-Object System.Collections.Generic.List[object]
    foreach ($entry in @($ProjectRoots)) {
        # A root is a path (active project) or an object { Root; Location } (external roots get a label in front).
        $root = if ($entry -is [string]) { $entry } else { [string]$entry.Root }
        $tag = ''
        if ($entry -isnot [string] -and $entry.PSObject.Properties['Location']) {
            if ($entry.Location -like 'Archived*') { $tag = '[Archived] ' } elseif ($entry.Location -like 'External*') { $tag = '[External] ' }
        }
        if (-not $root -or -not [IO.Directory]::Exists($root)) { continue }
        foreach ($d in @(Get-ChildItem -LiteralPath $root -Directory -Force -ErrorAction SilentlyContinue)) {
            if (($d.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $d.Name.StartsWith('.')) { continue }
            if ($Progress) { & $Progress "Reading $tag$($d.Name)" }
            $spots = @(@{ Dir = $d.FullName; Name = ($tag + $d.Name) })
            foreach ($s in @(Get-ChildItem -LiteralPath $d.FullName -Directory -Force -ErrorAction SilentlyContinue)) {
                if (($s.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $s.Name.StartsWith('.') -or $s.Name -in @('node_modules', 'venv')) { continue }
                $spots += @{ Dir = $s.FullName; Name = ($tag + $d.Name + '\' + $s.Name) }
            }
            $before = $all.Count
            foreach ($sp in $spots) {
                foreach ($r in @(Get-FolderDependencies -Project $sp.Name -Dir $sp.Dir -DevRoot $DevRoot -Resolve $Resolve -UnityEditorRoot $UnityEditorRoot)) { if ($r) { $all.Add($r) } }
            }
            if ($all.Count -eq $before) { $all.Add((New-DepRow ($tag + $d.Name) '(nothing detected)' 'No Python, Node, .NET, Java, Rust, Go, Docker or Unity files found' '' 'OK')) }
        }
    }
    $all.ToArray()
}

# Reverse view: for each dependency, which projects use it and how well it is provided.
function Get-DependencyUsers($Rows) {
    $out = New-Object System.Collections.Generic.List[object]
    foreach ($g in @($Rows | Where-Object { $_.Needs -ne '(nothing detected)' } | Group-Object { $_.Needs } | Sort-Object { $_.Name })) {
        $projects = @($g.Group | ForEach-Object { $_.Project } | Select-Object -Unique)
        $bad = @($g.Group | Where-Object { $_.Status -in @('Broken', 'Missing') }).Count
        $note = @($g.Group | Where-Object { $_.Status -eq 'Note' }).Count
        $out.Add([pscustomobject]@{ Needs = $g.Name; Projects = $projects.Count; UsedBy = ($projects -join ', '); BrokenOrMissing = $bad; Notes = $note })
    }
    $out.ToArray()
}

# Project roots for a scan: this PC's active roots, plus the external roots when the registered drive is verified online.
function Get-DependencyScanRoots($Settings, [bool]$AllowExternal) {
    $roots = @($Settings.ActiveProjectRoots)
    $ext = $false
    if ($AllowExternal -and (Test-ExternalDrive -NoCache)) {
        foreach ($r in @($Settings.ExternalProjectRoots)) {
            $loc = if ($r -eq $Settings.ArchiveRoot) { 'Archived (external)' } else { 'External' }
            $roots += [pscustomobject]@{ Root = $r; Location = $loc }
        }
        $ext = $true
    }
    [pscustomobject]@{ Roots = $roots; ExternalIncluded = $ext }
}

# --- Which projects use an installed program (Apps page, uninstall warning) -------------------------------
# A dependency row is matched to a program when the file that provides it lies inside the program's install
# folder, or (for tools found on PATH) when the program's name contains the dependency name.
function Get-DepProvidedPath([string]$ProvidedBy) {
    if ($ProvidedBy -match '([A-Za-z]:\\.*?\.(exe|cmd|bat))') { return $Matches[1] }
    ''
}
function Get-AppUsers($DepRows, [string]$AppName, [string]$AppLocation) {
    $out = New-Object System.Collections.Generic.List[object]
    foreach ($r in @($DepRows)) {
        if ($r.Needs -eq '(nothing detected)') { continue }
        $p = Get-DepProvidedPath ([string]$r.ProvidedBy)
        if (-not $p) { continue }
        $hit = $false
        if ($AppLocation -and (Test-DepUnder $p $AppLocation)) { $hit = $true }
        elseif ($AppName -and $r.Needs -match '^Python ([\d.]+) \(global install\)') {
            # The python.org installer registers no install folder, so match the version in its name (Python 3.12.10 ...).
            if ($AppName -match ('(?i)^Python ' + [regex]::Escape($Matches[1]) + '([^0-9.]|$)')) { $hit = $true }
        }
        elseif ($AppName -and $r.Needs -notlike 'Python*') {
            $base = ([string]$r.Needs) -replace '\s*\(.*\)\s*$', ''
            if ($base.Length -ge 2 -and $AppName -match ('(?i)(^|[^a-z0-9])' + [regex]::Escape($base) + '([^a-z0-9]|$)')) { $hit = $true }
        }
        if ($hit) { $out.Add($r) }
    }
    $out.ToArray()
}
function Get-AppUserNames($Users) { @(@($Users) | Where-Object { $null -ne $_ } | ForEach-Object { $_.Project } | Select-Object -Unique) }

# Installed programs that a winget id probably refers to (the id has no link to the registry name, so match by product word).
function Find-AppsForPackageId($Apps, [string]$Id) {
    $parts = @($Id -split '\.' | Where-Object { $_ })
    if (-not $parts.Count) { return @() }
    $tok = if ($parts.Count -ge 2) { $parts[1] } else { $parts[0] }
    $tn = ($tok -replace '[^A-Za-z0-9]', '').ToLowerInvariant()
    if ($tn.Length -lt 2) { return @() }
    @(@($Apps) | Where-Object {
        $name = [string]$_.Name
        $nn = ($name -replace '[^A-Za-z0-9]', '').ToLowerInvariant()
        if ($tn.Length -ge 5) { $nn.Contains($tn) }
        else { $name -match ('(?i)(^|[^a-z0-9])' + [regex]::Escape($tok) + '([^a-z0-9]|$)') }
    })
}
