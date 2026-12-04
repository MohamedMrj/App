# Pester 3.4 syntax. Update/uninstall of packages through the owning tool, with fake tools only.
# Nothing here runs a real pip, uv, npm or pnpm. Everything happens under TestDrive.
$engine = Join-Path (Split-Path -Parent $PSScriptRoot) 'Engine'

Describe 'Package update and uninstall (through the owning tool, verified)' {
    . "$engine\Common.ps1"
    . "$engine\DevStorage.ps1"
    . "$engine\DevCaches.ps1"
    . "$engine\Packages.ps1"
    . "$engine\PackageActions.ps1"
    $base = Join-Path $TestDrive 'pa'
    $proj = "$base\proj"; $site = "$proj\.venv\Lib\site-packages"; $d1 = "$site\foo-1.0.dist-info"; $d2 = "$site\foo-2.0.dist-info"
    New-Item -ItemType Directory -Path $d1, "$proj\.venv\Scripts" -Force | Out-Null
    [IO.File]::WriteAllText("$proj\.venv\pyvenv.cfg", 'home = x'); [IO.File]::WriteAllText("$proj\.venv\Scripts\python.exe", 'x')
    [IO.File]::WriteAllText("$proj\pyproject.toml", '[project]')
    function New-FakeTool([string]$Path, [string]$Body) { [IO.File]::WriteAllText($Path, "@echo off`r`n$Body`r`n") }
    $row = New-PackageRow 'Python' 'foo' '1.0' 'Project' 'proj' $site $d1
    $fakeDir = "$base\fake"; New-Item -ItemType Directory -Path $fakeDir | Out-Null
    $uvRemove = "$fakeDir\uv-remove.cmd"; New-FakeTool $uvRemove "rmdir /s /q `"$d1`"`r`nexit /b 0"
    $uvNoop = "$fakeDir\uv-noop.cmd"; New-FakeTool $uvNoop 'exit /b 0'
    $uvFail = "$fakeDir\uv-fail.cmd"; New-FakeTool $uvFail 'exit /b 3'
    $uvUpgrade = "$fakeDir\uv-up.cmd"; New-FakeTool $uvUpgrade "rmdir /s /q `"$d1`"`r`nmkdir `"$d2`"`r`nexit /b 0"

    It 'plans a project Python change with uv in that environment and warns about the dependency list' {
        $p = Get-PackageActionPlan -Row $row -Action Uninstall -ExeMap @{ 'uv.exe' = $uvNoop }
        $p.Supported | Should Be $true
        $p.Command | Should Match '^uv\.exe pip uninstall --python .*python\.exe foo$'
        (@($p.Warnings) -join ' ') | Should Match 'NOT changed'
    }
    It 'refuses things it cannot do safely, with a reason' {
        $rows = @(
            (New-PackageRow 'VS Code' 'a.b' '1' 'Editor' 'VS Code' $site $d1),
            (New-PackageRow 'Python' 'foo' '1.0' 'User' 'pip --user (Python312)' $site $d1),
            (New-PackageRow '.NET (NuGet)' 'x' '1' 'Cache' 'NuGet' $site $d1),
            (New-PackageRow 'Python' 'bad;name' '1' 'Project' 'proj' $site $d1),
            (New-PackageRow 'Python' 'dep' '1' 'Tool' 'uv tool: ruff' $site $d1))
        foreach ($r in $rows) {
            $p = Get-PackageActionPlan -Row $r -Action Uninstall -ExeMap @{ 'uv.exe' = $uvNoop }
            $p.Supported | Should Be $false
            ($p.Reason.Length -gt 10) | Should Be $true
        }
    }
    It 'refuses when the package folder is already gone' {
        $gone = New-PackageRow 'Python' 'foo' '1.0' 'Project' 'proj' $site "$site\nothing-1.dist-info"
        (Get-PackageActionPlan -Row $gone -Action Update -ExeMap @{ 'uv.exe' = $uvNoop }).Supported | Should Be $false
    }
    It 'reports a real uninstall only after the folder is gone' {
        $r = Invoke-PackageAction -Row $row -Action Uninstall -ExeMap @{ 'uv.exe' = $uvRemove }
        $r.Outcome | Should Be 'Succeeded'
        Test-Path $d1 | Should Be $false
        New-Item -ItemType Directory -Path $d1 -Force | Out-Null
    }
    It 'does not call a tool success when the package is still there' {
        (Invoke-PackageAction -Row $row -Action Uninstall -ExeMap @{ 'uv.exe' = $uvNoop }).Outcome | Should Be 'Failed'
    }
    It 'reports a tool error as Failed with its exit code' {
        $r = Invoke-PackageAction -Row $row -Action Uninstall -ExeMap @{ 'uv.exe' = $uvFail }
        $r.Outcome | Should Be 'Failed'
        $r.Detail | Should Match 'exit code 3'
    }
    It 'reports an update with the old and new version, and Unchanged when nothing changed' {
        (Invoke-PackageAction -Row $row -Action Update -ExeMap @{ 'uv.exe' = $uvNoop }).Outcome | Should Be 'Unchanged'
        $r = Invoke-PackageAction -Row $row -Action Update -ExeMap @{ 'uv.exe' = $uvUpgrade }
        $r.Outcome | Should Be 'Succeeded'
        $r.Detail | Should Match '1\.0 to 2\.0'
    }
    It 'allows only the tool itself for uv and pipx tools' {
        $tsite = "$base\tools\ruff\Lib\site-packages"; New-Item -ItemType Directory -Path "$tsite\ruff-0.5.0.dist-info" -Force | Out-Null
        $r = New-PackageRow 'Python' 'ruff' '0.5.0' 'Tool' 'uv tool: ruff' $tsite "$tsite\ruff-0.5.0.dist-info"
        (Get-PackageActionPlan -Row $r -Action Update -ExeMap @{ 'uv.exe' = $uvNoop }).Command | Should Be 'uv.exe tool upgrade ruff'
        $r2 = New-PackageRow 'Python' 'black' '24.1.0' 'Tool' 'pipx: black' $tsite "$tsite\ruff-0.5.0.dist-info"
        (Get-PackageActionPlan -Row $r2 -Action Uninstall -ExeMap @{ 'pipx.exe' = $uvNoop }).Command | Should Be 'pipx.exe uninstall black'
    }
    It 'changes only direct dependencies of a Node project, with the manager its lockfile names' {
        $np = "$base\nproj"; $nm = "$np\node_modules"
        New-Item -ItemType Directory -Path "$nm\left-pad", "$nm\inner" -Force | Out-Null
        [IO.File]::WriteAllText("$np\package.json", '{"name":"n","dependencies":{"left-pad":"^1.0.0"}}'); [IO.File]::WriteAllText("$np\pnpm-lock.yaml", 'x')
        $direct = New-PackageRow 'Node' 'left-pad' '1.3.0' 'Project' 'nproj' $nm "$nm\left-pad"
        $trans = New-PackageRow 'Node' 'inner' '1.0.0' 'Project' 'nproj' $nm "$nm\inner"
        $g = @{ 'pnpm.cmd' = $uvNoop; 'git.exe' = '' }
        $p = Get-PackageActionPlan -Row $direct -Action Uninstall -ExeMap $g
        $p.Command | Should Be 'pnpm.cmd remove left-pad'
        $p.WorkDir | Should Be $np
        $t = Get-PackageActionPlan -Row $trans -Action Uninstall -ExeMap $g
        $t.Supported | Should Be $false
        $t.Reason | Should Match 'another package'
    }
    It 'stops when package.json or the lockfile has uncommitted changes' -Skip:(-not (Get-Command git.exe -ErrorAction SilentlyContinue)) {
        $np = "$base\gproj"; $nm = "$np\node_modules"
        New-Item -ItemType Directory -Path "$nm\left-pad" -Force | Out-Null
        [IO.File]::WriteAllText("$np\package.json", '{"dependencies":{"left-pad":"1"}}'); [IO.File]::WriteAllText("$np\package-lock.json", '{}')
        $null = & git -C $np init -q 2>&1; $null = & git -C $np add package.json package-lock.json 2>&1
        $null = & git -C $np -c user.name=t -c user.email=t@t.t commit -q -m init 2>&1
        $r = New-PackageRow 'Node' 'left-pad' '1.0.0' 'Project' 'gproj' $nm "$nm\left-pad"
        (Get-PackageActionPlan -Row $r -Action Update -ExeMap @{ 'npm.cmd' = $uvNoop }).Supported | Should Be $true
        [IO.File]::WriteAllText("$np\package.json", '{"dependencies":{"left-pad":"2"}}')
        $p = Get-PackageActionPlan -Row $r -Action Update -ExeMap @{ 'npm.cmd' = $uvNoop }
        $p.Supported | Should Be $false
        $p.Reason | Should Match 'uncommitted'
    }
    It 'never deletes files itself, uses the network, or starts anything but the planned tool' {
        $src = Get-Content -LiteralPath "$engine\PackageActions.ps1" -Raw
        $src | Should Not Match 'Remove-Item|\.Delete\(|rmdir|Set-Content|WriteAll|Invoke-Expression|Invoke-RestMethod|Invoke-WebRequest|Start-Process|New-Item'
    }
}

Describe 'Uninstall an installed program by name (Apps page, selected row)' {
    $script = Join-Path (Split-Path -Parent $PSScriptRoot) 'Engine\Install-Tracked.ps1'
    function Run-Tracked([string[]]$ArgList) {
        $ErrorActionPreference = 'Continue'; $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $script @ArgList 2>&1 | Out-String
        [pscustomobject]@{ Out = $out; Code = $LASTEXITCODE }
    }
    $hasWinget = [bool](Get-Command winget.exe -ErrorAction SilentlyContinue)
    It 'previews the exact winget command for a name and changes nothing' {
        if (-not $hasWinget) { return }
        $r = Run-Tracked @('-Name', 'Example Program 1.0 (64-bit)', '-Action', 'uninstall')
        $r.Out | Should Match 'Proposed operation: winget uninstall --name Example Program 1.0 \(64-bit\) --exact'
        $r.Out | Should Match 'Preview only'
    }
    It 'refuses Name together with Id, neither, an install, or unsafe characters' {
        if (-not $hasWinget) { return }
        (Run-Tracked @('-Name', 'X Y', '-Id', 'Git.Git', '-Action', 'uninstall')).Out | Should Match 'either Id or Name'
        (Run-Tracked @('-Action', 'uninstall')).Out | Should Match 'Give a package Id'
        (Run-Tracked @('-Name', 'X Y', '-Action', 'install')).Out | Should Match 'uninstalling an installed program only'
        (Run-Tracked @('-Name', 'Bad; calc', '-Action', 'uninstall')).Out | Should Match 'does not match|ValidatePattern|Cannot validate'
    }
}
