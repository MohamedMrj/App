#requires -Version 5.1
# Update or uninstall ONE package through the tool that owns it (uv, pipx, pnpm, npm).
# This app never deletes package files itself: the tool does the work, and the result is
# checked afterwards by re-reading the folder ("exit code 0" alone is never called success).
# Planning is read-only; only Invoke-PackageAction runs a command, and only a command built
# here from a validated name. Needs Packages.ps1 and DevCaches.ps1. ASCII-only on purpose.

$script:PkgNameOk = '^(@[A-Za-z0-9._~-]+/)?[A-Za-z0-9][A-Za-z0-9._~-]*$'

function New-PackagePlan([string]$Reason = '') {
    [pscustomobject]@{ Supported = $false; Reason = $Reason; Tool = ''; Exe = ''; Args = @(); WorkDir = ''; Command = ''; Warnings = @(); Summary = '' }
}

function Find-PackageTool([string]$Exe, [hashtable]$ExeMap) {
    if ($ExeMap -and $ExeMap.ContainsKey($Exe)) { return [string]$ExeMap[$Exe] }
    Resolve-DevToolExe $Exe
}

function ConvertTo-ToolArg([string]$A) { if ($A -match '\s') { '"' + $A + '"' } else { $A } }

# Is package.json / the lockfile free of uncommitted changes? Returns '' when fine or unknown,
# otherwise the reason to stop (never overwrite work that is not committed).
function Get-ProjectFileBlock([string]$Dir, [string[]]$Files, [hashtable]$ExeMap) {
    $git = Find-PackageTool 'git.exe' $ExeMap
    if (-not $git) { return '' }
    $inside = Invoke-DevTool $git @('-C', (ConvertTo-ToolArg $Dir), 'rev-parse', '--is-inside-work-tree') 20
    if ($inside.Code -ne 0) { return '' }
    $st = Invoke-DevTool $git (@('-C', (ConvertTo-ToolArg $Dir), 'status', '--porcelain', '--') + $Files) 30
    if ($st.Code -eq 0 -and $st.Text.Trim()) { return ('These project files have uncommitted changes: ' + (($Files | ForEach-Object { $_ }) -join ', ') + '. Commit or stash them first, so nothing is lost.') }
    ''
}

# Decide how (and whether) one package row can be updated or uninstalled. Read-only.
function Get-PackageActionPlan {
    param($Row, [ValidateSet('Update', 'Uninstall')][string]$Action, [hashtable]$ExeMap = @{})
    $eco = [string]$Row.Ecosystem; $name = [string]$Row.Name; $scope = [string]$Row.Scope; $owner = [string]$Row.Owner
    $loc = [string]$Row.Location; $folder = if ($Row.PSObject.Properties['Folder']) { [string]$Row.Folder } else { '' }
    if ($name -notmatch $script:PkgNameOk) { return (New-PackagePlan 'This package name has unusual characters, so no command is built for it.') }
    if (-not $folder -or -not ([IO.Directory]::Exists($folder))) { return (New-PackagePlan 'The package folder is no longer there. Click Scan packages to refresh the list.') }
    $up = ($Action -eq 'Update')
    $plan = New-PackagePlan
    $warn = New-Object Collections.Generic.List[string]
    $tool = ''; $exeName = ''; $toolArgs = @(); $work = ''; $where = ''

    if ($eco -eq 'Python' -and $scope -eq 'Project') {
        if ($loc -notmatch '\\Lib\\site-packages$' -or [IO.Path]::GetDirectoryName($folder) -ne $loc) { return (New-PackagePlan 'This does not look like a project virtual environment.') }
        $venv = [IO.Path]::GetDirectoryName([IO.Path]::GetDirectoryName($loc))
        $py = [IO.Path]::Combine($venv, 'Scripts', 'python.exe')
        if (-not [IO.File]::Exists($py) -or -not [IO.File]::Exists([IO.Path]::Combine($venv, 'pyvenv.cfg'))) { return (New-PackagePlan 'The virtual environment has no python.exe, so it cannot be changed safely.') }
        $tool = 'uv'; $exeName = 'uv.exe'
        $toolArgs = if ($up) { @('pip', 'install', '--upgrade', '--python', (ConvertTo-ToolArg $py), $name) } else { @('pip', 'uninstall', '--python', (ConvertTo-ToolArg $py), $name) }
        $where = "the virtual environment $venv (project $owner)"
        $proj = [IO.Path]::GetDirectoryName($venv)
        if ([IO.File]::Exists([IO.Path]::Combine($proj, 'uv.lock')) -or [IO.File]::Exists([IO.Path]::Combine($proj, 'pyproject.toml')) -or [IO.File]::Exists([IO.Path]::Combine($proj, 'requirements.txt'))) {
            $warn.Add('The project''s own dependency list (pyproject.toml, uv.lock or requirements.txt) is NOT changed. Running uv sync or pip install -r later can put the old version back. To change it for good, edit the project''s dependencies.')
        }
        if (-not $up) { $warn.Add('Other packages in this environment may need it. Nothing checks that for you.') }
    }
    elseif ($eco -eq 'Python' -and $scope -eq 'Tool') {
        if ($owner -match '^uv tool: (?<t>.+)$') { $tool = 'uv'; $exeName = 'uv.exe'; $tname = $Matches['t']; $toolArgs = if ($up) { @('tool', 'upgrade', $tname) } else { @('tool', 'uninstall', $tname) } }
        elseif ($owner -match '^pipx: (?<t>.+)$') { $tool = 'pipx'; $exeName = 'pipx.exe'; $tname = $Matches['t']; $toolArgs = if ($up) { @('upgrade', $tname) } else { @('uninstall', $tname) } }
        else { return (New-PackagePlan 'Unknown tool environment.') }
        if ($tname -notmatch $script:PkgNameOk) { return (New-PackagePlan 'The tool name has unusual characters.') }
        if ((Get-PackageKey $Row) -ne (Get-PackageKey ([pscustomobject]@{ Ecosystem = 'Python'; Name = $tname }))) {
            return (New-PackagePlan ("This package is a part of the tool '$tname'. Update or uninstall the tool itself (select the row named $tname)."))
        }
        $where = "the $tool tool '$tname' (its whole environment)"
        if (-not $up) { $warn.Add("This removes the tool '$tname' and its environment, not just one package.") }
    }
    elseif ($eco -eq 'Node' -and $scope -eq 'Project') {
        if ($loc -notmatch '\\node_modules$') { return (New-PackagePlan 'This does not look like a project node_modules folder.') }
        $proj = [IO.Path]::GetDirectoryName($loc); $pj = [IO.Path]::Combine($proj, 'package.json')
        if (-not [IO.File]::Exists($pj)) { return (New-PackagePlan 'The project has no package.json.') }
        $direct = $false
        try {
            $j = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($pj))
            foreach ($sec in 'dependencies', 'devDependencies', 'optionalDependencies') { if ($j.PSObject.Properties[$sec] -and $j.$sec.PSObject.Properties[$name]) { $direct = $true } }
        } catch { return (New-PackagePlan 'package.json could not be read.') }
        if (-not $direct) { return (New-PackagePlan 'This package is not listed in the project''s package.json: it is installed because another package needs it. Change the package that depends on it.') }
        if ([IO.File]::Exists([IO.Path]::Combine($proj, 'pnpm-lock.yaml'))) { $tool = 'pnpm'; $exeName = 'pnpm.cmd'; $lock = 'pnpm-lock.yaml'; $toolArgs = if ($up) { @('update', $name) } else { @('remove', $name) } }
        elseif ([IO.File]::Exists([IO.Path]::Combine($proj, 'package-lock.json'))) { $tool = 'npm'; $exeName = 'npm.cmd'; $lock = 'package-lock.json'; $toolArgs = if ($up) { @('update', $name) } else { @('uninstall', $name) } }
        else { return (New-PackagePlan 'The project has no pnpm-lock.yaml or package-lock.json, so the right package manager cannot be told.') }
        $work = $proj; $where = "project $owner ($proj)"
        $block = Get-ProjectFileBlock $proj @('package.json', $lock) $ExeMap
        if ($block) { return (New-PackagePlan $block) }
        $warn.Add("This edits the project's package.json and $lock. Review the change in Git afterwards.")
        if ($up) { $warn.Add('It updates within the version range already allowed in package.json (it does not jump to a new major version).') }
    }
    elseif ($eco -eq 'Node' -and $scope -eq 'Global') {
        if ($name -eq 'npm' -or $name -eq 'corepack') { return (New-PackagePlan 'npm and corepack are part of Node.js itself and are not changed here.') }
        $tool = 'npm'; $exeName = 'npm.cmd'; $toolArgs = if ($up) { @('update', '-g', $name) } else { @('uninstall', '-g', $name) }
        $where = 'the global npm folder'
        $warn.Add('npm acts on its own global folder. Projects that rely on this command may stop working if you uninstall it.')
    }
    elseif ($eco -eq 'VS Code') { return (New-PackagePlan 'Extensions are managed in VS Code (Extensions panel), which also keeps them up to date.') }
    elseif ($scope -eq 'Cache') { return (New-PackagePlan 'This is a cached download, not an installed package. Use Dev tools, Clean dev caches.') }
    elseif ($scope -eq 'Interpreter') { return (New-PackagePlan 'Python versions are not changed here.') }
    else { return (New-PackagePlan 'Not offered for this kind of package: the right tool and Python cannot be determined safely (pip --user, conda and system Python). Use that tool yourself.') }

    $exe = Find-PackageTool $exeName $ExeMap
    if (-not $exe) { return (New-PackagePlan "$tool is not installed (or not found), so it cannot be used here.") }
    if ($up) { $warn.Add("The tool downloads the newer version, so this uses the internet.") }
    $plan.Supported = $true; $plan.Tool = $tool; $plan.Exe = $exe; $plan.Args = @($toolArgs); $plan.WorkDir = $work
    $plan.Command = ($exeName + ' ' + ($toolArgs -join ' ')).Trim(); $plan.Warnings = @($warn)
    $plan.Summary = ("{0} {1} {2} in {3}." -f $(if ($up) { 'Update' } else { 'Uninstall' }), $name, $(if ([string]$Row.Version) { '(version ' + [string]$Row.Version + ')' } else { '' }), $where)
    $plan
}

# What is installed right now for this row: Present and Version (read from the folders only).
function Get-PackageStateNow($Row) {
    $res = [pscustomobject]@{ Present = $false; Version = '' }
    $eco = [string]$Row.Ecosystem; $loc = [string]$Row.Location
    if ($eco -eq 'Python') {
        $key = Get-PackageKey $Row
        foreach ($d in (Get-DirectoryNames $loc)) {
            $p = ConvertFrom-DistInfoName $d.Name
            if ($p -and (Get-PackageKey ([pscustomobject]@{ Ecosystem = 'Python'; Name = $p.Name })) -eq $key) { $res.Present = $true; $res.Version = $p.Version }
        }
        # A removed uv/pipx tool takes its whole environment with it.
        if (-not [IO.Directory]::Exists($loc)) { $res.Present = $false }
    } elseif ($eco -eq 'Node') {
        $f = [string]$Row.Folder
        if ($f -and [IO.Directory]::Exists($f)) {
            $res.Present = $true
            $pj = [IO.Path]::Combine($f, 'package.json')
            if ([IO.File]::Exists($pj)) { try { $j = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($pj)); if ($j.PSObject.Properties['version']) { $res.Version = [string]$j.version } } catch { } }
        }
    }
    $res
}

# Runs the planned command and reports honestly. Outcome: Succeeded | Unchanged | Failed | Refused.
function Invoke-PackageAction {
    param($Row, [ValidateSet('Update', 'Uninstall')][string]$Action, [hashtable]$ExeMap = @{}, [scriptblock]$Progress)
    $plan = Get-PackageActionPlan -Row $Row -Action $Action -ExeMap $ExeMap
    $out = [ordered]@{ Name = [string]$Row.Name; Action = $Action; Outcome = 'Refused'; Before = ''; After = ''; Command = $plan.Command; Detail = $plan.Reason }
    if (-not $plan.Supported) { return [pscustomobject]$out }
    $before = Get-PackageStateNow $Row
    $out.Before = $before.Version
    if ($Progress) { & $Progress ('Running: ' + $plan.Command) }
    $wd = $plan.WorkDir
    $r = Invoke-DevTool $plan.Exe $plan.Args 900 $wd
    $after = Get-PackageStateNow $Row
    $out.After = if ($after.Present) { $after.Version } else { '(removed)' }
    $text = if ($r.Text.Length -gt 600) { $r.Text.Substring(0, 600) } else { $r.Text }
    if ($r.TimedOut -or $r.Code -ne 0) { $out.Outcome = 'Failed'; $out.Detail = "The tool reported an error (exit code $($r.Code)). $text"; return [pscustomobject]$out }
    if ($Action -eq 'Uninstall') {
        if ($after.Present) { $out.Outcome = 'Failed'; $out.Detail = "The tool finished without an error, but the package is still there. $text" }
        else { $out.Outcome = 'Succeeded'; $out.Detail = 'The package is no longer installed (checked in its folder).' }
    } else {
        if (-not $after.Present) { $out.Outcome = 'Failed'; $out.Detail = 'The package is missing after the update. Check the project.' }
        elseif ($after.Version -ne $before.Version) { $out.Outcome = 'Succeeded'; $out.Detail = "Updated from $($before.Version) to $($after.Version)." }
        else { $out.Outcome = 'Unchanged'; $out.Detail = "Already at the newest version the project allows ($($after.Version)). $text" }
    }
    [pscustomobject]$out
}
