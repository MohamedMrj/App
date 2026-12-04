#requires -Version 5.1
# Worker entry point for the Wi-Fi page. Read-only. Writes Result.json:
#   { Title, Verdict, Columns[], Rows[] }  which the dashboard shows in a table.
[CmdletBinding()]param(
    [Parameter(Mandatory)][ValidateSet('Current', 'Scan', 'Quality', 'Profiles', 'Devices', 'Speed')][string]$Action,
    [string]$ResultFolder
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Common.ps1"
. "$PSScriptRoot\Wifi.ps1"
. "$PSScriptRoot\Speed.ps1"

function Save-Result([string]$Title, [string]$Verdict, [string[]]$Columns, $Rows) {
    Write-Host $Verdict
    if ($ResultFolder) { Save-Json ([ordered]@{ Title = $Title; Verdict = $Verdict; Columns = $Columns; Rows = @($Rows) }) (Join-Path $ResultFolder 'WifiResult.json') }
}
function Get-Interfaces { @(ConvertFrom-WlanInterfaces (Invoke-Netsh @('wlan', 'show', 'interfaces'))) }
function Get-Aps { @(ConvertFrom-WlanNetworks (Invoke-Netsh @('wlan', 'show', 'networks', 'mode=bssid'))) }

try {
switch ($Action) {
    'Current' {
        Write-Host 'Reading the current Wi-Fi connection. Nothing is changed.'
        $limited = $false
        try { $if = @(Get-Interfaces) } catch {
            if ($_.Exception.Message -ne 'WLAN_LOCATION') { throw }
            $limited = $true; $b = Get-WifiBasicInfo; $if = @(); if ($b) { $if = @($b) }
        }
        if (-not $if.Count) { Save-Result 'Current connection' 'No Wi-Fi adapter was found (or the WLAN service is off).' @('Item', 'Value') @(); return }
        $i = $if[0]
        $script:LastScanAps = @(); $adv = $null
        if (-not $limited) { $script:LastScanAps = @(Get-Aps); $adv = Get-ChannelAdvice $script:LastScanAps }
        $rows = @(
            [pscustomobject]@{ Item = 'Adapter'; Value = $i.Name }
            [pscustomobject]@{ Item = 'State'; Value = $i.State }
            [pscustomobject]@{ Item = 'Network (SSID)'; Value = $i.Ssid }
            [pscustomobject]@{ Item = 'Access point (BSSID)'; Value = $i.Bssid }
            [pscustomobject]@{ Item = 'Signal'; Value = ('{0}%' -f $i.Signal) }
            [pscustomobject]@{ Item = 'Band'; Value = $i.Band }
            [pscustomobject]@{ Item = 'Channel'; Value = $i.Channel }
            [pscustomobject]@{ Item = 'Wi-Fi standard'; Value = $i.Radio }
            [pscustomobject]@{ Item = 'Receive speed'; Value = ('{0} Mbps' -f $i.RxMbps) }
            [pscustomobject]@{ Item = 'Send speed'; Value = ('{0} Mbps' -f $i.TxMbps) }
            [pscustomobject]@{ Item = 'Security'; Value = ($i.Auth + ' / ' + $i.Cipher) }
        )
        if ($limited) {
            $rows = @($rows | Where-Object { $_.Item -notin 'Access point (BSSID)', 'Wi-Fi standard', 'Security' })
            $rows += [pscustomobject]@{ Item = 'Signal strength'; Value = ('{0} dBm' -f $i.RssiDbm) }
            $rows += [pscustomobject]@{ Item = 'Not shown'; Value = 'Access point, Wi-Fi standard and security (Windows hides them while Location is off for desktop apps)' }
        }
        Save-Result 'Current connection' ((Get-WifiVerdict $i $adv) + $(if ($limited) { ' (Basic details only: Windows is hiding the rest. Turn on Location for full details.)' } else { '' })) @('Item', 'Value') $rows
    }
    'Scan' {
        Write-Host 'Scanning for nearby networks. Nothing is changed.'
        $aps = @(Get-Aps)
        $script:LastScanAps = $aps
        if (-not $aps.Count) { Save-Result 'Nearby networks' 'No networks found (is Wi-Fi on? Location services may be required for scanning).' @('Ssid', 'Signal') @(); return }
        $adv = Get-ChannelAdvice $aps
        $rows = @($aps | Sort-Object { $_.Signal } -Descending | ForEach-Object {
            [pscustomobject]@{ Network = $(if ($_.Ssid) { $_.Ssid } else { '(hidden)' }); Signal = ('{0}%' -f $_.Signal); Band = $_.Band; Channel = $_.Channel; Standard = $_.Radio; Security = $_.Auth; Bssid = $_.Bssid } })
        $tips = @(foreach ($b in @('2.4 GHz', '5 GHz')) { if ($adv.Best.ContainsKey($b)) { "$b best channel: $($adv.Best[$b].Channel)" } })
        $crowd = @($adv.Rows | Sort-Object Load -Descending | Select-Object -First 3 | ForEach-Object { "$($_.Band) ch $($_.Channel): $($_.Networks) network(s)" })
        Save-Result 'Nearby networks' ("{0} access points. {1}. Busiest: {2}." -f $aps.Count, ($tips -join '; '), ($crowd -join ', ')) @('Network', 'Signal', 'Band', 'Channel', 'Standard', 'Security', 'Bssid') $rows
    }
    'Quality' {
        Write-Host 'Testing connection quality (about 30 seconds). Sends 30 small pings to your router and to 1.1.1.1.'
        $gw = $null
        try { $gw = (Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction Stop | Sort-Object RouteMetric | Select-Object -First 1).NextHop } catch {}
        $targets = New-Object 'System.Collections.Generic.List[object]'
        if ($gw -and $gw -ne '0.0.0.0') { $targets.Add(@{ Name = 'Router'; Host = $gw }) }
        $targets.Add(@{ Name = 'Internet (1.1.1.1)'; Host = '1.1.1.1' })
        $ping = New-Object Net.NetworkInformation.Ping
        $times = @{}; foreach ($t in $targets) { $times[$t.Name] = New-Object 'System.Collections.Generic.List[object]' }
        for ($n = 0; $n -lt 30; $n++) {
            foreach ($t in $targets) {
                try { $r = $ping.Send($t.Host, 1000); $times[$t.Name].Add($(if ($r.Status -eq 'Success') { [double]$r.RoundtripTime } else { $null })) } catch { $times[$t.Name].Add($null) }
            }
            if ($n % 10 -eq 9) { Write-Host ("  {0}/30" -f ($n + 1)) }
            Start-Sleep -Milliseconds 900
        }
        $rows = New-Object 'System.Collections.Generic.List[object]'; $worst = 'OK'; $notes = @()
        foreach ($t in $targets) {
            $s = Get-PingStats $times[$t.Name].ToArray(); $st = Get-QualityStatus $s
            $rows.Add([pscustomobject]@{ Target = $t.Name; Status = $st; AvgMs = $s.AvgMs; JitterMs = $s.JitterMs; MaxMs = $s.MaxMs; LossPct = $s.LossPct })
            if ($st -eq 'Attention') { $worst = 'Attention' } elseif ($st -eq 'Warning' -and $worst -eq 'OK') { $worst = 'Warning' }
        }
        # DNS timing (system resolver, uncached names are not guaranteed: indicative only).
        foreach ($d in @('microsoft.com', 'wikipedia.org', 'cloudflare.com')) {
            $sw = [Diagnostics.Stopwatch]::StartNew()
            try { [void](Resolve-DnsName $d -Type A -DnsOnly -ErrorAction Stop); $ms = $sw.Elapsed.TotalMilliseconds; $rows.Add([pscustomobject]@{ Target = "DNS lookup $d"; Status = $(if ($ms -ge 300) { 'Warning' } else { 'OK' }); AvgMs = [math]::Round($ms, 1); JitterMs = ''; MaxMs = ''; LossPct = '' }) }
            catch { $rows.Add([pscustomobject]@{ Target = "DNS lookup $d"; Status = 'Attention'; AvgMs = ''; JitterMs = ''; MaxMs = ''; LossPct = 'failed' }); $worst = 'Attention' }
        }
        $if = $null; try { $if = @(Get-Interfaces) | Select-Object -First 1 } catch { try { $if = Get-WifiBasicInfo } catch { Write-Host '(Signal history not updated: no Wi-Fi details available.)' } }
        if ($if -and $if.Ssid) { try { Add-WifiHistory $if (Get-PingStats $times[$targets[$targets.Count - 1].Name].ToArray()) } catch {} }
        $r0 = $rows[0]
        $verdict = switch ($worst) {
            'OK' { 'Connection quality is good.' }
            'Warning' { 'Connection works but shows some delay or loss.' }
            default { 'Connection has real problems (high delay or lost packets).' }
        }
        if ($targets.Count -gt 1 -and $rows[0].Status -eq 'OK' -and $rows[1].Status -ne 'OK') { $verdict += ' The router answers fine, so the problem is beyond your Wi-Fi (internet provider or DNS).' }
        elseif ($targets.Count -gt 1 -and $rows[0].Status -ne 'OK') { $verdict += ' Even the router is slow or drops packets: look at signal strength and channel crowding.' }
        Save-Result 'Connection quality' $verdict @('Target', 'Status', 'AvgMs', 'JitterMs', 'MaxMs', 'LossPct') $rows.ToArray()
    }
    'Profiles' {
        Write-Host 'Reviewing saved Wi-Fi networks. Passwords are never read here.'
        $names = @(ConvertFrom-WlanProfileList (Invoke-Netsh @('wlan', 'show', 'profiles')))
        $rows = New-Object 'System.Collections.Generic.List[object]'
        foreach ($n in $names) {
            $p = ConvertFrom-WlanProfile (Invoke-Netsh @('wlan', 'show', 'profile', ('name=' + $n)))
            $risk = Get-ProfileRisk $p.Auth $p.Cipher $p.AutoConnect
            $rows.Add([pscustomobject]@{ Network = $n; Status = $risk[0]; Security = ($p.Auth + ' / ' + $p.Cipher); AutoConnect = $(if ($p.AutoConnect) { 'Yes' } else { 'No' }); Note = $risk[1] })
        }
        $bad = @($rows | Where-Object { $_.Status -eq 'Attention' }).Count; $warn = @($rows | Where-Object { $_.Status -eq 'Warning' }).Count
        Save-Result 'Saved networks' ("{0} saved network(s): {1} need attention, {2} worth a look." -f $rows.Count, $bad, $warn) @('Network', 'Status', 'Security', 'AutoConnect', 'Note') ($rows | Sort-Object { if ($_.Status -eq 'Attention') { 0 } elseif ($_.Status -eq 'Warning') { 1 } else { 2 } })
    }
    'Speed' {
        Write-Host ('Internet speed test against {0} (about 25 MB down and 8 MB up, at most 40 seconds).' -f $script:SpeedDefaults.Host)
        $r = Invoke-SpeedTest -Progress { param($m) Write-Host $m }
        $fmt = { param($v, $u) if ($null -eq $v) { 'failed' } else { '{0} {1}' -f $v, $u } }
        $rows = @(
            [pscustomobject]@{ Test = 'Download'; Result = (& $fmt $r.DownMbps 'Mbps'); Detail = ('{0:N1} MB received' -f ($r.DownBytes / 1MB)) }
            [pscustomobject]@{ Test = 'Upload'; Result = (& $fmt $r.UpMbps 'Mbps'); Detail = ('{0:N1} MB sent' -f ($r.UpBytes / 1MB)) }
            [pscustomobject]@{ Test = 'Latency'; Result = (& $fmt $r.LatencyMs 'ms'); Detail = 'median of 5 small requests' }
        )
        $link = ''
        try { $b = Get-WifiBasicInfo; if ($b -and $b.RxMbps) { $link = (' Your Wi-Fi link speed is {0} Mbps; internet speed is also limited by your provider plan.' -f $b.RxMbps); $rows += [pscustomobject]@{ Test = 'Wi-Fi link speed'; Result = ('{0} Mbps' -f $b.RxMbps); Detail = 'between this PC and the router, not the internet' } } } catch {}
        foreach ($e in $r.Errors) { $rows += [pscustomobject]@{ Test = 'Problem'; Result = ''; Detail = $e } }
        $verdict = if ($null -eq $r.DownMbps -and $null -eq $r.UpMbps) { 'The speed test could not reach the test server. Check your internet connection (or a firewall or proxy).' }
                   else { ('Download {0}, upload {1}, latency {2}.{3}' -f (& $fmt $r.DownMbps 'Mbps'), (& $fmt $r.UpMbps 'Mbps'), (& $fmt $r.LatencyMs 'ms'), $link) }
        Save-Result 'Internet speed' $verdict @('Test', 'Result', 'Detail') $rows
    }    'Devices' {
        Write-Host 'Looking for devices on your own network (ping sweep of your local subnet only). No ports are scanned.'
        $cfg = @(Get-NetIPConfiguration -ErrorAction Stop | Where-Object { $_.IPv4DefaultGateway -and $_.IPv4Address }) | Select-Object -First 1
        if (-not $cfg) { Save-Result 'Devices on my network' 'No active network connection found.' @('Ip') @(); return }
        $my = $cfg.IPv4Address[0]
        $addrs = @(Get-SweepAddresses $my.IPAddress ([int]$my.PrefixLength))
        if (-not $addrs.Count) { Save-Result 'Devices on my network' 'This network type is not swept.' @('Ip') @(); return }
        $tasks = New-Object 'System.Collections.Generic.List[object]'
        foreach ($a in $addrs) { $p = New-Object Net.NetworkInformation.Ping; $tasks.Add(@{ Ip = $a; Task = $p.SendPingAsync($a, 500) }) }
        [void][Threading.Tasks.Task]::WaitAll(@($tasks | ForEach-Object { $_.Task }), 20000)
        $alive = @{}
        foreach ($t in $tasks) { if ($t.Task.IsCompleted -and -not $t.Task.IsFaulted -and $t.Task.Result.Status -eq 'Success') { $alive[$t.Ip] = $true } }
        $neigh = @{}
        foreach ($n in @(Get-NetNeighbor -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.State -in 'Reachable', 'Stale', 'Delay', 'Probe' -and $_.LinkLayerAddress -and $_.LinkLayerAddress -ne '00-00-00-00-00-00' -and $_.LinkLayerAddress -ne 'FF-FF-FF-FF-FF-FF' })) { $neigh[$n.IPAddress] = $n.LinkLayerAddress }
        $rows = New-Object 'System.Collections.Generic.List[object]'
        foreach ($a in $addrs) {
            if ($alive.ContainsKey($a) -or $neigh.ContainsKey($a)) {
                $name = ''; try { $name = [string](Resolve-DnsName $a -Type PTR -DnsOnly -QuickTimeout -ErrorAction Stop | Select-Object -First 1).NameHost } catch {}
                $role = if ($a -eq [string]$cfg.IPv4DefaultGateway.NextHop) { 'Router' } elseif ($a -eq $my.IPAddress) { 'This PC' } else { '' }
                $rows.Add([pscustomobject]@{ Ip = $a; Mac = $neigh[$a]; Name = $name; Role = $role; Replies = $(if ($alive.ContainsKey($a)) { 'Yes' } else { 'No (seen by ARP)' }) })
            }
        }
        Save-Result 'Devices on my network' ("{0} device(s) found on {1}/{2}. Devices that block pings may be missing." -f $rows.Count, $my.IPAddress, $my.PrefixLength) @('Ip', 'Mac', 'Name', 'Role', 'Replies') $rows.ToArray()
    }
}
} catch {
    if ($_.Exception.Message -eq "WLAN_LOCATION") {
        Save-Result "Wi-Fi" "Windows blocks Wi-Fi details until Location services are on. Click ""Location settings"" and turn on Location (and Let desktop apps access your location), then try again." @("Item") @()
    } else { throw }
}
