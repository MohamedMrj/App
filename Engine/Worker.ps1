# Background worker helpers (Windows PowerShell 5.1). Dot-sourced by the
# dashboard and the tests. Extracted unchanged in behaviour from v1.2.0:
#  - progress/information streams are suppressed or merged, so stderr does
#    not fill with CLIXML progress records (fixed bug #2);
#  - an explicit completion marker is written only after the operation
#    returns or throws (fixed bugs #3/#4), independent of Process.ExitCode.

function ConvertTo-PSLiteral([string]$s) { "'" + $s.Replace("'","''") + "'" }

# Wrap $Command so that the worker writes 0 (success) or 1 (failure) to
# $CompletionPath. The token __TASK_FOLDER__ in $Command is replaced with the
# quoted task folder so engines can store structured results there.
function New-WorkerScript([string]$Command,[string]$CompletionPath,[string]$TaskFolder) {
    # The worker's hidden console is 120 columns wide, and PowerShell hard-wraps every longer line it
    # writes to the redirected Output.txt (tables then break apart). A 512-column buffer keeps lines
    # whole; default formatting stays compact (measured). The code page Output.txt is written in is
    # recorded so the dashboard can decode it (see Get-TaskOutputEncoding).
    $prefix = @'
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$workerCode = 1
try { $pccRaw = $Host.UI.RawUI; if ($pccRaw.BufferSize.Width -lt 512) { $pccRaw.BufferSize = New-Object System.Management.Automation.Host.Size(512, $pccRaw.BufferSize.Height) } } catch { }
try { [IO.File]::WriteAllText(__CODEPAGE_PATH__, [string][Console]::OutputEncoding.CodePage) } catch { }
try {
    & {
'@
    $suffix = @'
    } 6>&1
    $workerCode = 0
} catch {
    [Console]::Error.WriteLine($_.ToString())
    [Console]::Error.WriteLine($_.ScriptStackTrace)
} finally {
    [IO.File]::WriteAllText(__COMPLETION_PATH__, [string]$workerCode)
}
exit $workerCode
'@
    $suffix = $suffix.Replace('__COMPLETION_PATH__', (ConvertTo-PSLiteral $CompletionPath))
    $prefix = $prefix.Replace('__CODEPAGE_PATH__', (ConvertTo-PSLiteral (Join-Path (Split-Path -Parent $CompletionPath) 'OutputCodePage.txt')))
    if ($TaskFolder) { $Command = $Command.Replace('__TASK_FOLDER__', (ConvertTo-PSLiteral $TaskFolder)) }
    $prefix + "`r`n" + $Command + "`r`n" + $suffix
}

function Start-WorkerProcess([string]$Command,[string]$Folder) {
    $out = Join-Path $Folder 'Output.txt'; $err = Join-Path $Folder 'Errors.txt'
    $completion = Join-Path $Folder 'WorkerExitCode.txt'
    $script = New-WorkerScript $Command $completion $Folder
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($script))
    $exe = Join-Path $PSHOME 'powershell.exe'
    $proc = Start-Process -FilePath $exe -ArgumentList @('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-EncodedCommand',$encoded) -RedirectStandardOutput $out -RedirectStandardError $err -WindowStyle Hidden -PassThru
    # Retain the process handle where available to improve ExitCode reliability.
    try { $null = $proc.Handle } catch { }
    [pscustomobject]@{ Process=$proc; Output=$out; Error=$err; Folder=$Folder; Completion=$completion }
}

# Output.txt and Errors.txt are written in the worker console's code page (the OEM code page, for
# example 850 on a Swedish or UK English PC). Get-Content reads them as ANSI, which turns the
# non-breaking space in "31 862 MB" into a y with diaeresis and garbles Swedish letters.
# The worker records its code page next to the output; older task folders fall back to the OEM code page.
function Get-TaskOutputEncoding([string]$path) {
    $cp = 0
    try {
        $f = Join-Path (Split-Path -Parent $path) 'OutputCodePage.txt'
        if (Test-Path -LiteralPath $f) { [void][int]::TryParse(([IO.File]::ReadAllText($f)).Trim(), [ref]$cp) }
    } catch { }
    if ($cp -le 0) { try { $cp = [int](Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Nls\CodePage' -Name OEMCP -ErrorAction Stop).OEMCP } catch { } }
    try { if ($cp -gt 0) { return [Text.Encoding]::GetEncoding($cp) } } catch { }
    [Text.Encoding]::Default
}

# Read a task text file while the worker may still be writing it. At most the last $MaxBytes are read
# (the first, possibly partial, line is then dropped). A byte-order mark wins over the recorded code page.
function Read-TaskText([string]$path, [long]$MaxBytes = 8MB) {
    if (-not $path -or -not (Test-Path -LiteralPath $path)) { return '' }
    $fs = New-Object IO.FileStream($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
    try {
        $cut = $false
        if ($fs.Length -gt $MaxBytes) { [void]$fs.Seek(-$MaxBytes, [IO.SeekOrigin]::End); $cut = $true }
        $sr = New-Object IO.StreamReader($fs, (Get-TaskOutputEncoding $path), $true)
        $text = $sr.ReadToEnd()
    } finally { $fs.Dispose() }
    if ($cut) { $nl = $text.IndexOf("`n"); if ($nl -ge 0) { $text = $text.Substring($nl + 1) } }
    $text
}

# The task's output as text: the last $Tail lines (live view), or every line with -Tail 0 (final result).
function Read-TaskLog([string]$path,[int]$Tail=220) {
    try {
        $text = Read-TaskText $path $(if ($Tail -gt 0) { 1MB } else { 8MB })
        if (-not $text) { return '' }
        $lines = [string[]]($text -split "`r?`n")
        $count = $lines.Length
        if ($count -and $lines[$count - 1] -eq '') { $count-- }
        $start = $(if ($Tail -gt 0 -and $count -gt $Tail) { $count - $Tail } else { 0 })
        if ($count -le $start) { return '' }
        [string]::Join("`r`n", $lines, $start, $count - $start)
    } catch { '' }
}

# Never discard non-routine or unparseable stderr. Raw logs remain unchanged.
# Returns '' only when stderr is empty or consists solely of progress /
# information CLIXML records.
# Turn PowerShell CLIXML (what a worker writes to stderr) into readable lines.
function ConvertFrom-ClixmlText([string]$Raw) {
    if ([string]::IsNullOrWhiteSpace($Raw)) { return '' }
    if ($Raw -notmatch '^\s*#< CLIXML') { return $Raw }
    $xmlText = $Raw -replace '^\s*#< CLIXML\s*', ''
    try {
        $doc = New-Object System.Xml.XmlDocument; $doc.XmlResolver = $null; $doc.LoadXml($xmlText)
        if ($doc.DocumentType -or $doc.DocumentElement.LocalName -ne 'Objs') { return $Raw }
        $lines = foreach ($n in $doc.DocumentElement.ChildNodes) {
            if ($n.NodeType -ne [System.Xml.XmlNodeType]::Element -or $n.LocalName -ne 'S') { continue }
            $kind = $n.GetAttribute('S')
            if ($kind -in 'progress', 'information') { continue }
            $text = [regex]::Replace($n.InnerText, '_x([0-9A-Fa-f]{4})_', { param($m) [string][char][Convert]::ToInt32($m.Groups[1].Value, 16) }).Trim()
            if (-not $text) { continue }
            $label = switch ($kind) { 'warning' { 'Warning: ' } 'Error' { 'Error: ' } 'verbose' { '' } default { '' } }
            $label + $text
        }
        (@($lines) -join "`r`n")
    } catch { $Raw }
}

function Read-TaskErrors([string]$path) {
    if (-not $path -or -not (Test-Path -LiteralPath $path)) { return '' }
    try {
        $raw = Read-TaskText $path
        if ([string]::IsNullOrWhiteSpace($raw)) { return '' }
        if ($raw -match '^#< CLIXML\s*') {
            $xmlText = $raw -replace '^#< CLIXML\s*',''
            try {
                $doc = New-Object System.Xml.XmlDocument
                $doc.XmlResolver = $null
                $doc.LoadXml($xmlText)
                if ($doc.DocumentType -or $doc.DocumentElement.LocalName -ne 'Objs') { return $raw }
                $records = @($doc.DocumentElement.ChildNodes | Where-Object { $_.NodeType -eq [System.Xml.XmlNodeType]::Element })
                $other = @($records | Where-Object { $_.GetAttribute('S') -notin @('progress','information') })
                if ($records.Count -gt 0 -and $other.Count -eq 0) { return '' }
                return (ConvertFrom-ClixmlText $raw)
            } catch { }
        }
        return $raw
    } catch { return '' }
}

# Decide the outcome of a finished worker. Outcome is one of:
# Succeeded, Failed, Cancelled, Unverified. Success requires the explicit
# completion marker 0 and no non-zero process exit code.
function Get-WorkerOutcome($ExitCode,[string]$CompletionPath,[bool]$Cancelled=$false) {
    $worker = $null
    if ($CompletionPath -and (Test-Path -LiteralPath $CompletionPath)) {
        try {
            $raw = (Get-Content -LiteralPath $CompletionPath -Raw -ErrorAction Stop).Trim()
            if ($raw -match '^[01]$') { $worker = [int]$raw }
        } catch { }
    }
    $outcome = if ($Cancelled) { 'Cancelled' }
        elseif (($null -ne $ExitCode -and $ExitCode -ne 0) -or $worker -eq 1) { 'Failed' }
        elseif ($worker -eq 0) { 'Succeeded' }
        else { 'Unverified' }
    [pscustomobject]@{ Outcome=$outcome; ExitCode=$ExitCode; WorkerResult=$worker }
}

# Stop the worker and every child process it started (winget, git, uv ...).
function Stop-WorkerTree([System.Diagnostics.Process]$Process) {
    if ($null -eq $Process -or $Process.HasExited) { return }
    $taskkill = Join-Path $env:SystemRoot 'System32\taskkill.exe'
    & $taskkill /PID $Process.Id /T /F 2>&1 | Out-Null
    try { [void]$Process.WaitForExit(10000) } catch { }
}
