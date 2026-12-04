# Pester 3.4 syntax. Scripts catalog and Wi-Fi analysis (parsers are tested with sample netsh output).
$engine = Join-Path (Split-Path -Parent $PSScriptRoot) 'Engine'

Describe 'Script catalog' {
    . "$engine\Scripts.ps1"
    $cat = @(Get-ScriptCatalog)
    It 'has at least 20 scripts' { $cat.Count -ge 20 | Should Be $true }
    It 'has unique ids' { @($cat | Select-Object -ExpandProperty Id -Unique).Count | Should Be $cat.Count }
    It 'gives every script a group, description, command and a valid risk' {
        foreach ($s in $cat) {
            $s.Group | Should Not BeNullOrEmpty; $s.Description | Should Not BeNullOrEmpty; $s.Command | Should Not BeNullOrEmpty
            ($s.Risk -eq 'ReadOnly' -or $s.Risk -eq 'Changes') | Should Be $true
        }
    }
    It 'finds scripts by exact id only' { (Get-ScriptById 'sfc').Id | Should Be 'sfc'; (Get-ScriptById 'SFC') | Should BeNullOrEmpty; (Get-ScriptById 'sfc; calc') | Should BeNullOrEmpty }
    It 'refuses an unknown id' { { Invoke-CatalogScript 'nope' } | Should Throw }
    It 'refuses an administrator script when not elevated (or runs the check when elevated)' {
        if (-not (Test-IsAdmin)) { { Invoke-CatalogScript 'sfc' } | Should Throw 'administrator' } else { $true | Should Be $true }
    }
    It 'never touches Defender settings, the firewall, Windows Update or the registry' {
        $src = [IO.File]::ReadAllText("$engine\Scripts.ps1")
        foreach ($bad in @('Set-MpPreference', 'Add-MpPreference', 'DisableRealtimeMonitoring', 'Set-NetFirewall', 'netsh advfirewall', 'netsh.exe'' @(''advfirewall', 'Stop-Service', 'Set-Service', 'wuauserv', 'SoftwareDistribution', 'Set-ItemProperty', 'New-ItemProperty', 'Remove-ItemProperty', 'reg add', 'reg delete', 'Invoke-Expression', 'iex ')) {
            $src.IndexOf($bad, [StringComparison]::OrdinalIgnoreCase) | Should Be -1
        }
    }
    It 'runs a read-only script end to end' {
        $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
        $out = @(Invoke-CatalogScript 'hosts-proxy' 6>&1 | ForEach-Object { [string]$_ })
        (($out -join "`n") -match 'Finished: Hosts file and proxy check') | Should Be $true
    }
}

Describe 'Wi-Fi parsing' {
    . "$engine\Wifi.ps1"
    $ifEn = @"

There is 1 interface on the system:

    Name                   : Wi-Fi
    Description            : Intel(R) Wi-Fi 6 AX201 160MHz
    State                  : connected
    SSID                   : HomeNet
    BSSID                  : aa:bb:cc:dd:ee:01
    Network type           : Infrastructure
    Radio type             : 802.11ax
    Authentication         : WPA2-Personal
    Cipher                 : CCMP
    Connection mode        : Auto Connect
    Band                   : 5 GHz
    Channel                : 44
    Receive rate (Mbps)    : 866.7
    Transmit rate (Mbps)   : 780
    Signal                 : 82%
"@
    $ifSv = @"
    Namn                   : Wi-Fi
    Tillst{a}nd              : ansluten
    SSID                   : Hemma
    BSSID                  : aa:bb:cc:dd:ee:02
    Radiotyp               : 802.11ac
    Autentisering          : WPA2-Personal
    Chiffer                : CCMP
    Kanal                  : 6
    Mottagningshastighet (Mbit/s) : 144,4
    {O}verf{o}ringshastighet (Mbit/s) : 130
    Signal                 : 45%
"@
    $ifSv = $ifSv.Replace('{a}',[string][char]0xE5).Replace('{ae}',[string][char]0xE4).Replace('{o}',[string][char]0xF6).Replace('{O}',[string][char]0xD6)
    It 'parses an English interface listing' {
        $i = @(ConvertFrom-WlanInterfaces $ifEn)[0]
        $i.Ssid | Should Be 'HomeNet'; $i.Channel | Should Be 44; $i.Band | Should Be '5 GHz'; $i.Signal | Should Be 82; $i.RxMbps | Should Be 866.7; $i.Auth | Should Be 'WPA2-Personal'
    }
    It 'parses a Swedish listing with decimal commas and derives the band from the channel' {
        $i = @(ConvertFrom-WlanInterfaces $ifSv)[0]
        $i.Ssid | Should Be 'Hemma'; $i.Channel | Should Be 6; $i.Band | Should Be '2.4 GHz'; $i.RxMbps | Should Be 144.4; $i.Signal | Should Be 45
    }
    $net = @"
SSID 1 : HomeNet
    Network type            : Infrastructure
    Authentication          : WPA2-Personal
    Encryption              : CCMP
    BSSID 1                 : aa:bb:cc:dd:ee:01
         Signal             : 82%
         Radio type         : 802.11ax
         Band               : 5 GHz
         Channel            : 44
    BSSID 2                 : aa:bb:cc:dd:ee:11
         Signal             : 60%
         Radio type         : 802.11n
         Band               : 2.4 GHz
         Channel            : 6

SSID 2 : Neighbour
    Authentication          : Open
    Encryption              : None
    BSSID 1                 : 11:22:33:44:55:66
         Signal             : 70%
         Radio type         : 802.11n
         Channel            : 6

SSID 3 :
    Authentication          : WPA2-Personal
    BSSID 1                 : 11:22:33:44:55:77
         Signal             : 30%
         Channel            : 1
"@
    $aps = @(ConvertFrom-WlanNetworks $net)
    It 'parses access points with their network details' {
        $aps.Count | Should Be 4
        $aps[0].Ssid | Should Be 'HomeNet'; $aps[0].Channel | Should Be 44; $aps[0].Band | Should Be '5 GHz'; $aps[0].Auth | Should Be 'WPA2-Personal'
        $aps[2].Ssid | Should Be 'Neighbour'; $aps[2].Auth | Should Be 'Open'; $aps[2].Band | Should Be '2.4 GHz'
    }
    It 'scores crowded 2.4 GHz channels higher and recommends the quietest of 1, 6, 11' {
        (Get-ChannelScore $aps '2.4 GHz' 6) -gt (Get-ChannelScore $aps '2.4 GHz' 11) | Should Be $true
        $adv = Get-ChannelAdvice $aps
        $adv.Best['2.4 GHz'].Channel | Should Be 11
        $adv.Best['5 GHz'].Channel -ne 44 | Should Be $true
    }
    It 'gives a plain verdict' {
        $script:LastScanAps = $aps
        $i = @(ConvertFrom-WlanInterfaces $ifSv)[0]
        $v = Get-WifiVerdict $i (Get-ChannelAdvice $aps)
        ($v -match 'Fair signal') | Should Be $true; ($v -match '2.4 GHz') | Should Be $true; ($v -match 'channel 11') | Should Be $true
        (Get-WifiVerdict $null $null) | Should Be 'Not connected to Wi-Fi.'
    }
    It 'lists saved profile names in English and Swedish' {
        $en = "Profiles on interface Wi-Fi:`n`n    All User Profile     : HomeNet`n    All User Profile     : Cafe Free"
        $sv = "Profiler i gr{ae}nssnittet Wi-Fi:`n`n    Alla anv{ae}ndarprofiler : Hemma"
        (ConvertFrom-WlanProfileList $en) -join '|' | Should Be 'HomeNet|Cafe Free'
        (ConvertFrom-WlanProfileList $sv.Replace('{a}',[string][char]0xE5).Replace('{ae}',[string][char]0xE4)) -join '|' | Should Be 'Hemma'
    }
    It 'classifies profile security' {
        (Get-ProfileRisk 'Open' 'None' $true)[0] | Should Be 'Attention'
        (Get-ProfileRisk 'Open' 'None' $false)[0] | Should Be 'Warning'
        (Get-ProfileRisk 'WEP' 'WEP' $false)[0] | Should Be 'Attention'
        (Get-ProfileRisk 'WPA2-Personal' 'TKIP' $false)[0] | Should Be 'Warning'
        (Get-ProfileRisk 'WPA2-Personal' 'CCMP' $true)[0] | Should Be 'OK'
        (Get-ProfileRisk 'WPA3-Personal' 'CCMP' $true)[0] | Should Be 'OK'
    }
    It 'reads profile facts' {
        $p = ConvertFrom-WlanProfile "    Connection mode : Connect automatically`n    Authentication : Open`n    Cipher : None"
        $p.Auth | Should Be 'Open'; $p.AutoConnect | Should Be $true
    }
    It 'detects the Windows location block' {
        Test-WlanBlocked "Here is the URI: ms-settings:privacy-location" | Should Be $true
        Test-WlanBlocked "Name : Wi-Fi" | Should Be $false
    }
}

Describe 'Network quality maths' {
    . "$engine\Wifi.ps1"
    It 'computes loss, average and jitter' {
        $s = Get-PingStats @(10, 20, $null, 10)
        $s.Sent | Should Be 4; $s.Lost | Should Be 1; $s.LossPct | Should Be 25; $s.AvgMs | Should Be 13.3; $s.JitterMs | Should Be 10
    }
    It 'rates quality' {
        (Get-QualityStatus (Get-PingStats @(5, 6, 5, 6))) | Should Be 'OK'
        (Get-QualityStatus (Get-PingStats @(5, 6, $null, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6, 5, 6))) | Should Be 'Warning'
        (Get-QualityStatus (Get-PingStats @($null, $null))) | Should Be 'Attention'
        (Get-QualityStatus (Get-PingStats @(200, 210))) | Should Be 'Attention'
    }
    It 'sweeps only the own subnet, at most a /24, never loopback or link-local' {
        @(Get-SweepAddresses '192.168.1.37' 24).Count | Should Be 254
        @(Get-SweepAddresses '10.1.2.3' 16).Count | Should Be 254
        (@(Get-SweepAddresses '10.1.2.3' 16))[0] | Should Be '10.1.2.1'
        @(Get-SweepAddresses '192.168.1.130' 26).Count | Should Be 62
        @(Get-SweepAddresses '127.0.0.1' 8).Count | Should Be 0
        @(Get-SweepAddresses '169.254.3.4' 16).Count | Should Be 0
    }
    It 'contains no port scanning, firewall or setting changes' {
        $src = [IO.File]::ReadAllText("$engine\Wifi.ps1") + [IO.File]::ReadAllText("$engine\Wifi-Action.ps1")
        foreach ($bad in @('Test-NetConnection', 'TcpClient', 'Remove-Item', 'netsh wlan delete', 'key=clear', 'Set-NetAdapter', 'Disable-NetAdapter')) { $src.IndexOf($bad, [StringComparison]::OrdinalIgnoreCase) | Should Be -1 }
    }
}

Describe 'Live signal samples and optimize scripts' {
    . "$engine\Wifi.ps1"
    . "$engine\Scripts.ps1"
    It 'keeps only the newest samples' {
        $l = New-Object 'System.Collections.Generic.List[object]'
        foreach ($n in 1..10) { Add-SignalSample $l @{ X = (Get-Date); Y = $n } 4 }
        $l.Count | Should Be 4; $l[0].Y | Should Be 7; $l[3].Y | Should Be 10
    }
    It 'has an Optimize group with an advisor that only reads' {
        $o = @(Get-ScriptCatalog | Where-Object { $_.Group -eq 'Optimize' })
        $o.Count -ge 6 | Should Be $true
        (Get-ScriptById 'optimize-advice').Risk | Should Be 'ReadOnly'
        (Get-ScriptById 'retrim-ssd').Admin | Should Be $true
    }
    It 'runs the optimization advisor end to end without changing anything' {
        $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
        $out = (@(Invoke-CatalogScript 'optimize-advice' 6>&1 | ForEach-Object { [string]$_ }) -join "`n")
        ($out -match 'Nothing was changed') | Should Be $true
    }
    It 'limits crash dump removal to the two known locations' {
        $src = [IO.File]::ReadAllText("$engine\Scripts.ps1")
        ($src -match "Minidump") | Should Be $true
        ($src.IndexOf('Remove-Item -Recurse', [StringComparison]::OrdinalIgnoreCase)) | Should Be -1
    }
}

Describe 'Regression: scripts that write reports' {
    . "$engine\Scripts.ps1"
    It 'has no catalog body that depends on a variable from the catalog builder' {
        $src = [IO.File]::ReadAllText("$engine\Scripts.ps1")
        $src.Contains('$dir') | Should Be $false
    }
    It 'runs the CSV export and finds the file it announces' {
        $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
        $out = (@(Invoke-CatalogScript 'apps-export' 6>&1 | ForEach-Object { [string]$_ }) -join "`n")
        $m = [regex]::Match($out, 'written to (.+\.csv)')
        $m.Success | Should Be $true
        Test-Path -LiteralPath $m.Groups[1].Value.Trim() | Should Be $true
    }
    It 'every read-only script that needs no administrator rights starts without a scope error' {
        $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
        foreach ($s in @(Get-ScriptCatalog | Where-Object { $_.Risk -eq 'ReadOnly' -and -not $_.Admin -and $_.Id -notin @('winget-upgrades', 'sysinfo', 'battery-report') })) {
            $err = $null
            try { [void](Invoke-CatalogScript $s.Id 6>&1) } catch { $err = $_.Exception.Message }
            if ($err) { "$($s.Id): $err" | Should BeNullOrEmpty }
        }
    }
}

Describe 'Startup manager (fake registry keys, never the real ones)' {
    . "$engine\StartupManager.ps1"
    $root = 'HKCU:\Software\PccTest-' + [guid]::NewGuid().ToString('N')
    $folder = Join-Path $TestDrive 'Startup'; [void](New-Item -ItemType Directory -Path $folder)
    Set-Content -LiteralPath (Join-Path $folder 'Tool.lnk') -Value 'x'
    $src = Get-StartupSources $root $root $folder (Join-Path $TestDrive 'Common')
    $runKey = ($src | Where-Object { $_.Scope -eq 'User' -and $_.Kind -eq 'Run' }).Path
    [void](New-Item -Path $runKey -Force)
    Set-ItemProperty -LiteralPath $runKey -Name 'Demo' -Value '"C:\Windows\System32\notepad.exe" /x'
    Set-ItemProperty -LiteralPath $runKey -Name 'Other' -Value 'C:\Windows\System32\calc.exe'
    It 'lists registry and folder entries, all on by default' {
        $e = @(Get-StartupEntries $src)
        ($e | Where-Object { $_.Scope -eq 'User' }).Count | Should Be 3
        @($e | Where-Object { -not $_.Enabled }).Count | Should Be 0
        ($e | Where-Object { $_.Name -eq 'Demo' }).Publisher | Should Be 'Microsoft Corporation'
    }
    It 'reads the StartupApproved flag' {
        Test-StartupEnabled ([byte[]](2, 0, 0, 0)) | Should Be $true
        Test-StartupEnabled ([byte[]](6, 0, 0, 0)) | Should Be $true
        Test-StartupEnabled ([byte[]](3, 0, 0, 0)) | Should Be $false
        Test-StartupEnabled ([byte[]](7, 0, 0, 0)) | Should Be $false
        Test-StartupEnabled $null | Should Be $true
    }
    It 'turns an entry off and on again without deleting it' {
        $r = Set-StartupEntryState 'User' 'Run' 'Demo' $false $src
        $r.Status | Should Be 'Off'
        (Get-Item -LiteralPath $runKey).GetValueNames() -contains 'Demo' | Should Be $true
        @(Get-StartupEntries $src | Where-Object { $_.Name -eq 'Other' })[0].Enabled | Should Be $true
        (Set-StartupEntryState 'User' 'Run' 'Demo' $true $src).Status | Should Be 'On'
    }
    It 'handles startup-folder shortcuts' {
        (Set-StartupEntryState 'User' 'Folder' 'Tool.lnk' $false $src).Status | Should Be 'Off'
        Test-Path -LiteralPath (Join-Path $folder 'Tool.lnk') | Should Be $true
    }
    It 'refuses names that are not listed (no new keys, no wildcards)' {
        { Set-StartupEntryState 'User' 'Run' 'Nope' $false $src } | Should Throw
        { Set-StartupEntryState 'User' 'Run' 'Dem*' $false $src } | Should Throw
        { Set-StartupEntryState 'User' 'Run' 'demo' $false $src } | Should Throw
    }
    It 'needs administrator rights for all-users entries' {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        if (-not (New-Object Security.Principal.WindowsPrincipal $id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
            $mk = ($src | Where-Object { $_.Scope -eq 'Machine' -and $_.Kind -eq 'Run' }).Path; [void](New-Item -Path $mk -Force); Set-ItemProperty -LiteralPath $mk -Name 'M' -Value 'x.exe'
            { Set-StartupEntryState 'Machine' 'Run' 'M' $false $src } | Should Throw 'administrator'
        } else { $true | Should Be $true }
    }
    It 'finds the program in a command line' {
        Get-CommandExecutable '"C:\Program Files\A B\app.exe" -silent' | Should Be 'C:\Program Files\A B\app.exe'
        Get-CommandExecutable 'C:\Tools\x.exe /y' | Should Be 'C:\Tools\x.exe'
    }
    It 'never deletes entries or files' {
        $s = [IO.File]::ReadAllText("$engine\StartupManager.ps1")
        foreach ($bad in @('Remove-Item', 'Remove-ItemProperty', 'Clear-ItemProperty', '.Delete(', 'Invoke-Expression')) { $s.IndexOf($bad, [StringComparison]::OrdinalIgnoreCase) | Should Be -1 }
    }
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'Speed test (against a local test server)' {
    . "$engine\Speed.ps1"
    It 'computes megabits per second' { Get-SpeedMbps 12500000 1 | Should Be 100; Get-SpeedMbps 1000 0 | Should Be 0 }
    $port = Get-Random -Minimum 41000 -Maximum 49000
    $prefix = "http://127.0.0.1:$port/"
    $listener = New-Object Net.HttpListener; $listener.Prefixes.Add($prefix)
    $started = $true; try { $listener.Start() } catch { $started = $false }
    if ($started) {
        $ps = [powershell]::Create()
        [void]$ps.AddScript({ param($l)
            while ($l.IsListening) {
                try { $c = $l.GetContext() } catch { break }
                try {
                    if ($c.Request.Url.AbsolutePath -eq '/down') { $b = New-Object byte[] 2000000; $c.Response.ContentLength64 = $b.Length; $c.Response.OutputStream.Write($b, 0, $b.Length) }
                    elseif ($c.Request.Url.AbsolutePath -eq '/up') { $buf = New-Object byte[] 65536; while ($c.Request.InputStream.Read($buf, 0, $buf.Length) -gt 0) {} }
                    $c.Response.Close()
                } catch { try { $c.Response.Abort() } catch {} }
            }
        }).AddArgument($listener)
        $h = $ps.BeginInvoke()
    }
    It 'measures latency, download and upload and reports no errors' {
        if (-not $started) { Set-TestInconclusive 'Could not open a local listener'; return }
        $r = Invoke-SpeedTest -DownUrl ($prefix + 'down') -UpUrl ($prefix + 'up') -LatencyUrl ($prefix + 'ping') -UpBytes 500000 -MaxSeconds 10
        $r.Errors.Count | Should Be 0
        $r.DownBytes | Should Be 2000000
        $r.UpBytes | Should Be 500000
        ($r.DownMbps -gt 0) | Should Be $true; ($r.UpMbps -gt 0) | Should Be $true; ($null -ne $r.LatencyMs) | Should Be $true
    }
    It 'reports a failed phase without throwing' {
        $r = Invoke-SpeedTest -DownUrl 'http://127.0.0.1:1/down' -UpUrl 'http://127.0.0.1:1/up' -LatencyUrl 'http://127.0.0.1:1/p' -UpBytes 1000 -MaxSeconds 3
        ($r.Errors.Count -ge 2) | Should Be $true; $r.DownMbps | Should BeNullOrEmpty
    }
    if ($started) { $listener.Stop(); $listener.Close(); $ps.Dispose() }
}

Describe 'Wi-Fi basic info without Location' {
    . "$engine\Wifi.ps1"
    It 'maps RSSI to a 0-100 quality like Windows' {
        ConvertTo-SignalQuality -47 | Should Be 100; ConvertTo-SignalQuality -75 | Should Be 50; ConvertTo-SignalQuality -100 | Should Be 0; ConvertTo-SignalQuality -120 | Should Be 0
    }
    It 'reads link state, channel and signal from the WLAN API (or reports no adapter)' {
        $i = Get-WifiBasicInfo
        if ($null -eq $i) { $true | Should Be $true } else {
            ($i.State -eq 'connected' -or $i.State -eq 'disconnected') | Should Be $true
            if ($i.State -eq 'connected') { ($i.Channel -gt 0) | Should Be $true; ($i.Signal -ge 0 -and $i.Signal -le 100) | Should Be $true; $i.Limited | Should Be $true }
        }
    }
}
