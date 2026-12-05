# Pester 3.4 syntax. Results you can act on (1.12.0): the winget upgrade list parser, the honest
# update outcome, Update-Programs.ps1 against a fake winget (nothing real is installed), the
# health-check fix map and source checks that keep the safety rules in place.
$app = Split-Path -Parent $PSScriptRoot
$engine = Join-Path $app 'Engine'

Describe 'winget upgrade list parsing' {
    . "$engine\Winget.ps1"
    $spin = "   -   `r   \   `r"
    $en = @"
$spin
Name                                                               Id                           Version       Available     Source
----------------------------------------------------------------------------------------------------------------------------------
Battle.net                                                         Blizzard.BattleNet           Unknown       2.0.0.4232    winget
GitHub CLI                                                         GitHub.cli                   2.106.0       2.106.1       winget
Microsoft Visual C++ 2015-2022 Redistributable (x86) - 14.42.34438 Microsoft.VCRedist.2015+.x86 14.42.34438.0 14.52.37029.0 winget
uv                                                                 astral-sh.uv                 0.13.12       0.13.13       winget
4 upgrades available.

The following packages have an upgrade available, but require explicit targeting for upgrade:
Name        Id              Version Available Source
----------------------------------------------------
Some Tool   Vendor.Tool     1.0     2.0       winget

1 package(s) have pins that prevent upgrade. Use the 'winget pin' command to view and edit pins.
Name        Id              Version Available Source
----------------------------------------------------
Pinned App  Vendor.Pinned   3.0     3.5       winget
"@
    $rows = @(ConvertFrom-WingetUpgradeText $en)
    It 'reads every row, keyed by the Id column (including ids with +)' {
        $rows.Count | Should Be 6
        ($rows | ForEach-Object { $_.Id }) -join ',' | Should Be 'Blizzard.BattleNet,GitHub.cli,Microsoft.VCRedist.2015+.x86,astral-sh.uv,Vendor.Tool,Vendor.Pinned'
        ($rows | Where-Object { $_.Id -eq 'GitHub.cli' }).Version | Should Be '2.106.0'
        ($rows | Where-Object { $_.Id -eq 'GitHub.cli' }).Available | Should Be '2.106.1'
        ($rows | Where-Object { $_.Id -eq 'Microsoft.VCRedist.2015+.x86' }).Name | Should Match '^Microsoft Visual C\+\+ 2015-2022'
    }
    It 'lists Unknown versions unticked and outside Update all (Battle.net)' {
        $b = $rows | Where-Object { $_.Id -eq 'Blizzard.BattleNet' }
        $b.Unknown | Should Be $true; $b.InAll | Should Be $false; $b.Selectable | Should Be $true; $b.Note | Should Match 'unknown'
    }
    It 'puts ordinary rows in Update all' { ($rows | Where-Object { $_.Id -eq 'astral-sh.uv' }).InAll | Should Be $true }
    It 'keeps explicit-targeting rows selectable but out of Update all' {
        $x = $rows | Where-Object { $_.Id -eq 'Vendor.Tool' }
        $x.Section | Should Be 'Explicit'; $x.InAll | Should Be $false; $x.Selectable | Should Be $true
    }
    It 'lists pinned rows but never lets them be chosen' {
        $p = $rows | Where-Object { $_.Id -eq 'Vendor.Pinned' }
        $p.Section | Should Be 'Pinned'; $p.Selectable | Should Be $false; $p.InAll | Should Be $false
    }
    It 'reads Swedish headers by position' {
        $sv = "Namn   ID          Version Tillg" + [char]0xE4 + "nglig K" + [char]0xE4 + "lla`n------------------------------------------------`nApp    A.B         1.0     1.1         winget`n"
        $r = @(ConvertFrom-WingetUpgradeText $sv)
        $r.Count | Should Be 1; $r[0].Id | Should Be 'A.B'; $r[0].Available | Should Be '1.1'
    }
    It 'skips truncated ids, summary lines and garbage instead of guessing' {
        $t = "Name   Id                Version Available Source`n--------------------------------------------------`nApp    Vendor.Lon" + [char]0x2026 + "       1.0     1.1       winget`n"
        @(ConvertFrom-WingetUpgradeText $t).Count | Should Be 0
        @(ConvertFrom-WingetUpgradeText '').Count | Should Be 0
        @(ConvertFrom-WingetUpgradeText 'No installed package found matching input criteria.').Count | Should Be 0
        { ConvertFrom-WingetUpgradeText ("x`n" * 50 + '----------') } | Should Not Throw
    }
    It 'reads the installed version from winget list' {
        $l = "Name  Id          Version Source`n--------------------------------`nuv    astral-sh.uv 0.13.12 winget`n"
        ConvertFrom-WingetListVersion $l 'astral-sh.uv' | Should Be '0.13.12'
        ConvertFrom-WingetListVersion $l 'Other.Id' | Should BeNullOrEmpty
    }
    It 'accepts only safe ids' {
        foreach ($ok in @('Git.Git', 'Microsoft.VCRedist.2015+.x86', 'astral-sh.uv')) { Test-WingetId $ok | Should Be $true }
        foreach ($bad in @('', 'A B', 'a;calc', '..\x', '$(x)', '-rf', 'a"b')) { Test-WingetId $bad | Should Be $false }
    }
}

Describe 'Update outcome is decided by reading the version back' {
    . "$engine\Winget.ps1"
    It 'Succeeded when the version moved' { (Get-UpgradeOutcome '1.0' '1.1' '1.1' 0).Result | Should Be 'Succeeded' }
    It 'Unchanged when winget exited 0 but the version did not move' { (Get-UpgradeOutcome '1.0' '1.0' '1.1' 0).Result | Should Be 'Unchanged' }
    It 'Failed with a plain reason when the program is running' {
        $o = Get-UpgradeOutcome '1.0' '1.0' '1.1' -1978334975
        $o.Result | Should Be 'Failed'; $o.Note | Should Match 'running'
    }
    It 'Restart needed instead of success when Windows must restart first' { (Get-UpgradeOutcome '1.0' '1.0' '1.1' -1978334967).Result | Should Be 'Restart needed' }
    It 'Unverified when the version cannot be read before or after' { (Get-UpgradeOutcome 'Unknown' 'Unknown' '2.0' 0).Result | Should Be 'Unverified' }
    It 'Failed when the program disappeared' { (Get-UpgradeOutcome '1.0' $null '1.1' 0).Result | Should Be 'Failed' }
    It 'explains the new upgrade codes' {
        foreach ($c in @(-1978334975, -1978335128, -1978335152, -1978334964)) { (Get-WingetExitInfo $c).Known | Should Be $true }
    }
}

Describe 'Update-Programs.ps1 with a fake winget (end to end)' {
    $fakeDir = Join-Path $TestDrive 'fakewinget'; New-Item -ItemType Directory $fakeDir | Out-Null
    $state = @{
        Installed = @{ 'A.B' = '1.0'; 'C.D' = '2.0'; 'E.F' = 'Unknown'; 'P.Q' = '3.0'; 'S.T' = '1.0' }
        Available = @{ 'A.B' = '1.1'; 'C.D' = '2.1'; 'E.F' = '5.0'; 'P.Q' = '3.5'; 'S.T' = '1.1' }
        Behavior  = @{ 'A.B' = 'ok'; 'C.D' = 'fail'; 'E.F' = 'ok'; 'S.T' = 'same' }
        Pinned    = @('P.Q')
    }
    ConvertTo-Json $state -Depth 4 | Set-Content (Join-Path $fakeDir 'state.json') -Encoding UTF8
    @'
$dir = Split-Path -Parent $MyInvocation.MyCommand.Path
$st = Get-Content (Join-Path $dir 'state.json') -Raw | ConvertFrom-Json
Add-Content (Join-Path $dir 'calls.txt') ($args -join ' ')
$idIx = [array]::IndexOf($args, '--id')
$id = if ($idIx -ge 0) { $args[$idIx + 1] } else { '' }
function Row($n, $i, $v, $a) { '{0,-12}{1,-12}{2,-10}{3,-10}winget' -f $n, $i, $v, $a }
if ($args[0] -eq 'upgrade' -and -not $id) {
    'Name        Id          Version   Available Source'; '-' * 52
    foreach ($p in $st.Installed.PSObject.Properties) { if ($st.Pinned -notcontains $p.Name -and $p.Value -ne $st.Available.($p.Name)) { Row ('App ' + $p.Name) $p.Name $p.Value $st.Available.($p.Name) } }
    ''; '1 package(s) have pins that prevent upgrade.'
    'Name        Id          Version   Available Source'; '-' * 52
    foreach ($p in $st.Pinned) { Row ('App ' + $p) $p $st.Installed.$p $st.Available.$p }
    exit 0
}
if ($args[0] -eq 'list') {
    'Name        Id          Version   Source'; '-' * 42
    if ($st.Installed.$id) { '{0,-12}{1,-12}{2,-10}winget' -f ('App ' + $id), $id, $st.Installed.$id }
    exit 0
}
if ($args[0] -eq 'upgrade') {
    switch ($st.Behavior.$id) {
        'ok'   { $st.Installed.$id = $st.Available.$id; ConvertTo-Json $st -Depth 4 | Set-Content (Join-Path $dir 'state.json'); 'Successfully installed'; exit 0 }
        'fail' { 'Application is currently running.'; exit -1978334975 }
        default { 'No change'; exit 0 }
    }
}
exit 0
'@ | Set-Content (Join-Path $fakeDir 'fake.ps1') -Encoding ASCII
    $cmd = Join-Path $fakeDir 'winget.cmd'
    [IO.File]::WriteAllText($cmd, "@powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"%~dp0fake.ps1`" %*`r`n@exit /b %ERRORLEVEL%`r`n")
    $local = Join-Path $TestDrive 'local'; New-Item -ItemType Directory $local | Out-Null
    $resultDir = Join-Path $TestDrive 'result'; New-Item -ItemType Directory $resultDir | Out-Null
    $old = $env:LOCALAPPDATA; $env:LOCALAPPDATA = $local
    try {
        $ErrorActionPreference = 'Continue'
        $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $engine 'Update-Programs.ps1') -Ids 'A.B,C.D,E.F,P.Q,S.T,G.H,bad;id' -ResultFolder $resultDir -WingetPath $cmd 2>&1 | Out-String
        $code = $LASTEXITCODE
    } finally { $env:LOCALAPPDATA = $old }
    $res = @((Get-Content (Join-Path $resultDir 'UpdateResult.json') -Raw | ConvertFrom-Json).Rows)
    $calls = @(Get-Content (Join-Path $fakeDir 'calls.txt'))
    function ResultOf($id) { ($res | Where-Object { $_.Id -eq $id }).Result }
    It 'finishes and writes one result row per chosen id' { $code | Should Be 0; $res.Count | Should Be 7; $out | Should Match 'Updated 2 of 7' }
    It 'verifies a real version change as Succeeded' { ResultOf 'A.B' | Should Be 'Succeeded'; ($res | Where-Object { $_.Id -eq 'A.B' }).After | Should Be '1.1' }
    It 'reports one failure without hiding the others' { ResultOf 'C.D' | Should Be 'Failed'; ($res | Where-Object { $_.Id -eq 'C.D' }).Note | Should Match 'running' }
    It 'says Unchanged when winget exits 0 but the version did not move' { ResultOf 'S.T' | Should Be 'Unchanged' }
    It 'updates an Unknown-version program only with --include-unknown' {
        ResultOf 'E.F' | Should Be 'Succeeded'
        @($calls | Where-Object { $_ -match '^upgrade --id E\.F ' -and $_ -match '--include-unknown' }).Count | Should Be 1
    }
    It 'refuses pinned ids, ids no longer in the list and invalid ids without running anything for them' {
        ResultOf 'P.Q' | Should Be 'Refused'; ResultOf 'G.H' | Should Be 'Refused'; ResultOf 'bad;id' | Should Be 'Refused'
        @($calls | Where-Object { $_ -match '--id (P\.Q|G\.H|bad)' }).Count | Should Be 0
    }
    It 'reads the update list again before changing anything' { $calls[0] | Should Match '^upgrade --include-unknown' }
    It 'runs one id at a time with --exact, and never an update-everything switch' {
        $ups = @($calls | Where-Object { $_ -match '^upgrade --id ' })
        $ups.Count | Should Be 4
        foreach ($c in $ups) { $c | Should Match '--exact --source winget --accept-package-agreements --accept-source-agreements' }
        @($calls | Where-Object { $_ -match '--all\b' }).Count | Should Be 0
    }
    It 'keeps an install record per update' { @(Get-ChildItem (Join-Path $local 'SystemManagement\Logs\Installations') -Directory).Count | Should Be 4 }
    It 'refuses a dangerous id at the Install-Tracked level too' {
        $r = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $engine 'Install-Tracked.ps1') -Id 'A.B; calc' -Action upgrade -WingetPath $cmd 2>&1 | Out-String
        $LASTEXITCODE | Should Not Be 0
    }
}

Describe 'Health check fixes' {
    . "$engine\SystemHealth.ps1"
    It 'maps rows that need a look to harmless fixes' {
        Get-HealthFixId ([pscustomobject]@{ Area = 'Updates'; Status = 'Warning' }) | Should Be 'update'
        Get-HealthFixId ([pscustomobject]@{ Area = 'Protection'; Status = 'Attention' }) | Should Be 'security'
        Get-HealthFixId ([pscustomobject]@{ Area = 'Disks'; Status = 'Attention' }) | Should Be 'disk-scan'
        Get-HealthFixId ([pscustomobject]@{ Area = 'Startup'; Status = 'Warning' }) | Should Be 'startup'
    }
    It 'gives OK and Info rows no fix' {
        Get-HealthFixId ([pscustomobject]@{ Area = 'Updates'; Status = 'OK' }) | Should Be ''
        Get-HealthFixId ([pscustomobject]@{ Area = 'Startup'; Status = 'Info' }) | Should Be ''
        Get-HealthFixId $null | Should Be ''
    }
}

Describe 'Result actions: source rules' {
    $dash = [IO.File]::ReadAllText((Join-Path $app 'Dashboard.ps1'))
    It 'never uses an update-everything switch' {
        foreach ($f in @('Dashboard.ps1', 'Engine\Winget.ps1', 'Engine\Install-Tracked.ps1', 'Engine\Update-Programs.ps1', 'Engine\Scripts.ps1')) {
            [IO.File]::ReadAllText((Join-Path $app $f)) | Should Not Match '(?i)(winget|upgrade)[^\r\n]*--all\b'
        }
    }
    It 'regression: no function hides the status-bar label behind a parameter or local named $status' {
        $dash | Should Not Match '\[string\]\$status\b'
        $dash | Should Not Match '(?m)^\s+\$status\s*='
        ([regex]::Matches($dash, '(?<![:\w])\$status\.(Text|ForeColor)')).Count | Should Be 0
    }
    It 'passes only ids to the update worker' {
        $dash | Should Match "Update-Programs\.ps1'\)\)\+' -Ids '"
        $dash.Contains('Start-ProgramUpdate $ids') | Should Be $true
    }
    It 'opens only Windows tools from a fixed list' {
        $dash | Should Match 'function Open-WindowsTool'
        $dash | Should Match 'Unknown Windows tool'
    }
    It 'keeps leftovers report-only (no delete action in its result)' {
        $i = $dash.IndexOf('function Start-LeftoverScan'); $j = $dash.IndexOf('# ---- Dev storage report', $i)
        $block = $dash.Substring($i, $j - $i)
        $block | Should Not Match "Text='(Delete|Remove)"
        $block | Should Not Match 'Remove-Item'
    }
}
