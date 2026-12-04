#requires -Version 5.1
# Wi-Fi and network analysis. Read-only: it reads netsh output, pings and DNS lookups.
# It never changes a setting, never scans ports and only looks at the PC's own subnet.
# netsh output is translated by Windows, so parsing accepts English and Swedish labels and
# falls back to the SHAPE of the value (a MAC address, a percentage, a number).
# ASCII-only on purpose (Swedish labels use regex escapes).

function Split-NetshLine([string]$Line) {
    $i = $Line.IndexOf(' : ')
    if ($i -lt 0) { $i = $Line.IndexOf(':'); if ($i -lt 0 -or $Line.Trim().EndsWith(':')) { return $null } ; $sep = 1 } else { $sep = 3 }
    $k = $Line.Substring(0, $i).Trim(); $v = $Line.Substring($i + $sep).Trim()
    if (-not $k) { return $null }
    [pscustomobject]@{ Key = $k; Value = $v }
}

function Get-WifiBand([string]$BandText, [int]$Channel) {
    if ($BandText -match '6') { return '6 GHz' }
    if ($BandText -match '5') { return '5 GHz' }
    if ($BandText -match '2[.,]4') { return '2.4 GHz' }
    if ($Channel -ge 1 -and $Channel -le 14) { return '2.4 GHz' }
    if ($Channel -ge 32) { return '5 GHz' }
    'Unknown'
}

# netsh wlan show interfaces  ->  one object per Wi-Fi interface.
function ConvertFrom-WlanInterfaces([string]$Text) {
    $out = New-Object 'System.Collections.Generic.List[object]'
    $cur = $null
    foreach ($line in ($Text -split "`r?`n")) {
        $kv = Split-NetshLine $line
        if (-not $kv) { continue }
        $k = $kv.Key; $v = $kv.Value
        if ($k -match '^(?i)(name|namn)$') { if ($cur) { $out.Add($cur) }; $cur = [ordered]@{ Name = $v; State = ''; Ssid = ''; Bssid = ''; Radio = ''; Auth = ''; Cipher = ''; Band = ''; Channel = 0; RxMbps = 0.0; TxMbps = 0.0; Signal = 0 }; continue }
        if (-not $cur) { continue }
        if ($k -match '^(?i)(state|tillst.nd)$') { $cur.State = $v }
        elseif ($k -match '^(?i)ssid$') { $cur.Ssid = $v }
        elseif ($k -match '^(?i)bssid$') { $cur.Bssid = $v }
        elseif ($k -match '(?i)(radio type|radiotyp)') { $cur.Radio = $v }
        elseif ($k -match '(?i)(authentication|autentisering)') { $cur.Auth = $v }
        elseif ($k -match '(?i)(cipher|chiffer|kryptering)') { $cur.Cipher = $v }
        elseif ($k -match '^(?i)band$') { $cur.Band = $v }
        elseif ($k -match '(?i)^(channel|kanal)$') { $n = 0; if ([int]::TryParse($v, [ref]$n)) { $cur.Channel = $n } }
        elseif ($k -match '(?i)(receive rate|mottagningshastighet)') { $cur.RxMbps = [double]::Parse(($v -replace ',', '.'), [Globalization.CultureInfo]::InvariantCulture) }
        elseif ($k -match '(?i)(transmit rate|.verf.ringshastighet|s.ndningshastighet)') { $cur.TxMbps = [double]::Parse(($v -replace ',', '.'), [Globalization.CultureInfo]::InvariantCulture) }
        elseif ($k -match '(?i)^signal') { $n = 0; if ([int]::TryParse(($v -replace '[^0-9]', ''), [ref]$n)) { $cur.Signal = $n } }
    }
    if ($cur) { $out.Add($cur) }
    foreach ($o in $out) { $o.Band = Get-WifiBand $o.Band $o.Channel }
    @($out | ForEach-Object { [pscustomobject]$_ })
}

# netsh wlan show networks mode=bssid  ->  one object per access point (BSSID).
function ConvertFrom-WlanNetworks([string]$Text) {
    $out = New-Object 'System.Collections.Generic.List[object]'
    $ssid = ''; $auth = ''; $enc = ''; $ap = $null
    $flush = { if ($ap) { $ap.Band = Get-WifiBand $ap.BandText $ap.Channel; $out.Add([pscustomobject]@{ Ssid = $ap.Ssid; Auth = $ap.Auth; Encryption = $ap.Encryption; Bssid = $ap.Bssid; Signal = $ap.Signal; Radio = $ap.Radio; Band = $ap.Band; Channel = $ap.Channel }) } }
    foreach ($line in ($Text -split "`r?`n")) {
        $kv = Split-NetshLine $line
        if (-not $kv) { continue }
        $k = $kv.Key; $v = $kv.Value
        if ($k -match '^(?i)SSID\s+\d+$') { & $flush; $ap = $null; $ssid = $v; $auth = ''; $enc = ''; continue }
        if ($k -match '^(?i)BSSID\s+\d+$') { & $flush; $ap = @{ Ssid = $ssid; Auth = $auth; Encryption = $enc; Bssid = $v; Signal = 0; Radio = ''; BandText = ''; Channel = 0; Band = '' }; continue }
        if (-not $ap) {
            if ($k -match '(?i)(authentication|autentisering)') { $auth = $v }
            elseif ($k -match '(?i)(encryption|kryptering|chiffer)') { $enc = $v }
            continue
        }
        if ($v -match '^\d{1,3}\s*%$') { $ap.Signal = [int]($v -replace '[^0-9]', ''); continue }
        if ($k -match '(?i)(radio type|radiotyp)') { $ap.Radio = $v }
        elseif ($k -match '^(?i)band$') { $ap.BandText = $v }
        elseif ($k -match '(?i)^(channel|kanal)$') { $n = 0; if ([int]::TryParse($v, [ref]$n)) { $ap.Channel = $n } }
    }
    & $flush
    $out.ToArray()
}

# Congestion per band/channel and a recommended channel for 2.4 GHz (1/6/11) and 5 GHz.
# 2.4 GHz channels overlap (20 MHz wide, 5 apart), so neighbours count with decreasing weight.
function Get-ChannelScore($Aps, [string]$Band, [int]$Channel) {
    $s = 0.0
    foreach ($a in @($Aps | Where-Object { $_.Band -eq $Band })) {
        $d = [math]::Abs($a.Channel - $Channel)
        $w = if ($Band -eq '2.4 GHz') { [math]::Max(0.0, 1.0 - $d / 5.0) } else { if ($d -eq 0) { 1.0 } else { 0.0 } }
        $s += $w * [math]::Max(1, $a.Signal)
    }
    [math]::Round($s, 1)
}

function Get-ChannelAdvice($Aps) {
    $rows = New-Object 'System.Collections.Generic.List[object]'
    $cand = @{ '2.4 GHz' = @(1, 6, 11); '5 GHz' = @(36, 40, 44, 48, 149, 153, 157, 161, 165) }
    foreach ($band in @('2.4 GHz', '5 GHz', '6 GHz')) {
        $inBand = @($Aps | Where-Object { $_.Band -eq $band })
        if (-not $inBand.Count) { continue }
        $chs = @($inBand | ForEach-Object { $_.Channel } | Sort-Object -Unique)
        foreach ($ch in $chs) {
            $n = @($inBand | Where-Object { $_.Channel -eq $ch }).Count
            $rows.Add([pscustomobject]@{ Band = $band; Channel = $ch; Networks = $n; Load = (Get-ChannelScore $Aps $band $ch) })
        }
    }
    $best = @{}
    foreach ($band in $cand.Keys) {
        if (-not @($Aps | Where-Object { $_.Band -eq $band }).Count) { continue }
        $pick = $cand[$band] | Sort-Object { Get-ChannelScore $Aps $band $_ } | Select-Object -First 1
        $best[$band] = [pscustomobject]@{ Channel = $pick; Load = (Get-ChannelScore $Aps $band $pick) }
    }
    [pscustomobject]@{ Rows = @($rows | Sort-Object Band, Channel); Best = $best }
}

# One plain sentence about the current connection.
function Get-WifiVerdict($Iface, $Advice) {
    if (-not $Iface -or $Iface.State -notmatch '(?i)(connected|ansluten)' -or $Iface.State -match '(?i)(disconnected|fr.nkopplad)') { return 'Not connected to Wi-Fi.' }
    $parts = New-Object 'System.Collections.Generic.List[string]'
    if ($Iface.Signal -lt 40) { $parts.Add("Weak signal ($($Iface.Signal)%): move closer to the router or remove obstacles.") }
    elseif ($Iface.Signal -lt 65) { $parts.Add("Fair signal ($($Iface.Signal)%).") }
    else { $parts.Add("Good signal ($($Iface.Signal)%).") }
    if ($Iface.Band -eq '2.4 GHz') { $parts.Add('You are on 2.4 GHz (longer range, slower, more crowded); use 5 GHz if the router offers it nearby.') }
    if ($Iface.Auth -match '(?i)(^open$|.ppen)') { $parts.Add('This network is open (no password): others can read your traffic.') }
    elseif ($Iface.Auth -match '(?i)wep') { $parts.Add('This network uses WEP, which is broken: switch the router to WPA2 or WPA3.') }
    if ($Advice -and $Advice.Best.ContainsKey($Iface.Band)) {
        $b = $Advice.Best[$Iface.Band]
        $mine = Get-ChannelScore $script:LastScanAps $Iface.Band $Iface.Channel
        if ($Iface.Channel -ne $b.Channel -and $mine -gt ($b.Load + 40)) { $parts.Add("Channel $($Iface.Channel) is crowded; channel $($b.Channel) is quieter (change it in the router's settings).") }
    }
    $parts -join ' '
}

# netsh wlan show profiles -> profile names.
function ConvertFrom-WlanProfileList([string]$Text) {
    $n = New-Object 'System.Collections.Generic.List[string]'
    foreach ($line in ($Text -split "`r?`n")) {
        $m = [regex]::Match($line, '(?i)profil\w*\s*:\s*(.+?)\s*$')
        if ($m.Success -and $m.Groups[1].Value) { $n.Add($m.Groups[1].Value) }
    }
    $n.ToArray()
}

# netsh wlan show profile name=X -> security facts for the audit.
function ConvertFrom-WlanProfile([string]$Text) {
    $auth = ''; $cipher = ''; $auto = $false
    foreach ($line in ($Text -split "`r?`n")) {
        $kv = Split-NetshLine $line
        if (-not $kv) { continue }
        if ($kv.Key -match '(?i)(^authentication|^autentisering)' -and -not $auth) { $auth = $kv.Value }
        elseif ($kv.Key -match '(?i)(^cipher|^chiffer|^kryptering)' -and -not $cipher) { $cipher = $kv.Value }
        elseif ($kv.Key -match '(?i)(connection mode|anslutningsl.ge)') { $auto = ($kv.Value -match '(?i)(auto|automatiskt)') }
    }
    [pscustomobject]@{ Auth = $auth; Cipher = $cipher; AutoConnect = $auto }
}

function Get-ProfileRisk([string]$Auth, [string]$Cipher, [bool]$Auto) {
    if ($Auth -match '(?i)(^open$|^.ppen)') { if ($Auto) { return @('Attention', 'Open network, connects automatically: anyone nearby can see unencrypted traffic.') } else { return @('Warning', 'Open network (no password).') } }
    if ($Auth -match '(?i)wep' -or $Cipher -match '(?i)wep') { return @('Attention', 'WEP is broken and can be cracked in minutes.') }
    if ($Auth -match '(?i)(wpa-personal|^wpa$|wpa-enterprise)' -and $Auth -notmatch '(?i)wpa2|wpa3') { return @('Warning', 'Old WPA. Prefer WPA2 or WPA3.') }
    if ($Cipher -match '(?i)tkip') { return @('Warning', 'TKIP encryption is outdated. Prefer AES (CCMP).') }
    @('OK', 'Reasonable security.')
}

# Latency statistics from a list of round-trip times (null = lost).
function Get-PingStats($Times) {
    $t = @($Times)
    $ok = @($t | Where-Object { $null -ne $_ } | ForEach-Object { [double]$_ })
    $lost = $t.Count - $ok.Count
    $avg = 0.0; $jit = 0.0; $max = 0.0
    if ($ok.Count) {
        $avg = ($ok | Measure-Object -Average).Average; $max = ($ok | Measure-Object -Maximum).Maximum
        if ($ok.Count -gt 1) { $d = 0.0; for ($i = 1; $i -lt $ok.Count; $i++) { $d += [math]::Abs($ok[$i] - $ok[$i - 1]) }; $jit = $d / ($ok.Count - 1) }
    }
    [pscustomobject]@{ Sent = $t.Count; Lost = $lost; LossPct = $(if ($t.Count) { [math]::Round(100.0 * $lost / $t.Count, 1) } else { 0 }); AvgMs = [math]::Round($avg, 1); MaxMs = [math]::Round($max, 1); JitterMs = [math]::Round($jit, 1) }
}

function Get-QualityStatus($Stats) {
    if ($Stats.Sent -eq 0 -or $Stats.Lost -eq $Stats.Sent) { return 'Attention' }
    if ($Stats.LossPct -ge 5 -or $Stats.AvgMs -ge 150) { return 'Attention' }
    if ($Stats.LossPct -ge 1 -or $Stats.AvgMs -ge 60 -or $Stats.JitterMs -ge 30) { return 'Warning' }
    'OK'
}

# Hosts of the PC's own subnet to sweep. Never more than a /24 (254 hosts), never anything else.
function Get-SweepAddresses([string]$Ip, [int]$Prefix) {
    $b = ([Net.IPAddress]::Parse($Ip)).GetAddressBytes()
    if ($b[0] -eq 127 -or ($b[0] -eq 169 -and $b[1] -eq 254)) { return @() }
    $p = [math]::Max($Prefix, 24)
    if ($p -ge 31) { return @() }
    $ipInt = [uint32]($b[0] * 16777216 + $b[1] * 65536 + $b[2] * 256 + $b[3])
    $mask = [uint32]([math]::Pow(2, 32) - [math]::Pow(2, 32 - $p))
    $net = [uint32]($ipInt -band $mask); $count = [int][math]::Pow(2, 32 - $p) - 2
    for ($i = 1; $i -le $count; $i++) {
        $n = [uint32]($net + $i)
        '{0}.{1}.{2}.{3}' -f [math]::Floor($n / 16777216), ([math]::Floor($n / 65536) % 256), ([math]::Floor($n / 256) % 256), ($n % 256)
    }
}

# Windows 11 refuses WLAN queries without the Location permission (or without elevation): say so plainly.
function Test-WlanBlocked([string]$Text) { $Text -match "ms-settings:privacy-location" -or $Text -match "requires elevation" }
function Invoke-Netsh([string[]]$Arguments) {
    $o = (& netsh.exe @Arguments 2>&1 | Out-String)
    if (Test-WlanBlocked $o) { throw "WLAN_LOCATION" }
    $o
}

function Get-WifiHistoryPath { Join-Path $env:LOCALAPPDATA 'SystemManagement\Logs\Network\WifiHistory.csv' }

function Add-WifiHistory($Iface, $Quality) {
    $p = Get-WifiHistoryPath; $d = Split-Path -Parent $p
    if (-not (Test-Path -LiteralPath $d)) { [void](New-Item -ItemType Directory -Path $d -Force) }
    if (-not (Test-Path -LiteralPath $p)) { Set-Content -LiteralPath $p -Value 'Time,Ssid,Band,Channel,SignalPct,AvgMs,LossPct' -Encoding UTF8 }
    $row = '{0},"{1}",{2},{3},{4},{5},{6}' -f (Get-Date).ToString('s'), ($Iface.Ssid -replace '"', ''), $Iface.Band, $Iface.Channel, $Iface.Signal, $Quality.AvgMs, $Quality.LossPct
    Add-Content -LiteralPath $p -Value $row -Encoding UTF8
}

# Live signal monitor: keep the newest $Max samples (oldest dropped). Sample = @{X=[datetime]; Y=[double]}.
function Add-SignalSample($List, $Sample, [int]$Max = 90) {
    $List.Add($Sample)
    while ($List.Count -gt $Max) { $List.RemoveAt(0) }
}

# ---- Basic Wi-Fi facts that Windows gives WITHOUT the Location permission ---------------------------
# The WLAN API refuses the network name, BSSID and security without Location, but still gives the link
# state, channel and signal strength (RSSI). The live graph and "Current connection" use this.
function Initialize-WlanNative {
    if ('PccWlan' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class PccWlan {
    [DllImport("wlanapi.dll")] static extern int WlanOpenHandle(uint v, IntPtr r, out uint neg, out IntPtr h);
    [DllImport("wlanapi.dll")] static extern int WlanEnumInterfaces(IntPtr h, IntPtr r, out IntPtr list);
    [DllImport("wlanapi.dll")] static extern int WlanQueryInterface(IntPtr h, ref Guid g, int op, IntPtr r, out int size, out IntPtr data, IntPtr type);
    [DllImport("wlanapi.dll")] static extern void WlanFreeMemory(IntPtr p);
    [DllImport("wlanapi.dll")] static extern int WlanCloseHandle(IntPtr h, IntPtr r);
    // Returns { adapterCount, state, channel, rssi, channelOk, rssiOk } for the first Wi-Fi interface, or null on API failure.
    public static int[] Read() {
        uint neg; IntPtr h;
        if (WlanOpenHandle(2, IntPtr.Zero, out neg, out h) != 0) return null;
        try {
            IntPtr list;
            if (WlanEnumInterfaces(h, IntPtr.Zero, out list) != 0) return null;
            try {
                int count = Marshal.ReadInt32(list);
                if (count < 1) return new int[] { 0, 0, 0, 0, 0, 0 };
                byte[] gb = new byte[16];
                Marshal.Copy(IntPtr.Add(list, 8), gb, 0, 16);
                Guid g = new Guid(gb);
                int state = Marshal.ReadInt32(IntPtr.Add(list, 8 + 16 + 512));
                int channel = 0, rssi = 0, size; IntPtr data; int chOk = 0, rsOk = 0;
                if (WlanQueryInterface(h, ref g, 8, IntPtr.Zero, out size, out data, IntPtr.Zero) == 0) { channel = Marshal.ReadInt32(data); chOk = 1; WlanFreeMemory(data); }
                if (WlanQueryInterface(h, ref g, 0x10000102, IntPtr.Zero, out size, out data, IntPtr.Zero) == 0) { rssi = Marshal.ReadInt32(data); rsOk = 1; WlanFreeMemory(data); }
                return new int[] { count, state, channel, rssi, chOk, rsOk };
            } finally { WlanFreeMemory(list); }
        } finally { WlanCloseHandle(h, IntPtr.Zero); }
    }
}
'@
}

# Windows' own approximation: quality 0-100 from RSSI in dBm (-100 = 0, -50 = 100).
function ConvertTo-SignalQuality([int]$Rssi) { [int][math]::Max(0, [math]::Min(100, 2 * ($Rssi + 100))) }

# Same shape as ConvertFrom-WlanInterfaces (plus RssiDbm and Limited). $null when there is no Wi-Fi adapter.
function Get-WifiBasicInfo {
    Initialize-WlanNative
    $r = [PccWlan]::Read()
    if ($null -eq $r) { throw 'The Windows Wi-Fi service (WLAN AutoConfig) did not answer.' }
    if ($r[0] -lt 1) { return $null }
    $up = ($r[1] -eq 1)
    $name = ''; $ssid = ''; $rx = 0.0; $tx = 0.0
    try {
        $ad = @(Get-NetAdapter -Physical -ErrorAction Stop | Where-Object { $_.PhysicalMediaType -like '*802.11*' }) | Select-Object -First 1
        if ($ad) {
            $name = $ad.Name
            if ($ad.ReceiveLinkSpeed) { $rx = [math]::Round([double]$ad.ReceiveLinkSpeed / 1e6, 1) }
            if ($ad.TransmitLinkSpeed) { $tx = [math]::Round([double]$ad.TransmitLinkSpeed / 1e6, 1) }
            if ($up) { try { $ssid = [string](Get-NetConnectionProfile -InterfaceAlias $ad.Name -ErrorAction Stop | Select-Object -First 1).Name } catch {} }
        }
    } catch {}
    $ch = $(if ($r[4] -eq 1) { $r[2] } else { 0 })
    [pscustomobject]@{
        Name = $name; State = $(if ($up) { 'connected' } else { 'disconnected' }); Ssid = $(if ($up) { $ssid } else { '' }); Bssid = ''; Radio = ''; Auth = ''; Cipher = ''
        Band = (Get-WifiBand '' $ch); Channel = $ch; RxMbps = $rx; TxMbps = $tx
        Signal = $(if ($up -and $r[5] -eq 1) { ConvertTo-SignalQuality $r[3] } else { 0 })
        RssiDbm = $(if ($up -and $r[5] -eq 1) { $r[3] } else { $null }); Limited = $true
    }
}
