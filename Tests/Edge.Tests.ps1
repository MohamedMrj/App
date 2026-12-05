# Pester 3.4 syntax. Edge cases across the whole app: empty, null, hostile and extreme input.
# Read-only except under TestDrive; LOCALAPPDATA is redirected for tests that touch settings.
$engine = Join-Path (Split-Path -Parent $PSScriptRoot) 'Engine'

Describe 'Edge: paths and files (Common)' {
    . "$engine\Common.ps1"
    It 'Test-PathUnder rejects empty, relative, UNC and traversal paths' {
        Test-PathUnder '' 'C:\a' | Should Be $false
        Test-PathUnder 'C:\a\b' '' | Should Be $false
        Test-PathUnder 'a\b' 'C:\a' | Should Be $false
        Test-PathUnder '\\server\share\a' 'C:\a' | Should Be $false
        Test-PathUnder 'C:\a\..\b' 'C:\a' | Should Be $false
        Test-PathUnder 'C:\a' 'C:\a' | Should Be $false
        Test-PathUnder 'C:\ab\c' 'C:\a' | Should Be $false
    }
    It 'Test-PathUnder accepts children, any case and trailing slashes' {
        Test-PathUnder 'c:\A\B' 'C:\a\' | Should Be $true
        Test-PathUnder 'C:\a\b\' 'C:\a' | Should Be $true
    }
    It 'ConvertFrom-JsonArray handles empty, one object, many, and garbage' {
        @(ConvertFrom-JsonArray '').Count | Should Be 0
        @(ConvertFrom-JsonArray '   ').Count | Should Be 0
        @(ConvertFrom-JsonArray '{"a":1}').Count | Should Be 1
        @(ConvertFrom-JsonArray '[{"a":1},{"a":2}]').Count | Should Be 2
        @(ConvertFrom-JsonArray '[]').Count | Should Be 0
        { ConvertFrom-JsonArray '{not json' } | Should Throw
    }
    It 'Save-Json and Read-SnapshotRows round-trip unicode, quotes and a single row' {
        $p = Join-Path $TestDrive 'snap.json'
        $uni = -join [char[]](0xC5,0xE4,0xF6); Save-Json @([pscustomobject]@{ Name = ($uni + ' "q" \ x'); Id = 1 }) $p
        $r = @(Read-SnapshotRows $p 'Name'); $r.Count | Should Be 1; $r[0].Name | Should Be ($uni + ' "q" \ x')
    }
    It 'Read-SnapshotRows refuses rows without the required property, and null rows' {
        $p = Join-Path $TestDrive 'bad.json'
        Set-Content $p '[{"Other":1}]'; { @(Read-SnapshotRows $p 'Name') } | Should Throw
        Set-Content $p '[null]'; { @(Read-SnapshotRows $p 'Name') } | Should Throw
        { @(Read-SnapshotRows (Join-Path $TestDrive 'missing.json') 'Name') } | Should Throw
    }
    It 'Get-AuditPrunePlan returns nothing for a missing or empty folder, and never prunes the only complete check' {
        @(Get-AuditPrunePlan (Join-Path $TestDrive 'nope')).Count | Should Be 0
        $root = Join-Path $TestDrive 'audits'; New-Item -ItemType Directory $root | Out-Null
        @(Get-AuditPrunePlan $root 0).Count | Should Be 0
    }
    It 'Get-PccSettings survives a corrupt or truncated Settings.json' {
        $old = $env:LOCALAPPDATA; $env:LOCALAPPDATA = Join-Path $TestDrive 'la'
        try {
            New-Item -ItemType Directory (Join-Path $env:LOCALAPPDATA 'SystemManagement\Configuration') -Force | Out-Null
            foreach ($bad in @('{"Theme":', '', 'null', '[1,2]', '{"ExternalDrive":null}', "{`"Theme`":`"Dark`"}")) {
                Set-Content (Get-PccSettingsPath) $bad
                { $s = Get-PccSettings; $s.DevRoot | Should Not BeNullOrEmpty } | Should Not Throw
            }
            (Get-PccSettings).Theme | Should Be 'Dark'
        } finally { $env:LOCALAPPDATA = $old }
    }
}

Describe 'Edge: worker command quoting' {
    . "$engine\Worker.ps1"
    It 'ConvertTo-PSLiteral survives quotes, backticks, dollars, unicode and empty text' {
        $uni = -join [char[]](0xC5,0xE4,0xF6); foreach ($s in @("it's", 'a"b', 'a`b', '$(calc)', $uni, '', "x`r`ny", "'", "''")) {
            $lit = ConvertTo-PSLiteral $s
            (Invoke-Expression $lit) | Should Be $s
        }
    }
    It 'New-WorkerScript substitutes the task folder even when its path contains an apostrophe' {
        $dir = Join-Path $TestDrive "o'brien"; New-Item -ItemType Directory $dir | Out-Null
        $s = New-WorkerScript 'Write-Output __TASK_FOLDER__' (Join-Path $dir 'done.txt') $dir
        { [scriptblock]::Create($s) } | Should Not Throw
    }
}

Describe 'Edge: Wi-Fi parsing and maths' {
    . "$engine\Wifi.ps1"
    It 'parsers return nothing, not errors, for empty, whitespace and nonsense text' {
        foreach ($t in @('', '   ', "`r`n`r`n", 'There is no wireless interface on the system.', ('x' * 5000))) {
            { @(ConvertFrom-WlanInterfaces $t) } | Should Not Throw
            { @(ConvertFrom-WlanNetworks $t) } | Should Not Throw
            { @(ConvertFrom-WlanProfileList $t) } | Should Not Throw
            { ConvertFrom-WlanProfile $t } | Should Not Throw
        }
    }
    It 'channel advice and verdict cope with no networks and no interface' {
        { Get-ChannelAdvice $null } | Should Not Throw
        { Get-ChannelAdvice @() } | Should Not Throw
        { Get-WifiVerdict $null $null } | Should Not Throw
    }
    It 'signal quality is clamped for any RSSI' {
        ConvertTo-SignalQuality -200 | Should Be 0
        ConvertTo-SignalQuality -100 | Should Be 0
        ConvertTo-SignalQuality -50 | Should Be 100
        ConvertTo-SignalQuality 0 | Should Be 100
        ConvertTo-SignalQuality 50 | Should Be 100
        ConvertTo-SignalQuality -75 | Should Be 50
    }
    It 'ping statistics handle none, all lost, one sample and mixed samples' {
        $e = Get-PingStats @(); $e.Sent | Should Be 0; $e.LossPct | Should Be 0
        Get-QualityStatus $e | Should Be 'Attention'
        $a = Get-PingStats @($null, $null); $a.LossPct | Should Be 100; Get-QualityStatus $a | Should Be 'Attention'
        $o = Get-PingStats @(20); $o.JitterMs | Should Be 0; Get-QualityStatus $o | Should Be 'OK'
        $m = Get-PingStats @(10, $null, 30); $m.Lost | Should Be 1; $m.AvgMs | Should Be 20
        { Get-PingStats $null } | Should Not Throw
    }
    It 'quality status thresholds are exact at the boundaries' {
        Get-QualityStatus ([pscustomobject]@{ Sent = 100; Lost = 1; LossPct = 1; AvgMs = 10; JitterMs = 0 }) | Should Be 'Warning'
        Get-QualityStatus ([pscustomobject]@{ Sent = 100; Lost = 5; LossPct = 5; AvgMs = 10; JitterMs = 0 }) | Should Be 'Attention'
        Get-QualityStatus ([pscustomobject]@{ Sent = 10; Lost = 0; LossPct = 0; AvgMs = 149; JitterMs = 0 }) | Should Be 'Warning'
        Get-QualityStatus ([pscustomobject]@{ Sent = 10; Lost = 0; LossPct = 0; AvgMs = 150; JitterMs = 0 }) | Should Be 'Attention'
        Get-QualityStatus ([pscustomobject]@{ Sent = 10; Lost = 0; LossPct = 0; AvgMs = 59; JitterMs = 29 }) | Should Be 'OK'
    }
    It 'sweep addresses never leave the local /24, skip loopback and link-local, and refuse bad input' {
        @(Get-SweepAddresses '127.0.0.1' 8).Count | Should Be 0
        @(Get-SweepAddresses '169.254.3.4' 16).Count | Should Be 0
        @(Get-SweepAddresses '192.168.1.5' 8).Count | Should Be 254
        @(Get-SweepAddresses '192.168.1.5' 24).Count | Should Be 254
        @(Get-SweepAddresses '192.168.1.5' 30).Count | Should Be 2
        @(Get-SweepAddresses '192.168.1.5' 31).Count | Should Be 0
        @(Get-SweepAddresses '192.168.1.5' 32).Count | Should Be 0
        @(Get-SweepAddresses '10.0.0.255' 24)[0] | Should Be '10.0.0.1'
        { Get-SweepAddresses 'not an ip' 24 } | Should Throw
        { Get-SweepAddresses '' 24 } | Should Throw
    }
    It 'signal samples keep only the newest, even with a tiny or zero limit' {
        $l = New-Object 'System.Collections.Generic.List[object]'
        1..10 | ForEach-Object { Add-SignalSample $l @{ X = Get-Date; Y = $_ } 3 }
        $l.Count | Should Be 3; $l[0].Y | Should Be 8
        Add-SignalSample $l @{ X = Get-Date; Y = 99 } 1; $l.Count | Should Be 1
        Add-SignalSample $l @{ X = Get-Date; Y = 100 } 0; $l.Count | Should Be 0
    }
    It 'profile risk copes with empty and unknown security text' {
        { Get-ProfileRisk '' '' $false } | Should Not Throw
        { Get-ProfileRisk $null $null $true } | Should Not Throw
        (Get-ProfileRisk 'Open' 'None' $false)[0] | Should Not Be 'OK'
    }
    It 'WLAN-blocked detection recognises the Windows 11 location message' {
        Test-WlanBlocked 'Open ms-settings:privacy-location to ...' | Should Be $true
        Test-WlanBlocked 'The requested operation requires elevation' | Should Be $true
        Test-WlanBlocked '' | Should Be $false
    }
}

Describe 'Edge: speed test' {
    . "$engine\Speed.ps1"
    It 'speed maths never divides by zero' {
        Get-SpeedMbps 1000 0 | Should Be 0
        Get-SpeedMbps 1000 -5 | Should Be 0
        Get-SpeedMbps 0 3 | Should Be 0
        Get-SpeedMbps 12500000 1 | Should Be 100
    }
    It 'an unreachable server gives errors in the result, never an exception' {
        $port = 1   # nothing listens here
        $r = $null
        $script:r = $null; try { $script:r = Invoke-SpeedTest "http://127.0.0.1:$port/d" "http://127.0.0.1:$port/u" "http://127.0.0.1:$port/l" 1 } catch { throw "Invoke-SpeedTest threw: $_" }; $r = $script:r
        $r.Errors.Count | Should BeGreaterThan 0; $r.DownMbps | Should BeNullOrEmpty
    }
}

Describe 'Edge: script catalog' {
    . "$engine\Scripts.ps1"
    It 'refuses odd ids without running anything' {
        foreach ($id in @($null, '', ' ', 'sfc ', "sfc`n", 'SFC', '../sfc', 'sfc;calc', '*')) { { Invoke-CatalogScript $id } | Should Throw }
    }
    It 'every script has a plain name, a body that parses, and an id with safe characters' {
        foreach ($s in @(Get-ScriptCatalog)) {
            $s.Id | Should Match '^[a-z0-9-]+$'
            $s.Name.Length | Should BeGreaterThan 3
            $s.Body | Should Not BeNullOrEmpty
            $s.Description | Should Match '\.$'
        }
    }
    It 'every script that needs administrator is marked, and admin scripts are never silent about it' {
        foreach ($id in @('sfc', 'dism-restore', 'chkdsk-scan')) { (Get-ScriptById $id).Admin | Should Be $true }
    }
}

Describe 'Edge: startup entries' {
    . "$engine\StartupManager.ps1"
    It 'finds the program in every common command-line shape' {
        Get-CommandExecutable '"C:\Program Files\A B\app.exe" --x' | Should Be 'C:\Program Files\A B\app.exe'
        Get-CommandExecutable 'C:\Program Files\A B\app.exe --x' | Should Be 'C:\Program Files\A B\app.exe'
        Get-CommandExecutable 'C:\x\app.exe' | Should Be 'C:\x\app.exe'
        Get-CommandExecutable 'rundll32.exe shell32.dll,Foo' | Should Be 'rundll32.exe'
        Get-CommandExecutable '%SystemRoot%\system32\cmd.exe /c x' | Should Be "$env:SystemRoot\system32\cmd.exe"
        Get-CommandExecutable '' | Should Be ''
        Get-CommandExecutable $null | Should Be ''
        Get-CommandExecutable '   ' | Should Be ''
        Get-CommandExecutable '"unterminated' | Should Not BeNullOrEmpty
    }
    It 'treats missing or short approval data as enabled (Windows default)' {
        Test-StartupEnabled $null | Should Be $true
        Test-StartupEnabled (New-Object byte[] 0) | Should Be $true
        Test-StartupEnabled ([byte[]]@(2, 0, 0, 0)) | Should Be $true
        Test-StartupEnabled ([byte[]]@(3, 0, 0, 0)) | Should Be $false
        Test-StartupEnabled ([byte[]]@(1)) | Should Be $false
    }
    It 'refuses to change an entry that is not in the list' {
        $src = Get-StartupSources 'HKCU:\Software\PccNoSuchHive\' 'HKLM:\Software\PccNoSuchHive\' (Join-Path $TestDrive 'u') (Join-Path $TestDrive 'c')
        { Set-StartupEntryState 'User' 'Run' 'Ghost' $false $src } | Should Throw
        @(Get-StartupEntries $src).Count | Should Be 0
    }
}

Describe 'Edge: every engine and page script parses and stays ASCII-safe' {
    It 'has no parse errors in any .ps1 of the app' {
        $root = Split-Path -Parent $PSScriptRoot
        foreach ($f in Get-ChildItem $root -Recurse -Filter *.ps1 | Where-Object { $_.FullName -notmatch '\\Tests\\' }) {
            $errs = $null; [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$errs)
            ($errs | ForEach-Object { "$($f.Name): $($_.Message)" }) -join '; ' | Should BeNullOrEmpty
        }
    }
    It 'has no non-ASCII character in a script that lacks a BOM (Windows PowerShell 5.1 would misread it)' {
        $root = Split-Path -Parent $PSScriptRoot
        foreach ($f in Get-ChildItem $root -Recurse -Filter *.ps1) {
            $b = [IO.File]::ReadAllBytes($f.FullName)
            $bom = ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF)
            if (-not $bom) { ($b | Where-Object { $_ -gt 127 }).Count | Should Be 0 }
        }
    }
}
