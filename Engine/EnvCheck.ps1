#requires -Version 5.1
# Read-only environment check. Finds "tool is there but the PC cannot see it" and "second copy of a tool"
# situations: Python managed by uv but not on PATH, a global Python next to the uv one, the Windows Store
# python stub, duplicate or dead PATH entries, tools found in several places, and the folder variables
# (UV_CACHE_DIR ...) that keep caches under the development folder.
# It changes nothing: no installs, no PATH or variable edits. ASCII-only on purpose.

function New-EnvRow([string]$Status, [string]$Item, [string]$Detail, [string]$Fix) {
    [pscustomobject]@{ Status = $Status; Item = $Item; Detail = $Detail; Fix = $Fix }
}

function ConvertTo-CleanPath([string]$p) {
    if (-not $p) { return '' }
    $x = [Environment]::ExpandEnvironmentVariables($p.Trim().Trim('"')).TrimEnd('\')
    $x
}

function Test-PathUnderFolder([string]$Path, [string]$Folder) {
    if (-not $Path -or -not $Folder) { return $false }
    $a = (ConvertTo-CleanPath $Path).ToLowerInvariant(); $b = (ConvertTo-CleanPath $Folder).ToLowerInvariant()
    $a -eq $b -or $a.StartsWith($b + '\')
}

# Real discovery (only reads). Every python.exe in the usual global install places, and in the uv folder.
function Find-PythonInstalls([string]$DevRoot) {
    $found = New-Object System.Collections.Generic.List[string]
    $globs = @(
        (Join-Path $env:LOCALAPPDATA 'Programs\Python\*\python.exe'),
        (Join-Path $env:ProgramFiles 'Python*\python.exe'),
        (Join-Path $DevRoot 'SDKs\Python\*\python.exe')
    )
    foreach ($g in $globs) {
        foreach ($f in @(Get-ChildItem -Path $g -File -ErrorAction SilentlyContinue)) {
            # uv adds minor-version alias folders (links to the real one); count each Python once.
            $dir = Get-Item -LiteralPath $f.DirectoryName -ErrorAction SilentlyContinue
            if ($dir -and ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
            $found.Add($f.FullName)
        }
    }
    $found.ToArray()
}

# Where a command name resolves to, all matches in PATH order.
function Find-CommandPaths([string]$Name) {
    @(Get-Command $Name -All -ErrorAction SilentlyContinue | Where-Object { $_.CommandType -eq 'Application' } | ForEach-Object { $_.Source })
}

# Pure rules; every input can be replaced in tests.
function Get-EnvCheck {
    [CmdletBinding()]
    param(
        [string]$DevRoot,
        [string]$ProcessPath = $env:PATH,
        [string]$UserPath = [Environment]::GetEnvironmentVariable('PATH', 'User'),
        [hashtable]$ExpectedVars = $null,
        [hashtable]$ActualVars = $null,
        [string[]]$PythonInstalls = $null,
        [scriptblock]$ResolveCommand = { param($n) Find-CommandPaths $n }
    )
    $rows = New-Object System.Collections.Generic.List[object]
    if (-not $DevRoot) { $DevRoot = (Get-PccSettings).DevRoot }
    if ($null -eq $ExpectedVars) { $ExpectedVars = Get-ExpectedPaths }
    if ($null -eq $ActualVars) {
        $ActualVars = @{}
        foreach ($k in $ExpectedVars.Keys) { $ActualVars[$k] = [Environment]::GetEnvironmentVariable($k, 'User') }
    }
    if ($null -eq $PythonInstalls) { $PythonInstalls = @(Find-PythonInstalls $DevRoot) }
    $PythonInstalls = @($PythonInstalls | Where-Object { $_ })

    # 1. Python: managed by uv, global, both, or none.
    $uvDir = Join-Path $DevRoot 'SDKs\Python'
    $managed = @($PythonInstalls | Where-Object { Test-PathUnderFolder $_ $uvDir })
    $global = @($PythonInstalls | Where-Object { -not (Test-PathUnderFolder $_ $uvDir) })
    $onPath = @(& $ResolveCommand 'python.exe')
    $store = @($onPath | Where-Object { $_ -match '\\WindowsApps\\' })
    $real = @($onPath | Where-Object { $_ -notmatch '\\WindowsApps\\' })

    if ($managed.Count -and -not $real.Count) {
        $rows.Add((New-EnvRow 'Info' 'Python is installed by uv but not on PATH' ("Found in {0}. A program or AI assistant that runs plain 'python' will say Python is missing." -f $uvDir) "Do not reinstall Python. Use 'uv run <command>', 'uv sync' or 'uv python find'. Tell AI assistants the same (Settings, Copy AI instructions)."))
    }
    if ($managed.Count -and $global.Count) {
        $rows.Add((New-EnvRow 'Warning' 'Two separate Pythons' ("uv-managed: {0}. Global: {1}." -f ($managed -join '; '), ($global -join '; ')) 'The global one was probably installed by an installer or an assistant. Projects should use their uv .venv. If nothing needs the global one, remove it on the Apps page.'))
    } elseif ($global.Count) {
        $rows.Add((New-EnvRow 'Warning' 'Global Python outside the development folder' ($global -join '; ') "It bypasses your uv rules. Prefer 'uv python install' (stored in $uvDir) and remove the global one if nothing depends on it."))
    }
    if ($store.Count -and -not $real.Count) {
        $rows.Add((New-EnvRow 'Warning' 'Windows Store python shortcut' ("'python' resolves to {0}, which only opens the Microsoft Store." -f $store[0]) 'Turn off the python.exe and python3.exe app execution aliases (Windows Settings, Apps, Advanced app settings, App execution aliases).'))
    }
    if ($real.Count -gt 1) {
        $rows.Add((New-EnvRow 'Info' 'Several python.exe on PATH' ("The first one wins: " + ($real -join '; ')) 'Check that the first one is the one you intend.'))
    }
    if (-not $managed.Count -and -not $global.Count -and -not $onPath.Count) {
        $rows.Add((New-EnvRow 'Info' 'No Python found' "Nothing in $uvDir, in the usual global places or on PATH." "Install through uv when a project needs it ('uv python install'); it goes to $uvDir."))
    }

    # 2. PATH hygiene (user PATH only: that is the part you control).
    $entries = @(($UserPath -split ';') | Where-Object { $_.Trim() } | ForEach-Object { ConvertTo-CleanPath $_ })
    $seen = @{}; $dups = New-Object System.Collections.Generic.List[string]
    foreach ($e in $entries) {
        $k = $e.ToLowerInvariant()
        if ($seen.ContainsKey($k)) { if (-not $dups.Contains($e)) { $dups.Add($e) } } else { $seen[$k] = $true }
    }
    if ($dups.Count) {
        $rows.Add((New-EnvRow 'Warning' 'Duplicate entries in your user PATH' ($dups -join '; ') 'Harmless but untidy; it often means an installer ran twice. Remove the extra copies in Windows Settings, System, About, Advanced system settings, Environment Variables.'))
    }
    $dead = @($entries | Where-Object { $_ -notmatch '%' -and -not (Test-Path -LiteralPath $_ -PathType Container -ErrorAction SilentlyContinue) } | Select-Object -Unique)
    if ($dead.Count) {
        $rows.Add((New-EnvRow 'Warning' 'User PATH entries that do not exist' ($dead -join '; ') 'Left behind by a removed program. Remove them in Environment Variables.'))
    }

    # 3. The same tool in several places (a duplicate install).
    foreach ($t in @('node.exe', 'git.exe', 'uv.exe')) {
        $paths = @(& $ResolveCommand $t | Select-Object -Unique)
        if ($paths.Count -gt 1) {
            $rows.Add((New-EnvRow 'Info' ("$t found in several places") ("The first one wins: " + ($paths -join '; ')) 'Fine if intended. Otherwise uninstall the extra copy on the Apps page.'))
        }
    }

    # 4. Folder variables that keep caches and runtimes under the development folder.
    $bad = New-Object System.Collections.Generic.List[string]
    foreach ($k in $ExpectedVars.Keys) {
        $want = ConvertTo-CleanPath ([string]$ExpectedVars[$k]); $have = ConvertTo-CleanPath ([string]$ActualVars[$k])
        if (-not $have) { $bad.Add("$k is not set (expected $want)") }
        elseif ($have.ToLowerInvariant() -ne $want.ToLowerInvariant()) { $bad.Add("$k is $have (expected $want)") }
    }
    if ($bad.Count) {
        $rows.Add((New-EnvRow 'Warning' 'Folder variables differ from the plan' ($bad -join '; ') 'Tools will then write caches and runtimes somewhere else, often on C: AppData. Set them back in Environment Variables (the dashboard never changes them for you).'))
    }

    if (-not $rows.Count) {
        $rows.Add((New-EnvRow 'OK' 'Environment' 'No problems found.' ''))
    }
    $rows.ToArray()
}

# --- Facts for an AI assistant ---------------------------------------------------------------------------
# Everything here is read from this PC at the moment of the call. Nothing is changed.
function Get-AiEnvironmentFacts {
    [CmdletBinding()]
    param(
        [string]$DevRoot,
        $ProjectRoots = $null,
        [hashtable]$ExpectedVars = $null,
        [hashtable]$ActualVars = $null,
        [string[]]$PythonInstalls = $null,
        $DepRows = @(),
        [datetime]$Now = (Get-Date),
        [scriptblock]$ResolveCommand = { param($n) Find-CommandPaths $n }
    )
    if (-not $DevRoot) { $DevRoot = (Get-PccSettings).DevRoot }
    if ($null -eq $ProjectRoots) { $ProjectRoots = @((Get-PccSettings).ActiveProjectRoots) }
    if ($null -eq $ExpectedVars) { $ExpectedVars = Get-ExpectedPaths }
    if ($null -eq $ActualVars) { $ActualVars = @{}; foreach ($k in $ExpectedVars.Keys) { $ActualVars[$k] = [Environment]::GetEnvironmentVariable($k, 'User') } }
    if ($null -eq $PythonInstalls) { $PythonInstalls = @(Find-PythonInstalls $DevRoot) }
    $uvDir = Join-Path $DevRoot 'SDKs\Python'
    $managed = @($PythonInstalls | Where-Object { $_ -and (Test-PathUnderFolder $_ $uvDir) })
    $global = @($PythonInstalls | Where-Object { $_ -and -not (Test-PathUnderFolder $_ $uvDir) })
    $first = { param($n) $p = @(& $ResolveCommand $n | Where-Object { $_ }); if ($p.Count) { $p[0] } else { '' } }
    $L = New-Object System.Collections.Generic.List[string]
    $L.Add('FACTS ABOUT THIS PC (read from the machine on ' + $Now.ToString('yyyy-MM-dd HH:mm') + '). Trust these over assumptions.')
    $L.Add('- Development folder: ' + $DevRoot + '. Projects live in: ' + (@($ProjectRoots | ForEach-Object { if ($_ -is [string]) { $_ } else { $_.Root } }) -join '; ') + '.')
    $pyOnPath = & $first 'python.exe'
    if ($pyOnPath -match '\\WindowsApps\\') { $pyOnPath = '' }
    if ($managed.Count) {
        $L.Add('- Python is managed by uv. Installed interpreters: ' + ($managed -join '; ') + '.')
    } else {
        $L.Add('- No uv-managed Python is installed in ' + $uvDir + ' (check with: uv python list --only-installed).')
    }
    if ($pyOnPath) { $L.Add('- Plain python on PATH resolves to: ' + $pyOnPath + '.') }
    else { $L.Add('- Plain python, python3 and py are NOT on PATH on purpose. Do not conclude Python is missing, and do not install it. Use uv: "uv run <script>", "uv sync", "uv python find".') }
    if ($global.Count) { $L.Add('- A global Python also exists: ' + ($global -join '; ') + '. Some existing projects depend on it. Do not remove, upgrade or reconfigure it. New projects use uv.') }
    $uv = & $first 'uv.exe'
    $L.Add('- uv: ' + $(if ($uv) { $uv } else { 'not found on PATH (ask the user; do not install it yourself)' }) + '.')
    $tools = @(foreach ($t in 'node.exe', 'npm.cmd', 'pnpm.cmd', 'git.exe', 'dotnet.exe', 'docker.exe', 'java.exe') { $p = & $first $t; if ($p) { ($t -replace '\.(exe|cmd)$', '') + ' = ' + $p } })
    $missing = @(foreach ($t in 'node.exe', 'npm.cmd', 'pnpm.cmd', 'git.exe', 'dotnet.exe', 'docker.exe', 'java.exe') { if (-not (& $first $t)) { $t -replace '\.(exe|cmd)$', '' } })
    if ($tools.Count) { $L.Add('- Found on PATH: ' + ($tools -join '; ') + '.') }
    if ($missing.Count) { $L.Add('- Not found on PATH: ' + ($missing -join ', ') + '. "Not on PATH" does not prove it is not installed: check before asking for an install.') }
    $vars = @(foreach ($k in $ExpectedVars.Keys) { $v = [string]$ActualVars[$k]; if ($v) { $k + '=' + $v } })
    if ($vars.Count) { $L.Add('- Folder variables already set (use them, do not change them): ' + ($vars -join '; ') + '.') }
    $byProj = [ordered]@{}
    foreach ($r in @($DepRows)) {
        if ($r.Needs -eq '(nothing detected)') { continue }
        $n = [string]$r.Project
        if (-not $byProj.Contains($n)) { $byProj[$n] = New-Object System.Collections.Generic.List[string] }
        $label = [string]$r.Needs
        if ($r.Status -eq 'Broken' -or $r.Status -eq 'Missing') { $label += ' [' + $r.Status.ToUpper() + ']' }
        if (-not $byProj[$n].Contains($label)) { $byProj[$n].Add($label) }
    }
    if ($byProj.Count) {
        $L.Add('- What each project uses (from the last dependency scan; ask before changing any of it):')
        $i = 0
        foreach ($k in $byProj.Keys) { if ($i -ge 30) { $L.Add('    ... and ' + ($byProj.Count - 30) + ' more'); break }; $L.Add('    ' + $k + ': ' + ($byProj[$k] -join ', ')); $i++ }
    }
    ($L -join "`n")
}
