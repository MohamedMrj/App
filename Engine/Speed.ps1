#requires -Version 5.1
# Optional internet speed test. It is the only Wi-Fi feature that uses the internet beyond a ping:
# the dashboard asks first. Defaults to Cloudflare's public speed-test endpoints (anonymous, no account).
# ASCII-only on purpose.

$script:SpeedDefaults = @{
    Down    = 'https://speed.cloudflare.com/__down?bytes=25000000'
    Up      = 'https://speed.cloudflare.com/__up'
    Latency = 'https://speed.cloudflare.com/__down?bytes=0'
    Host    = 'speed.cloudflare.com'
}

function Get-SpeedMbps([double]$Bytes, [double]$Seconds) {
    if ($Seconds -le 0) { return 0.0 }
    [math]::Round($Bytes * 8 / $Seconds / 1e6, 1)
}

function New-SpeedRequest([string]$Url, [string]$Method, [int]$TimeoutMs) {
    $r = [Net.HttpWebRequest]::Create($Url)
    $r.Method = $Method; $r.Timeout = $TimeoutMs; $r.ReadWriteTimeout = $TimeoutMs
    $r.UserAgent = 'PCControlCenter-speedtest'; $r.KeepAlive = $false; $r.Proxy = [Net.WebRequest]::GetSystemWebProxy()
    $r
}

# Round-trip time of a tiny request, median of $Count tries (milliseconds), or $null on failure.
function Measure-SpeedLatency([string]$Url, [int]$Count = 5) {
    $t = New-Object 'System.Collections.Generic.List[double]'
    for ($i = 0; $i -lt $Count; $i++) {
        try {
            $sw = [Diagnostics.Stopwatch]::StartNew()
            $resp = (New-SpeedRequest $Url 'GET' 8000).GetResponse(); $resp.Close()
            $t.Add($sw.Elapsed.TotalMilliseconds)
        } catch { }
    }
    if (-not $t.Count) { return $null }
    $s = @($t.ToArray() | Sort-Object); [math]::Round($s[[int][math]::Floor(($s.Count - 1) / 2)], 1)
}

# Download until the body ends or $MaxSeconds pass. Timing starts when the headers arrive, so latency is not counted.
function Measure-SpeedDownload([string]$Url, [int]$MaxSeconds = 15) {
    $resp = (New-SpeedRequest $Url 'GET' 15000).GetResponse()
    try {
        $st = $resp.GetResponseStream(); $buf = New-Object byte[] 65536; $total = [long]0
        $sw = [Diagnostics.Stopwatch]::StartNew()
        while ($sw.Elapsed.TotalSeconds -lt $MaxSeconds) { $n = $st.Read($buf, 0, $buf.Length); if ($n -le 0) { break }; $total += $n }
        [pscustomobject]@{ Bytes = $total; Seconds = $sw.Elapsed.TotalSeconds; Mbps = (Get-SpeedMbps $total $sw.Elapsed.TotalSeconds) }
    } finally { $resp.Close() }
}

function Measure-SpeedUpload([string]$Url, [int]$Bytes) {
    $data = New-Object byte[] $Bytes
    (New-Object Random).NextBytes($data)
    $req = New-SpeedRequest $Url 'POST' 30000; $req.ContentType = 'application/octet-stream'; $req.ContentLength = $Bytes; $req.AllowWriteStreamBuffering = $false
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $rs = $req.GetRequestStream()
    try { $off = 0; while ($off -lt $Bytes) { $n = [math]::Min(65536, $Bytes - $off); $rs.Write($data, $off, $n); $off += $n } } finally { $rs.Close() }
    $resp = $req.GetResponse(); $resp.Close()
    [pscustomobject]@{ Bytes = $Bytes; Seconds = $sw.Elapsed.TotalSeconds; Mbps = (Get-SpeedMbps $Bytes $sw.Elapsed.TotalSeconds) }
}

# Runs the three phases; each phase fails on its own (Error filled) so a partial result is still shown.
function Invoke-SpeedTest([string]$DownUrl = $script:SpeedDefaults.Down, [string]$UpUrl = $script:SpeedDefaults.Up, [string]$LatencyUrl = $script:SpeedDefaults.Latency, [int]$UpBytes = 8000000, [int]$MaxSeconds = 15, [scriptblock]$Progress = $null) {
    $say = { param($m) if ($Progress) { & $Progress $m } }
    $o = [ordered]@{ LatencyMs = $null; DownMbps = $null; DownBytes = 0; UpMbps = $null; UpBytes = 0; Errors = @() }
    & $say 'Measuring latency...'
    $o.LatencyMs = Measure-SpeedLatency $LatencyUrl
    if ($null -eq $o.LatencyMs) { $o.Errors += 'Latency: server not reachable' }
    & $say 'Measuring download...'
    try { $d = Measure-SpeedDownload $DownUrl $MaxSeconds; $o.DownMbps = $d.Mbps; $o.DownBytes = $d.Bytes } catch { $o.Errors += 'Download: ' + $_.Exception.Message }
    & $say 'Measuring upload...'
    try { $u = Measure-SpeedUpload $UpUrl $UpBytes; $o.UpMbps = $u.Mbps; $o.UpBytes = $u.Bytes } catch { $o.Errors += 'Upload: ' + $_.Exception.Message }
    [pscustomobject]$o
}
