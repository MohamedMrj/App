#requires -Version 5.1
# Leftover detector. REPORT ONLY: this file contains no delete code, by design.
# It looks at the top-level folders of Program Files, AppData and ProgramData and lists the ones
# that no installed program accounts for, with the evidence and a confidence level:
#   High   - the folder name matches a program that an earlier inventory saw and that is gone now
#   Medium - no installed program matches, the folder is at least 5 MB and untouched for 180+ days
# Everything else is left out. A candidate is a question for the owner, never a verdict.
# ASCII-only on purpose.

# Folders that belong to Windows, drivers or hardware vendors: never reported.
function Get-LeftoverProtectedNames {
    @('microsoft', 'windows', 'windowsapps', 'modifiablewindowsapps', 'packages', 'temp', 'programs', 'publishers', 'commonfiles',
      'internetexplorer', 'windowsdefender', 'windowsmail', 'windowsmediaplayer', 'windowsnt', 'windowspowershell', 'windowssidebar',
      'windowsphotoviewer', 'microsoftedge', 'msbuild', 'referenceassemblies', 'dotnet', 'uninstallinformation', 'package cache',
      'packagecache', 'connecteddevicesplatform', 'd3dscache', 'history', 'nvidia', 'nvidiacorporation', 'intel', 'amd', 'realtek',
      'dell', 'hp', 'lenovo', 'asus', 'application data', 'applicationdata', 'desktop', 'documents', 'favorites', 'templates', 'usoprivate',
      'usoshared', 'systemmanagement', 'ssh', 'regid', 'softwaredistribution', 'oracle', 'vmware', 'virtualbox')
}

function ConvertTo-NameKey([string]$Name) {
    $k = ([string]$Name).ToLowerInvariant() -replace '[^a-z0-9]', ''
    $k
}

# Programs that are installed now, with the extra evidence needed to recognise their folders.
function Get-InstalledEvidence {
    $keys = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*')
    foreach ($key in $keys) {
        foreach ($e in @(Get-ItemProperty -Path $key -ErrorAction SilentlyContinue)) {
            $p = $e.PSObject.Properties
            if (-not ($p['DisplayName'] -and $e.DisplayName)) { continue }
            $paths = @()
            foreach ($f in 'InstallLocation', 'DisplayIcon', 'UninstallString') { if ($p[$f] -and $e.$f) { $paths += [string]$e.$f } }
            [pscustomobject]@{ Name = [string]$e.DisplayName; Publisher = $(if ($p['Publisher']) { [string]$e.Publisher } else { '' }); Paths = $paths }
        }
    }
    try {
        foreach ($a in @(Get-AppxPackage -ErrorAction Stop)) { [pscustomobject]@{ Name = [string]$a.Name; Publisher = ''; Paths = @([string]$a.InstallLocation) } }
    } catch { }
}

# Names of programs seen in earlier inventories (storage-check snapshots and the initial inventory).
function Get-PreviousAppNames([string]$ManagementRoot) {
    $names = New-Object Collections.Generic.HashSet[string]
    $files = New-Object Collections.Generic.List[string]
    $init = Join-Path $ManagementRoot 'Inventory\Initial-Applications.json'
    if (Test-Path -LiteralPath $init) { $files.Add($init) }
    $audits = Join-Path $ManagementRoot 'Logs\Audits'
    if (Test-Path -LiteralPath $audits) {
        foreach ($d in @(Get-ChildItem -LiteralPath $audits -Directory -ErrorAction SilentlyContinue)) {
            $f = Join-Path $d.FullName 'Apps.json'
            if (Test-Path -LiteralPath $f) { $files.Add($f) }
        }
    }
    foreach ($f in $files) {
        try {
            $data = ConvertFrom-Json -InputObject (Get-Content -LiteralPath $f -Raw)
            foreach ($row in @($data)) { foreach ($r in @($row)) { if ($r -and $r.PSObject.Properties['Name'] -and $r.Name) { [void]$names.Add([string]$r.Name) } } }
        } catch { }
    }
    @($names)
}

# Pure (unit-tested): is this folder accounted for by something installed right now?
function Test-FolderInstalled([string]$FolderName, [string]$FolderPath, $Installed) {
    $fk = ConvertTo-NameKey $FolderName
    if ($fk.Length -lt 3) { return $true }   # too short to judge: never report
    $prefix = $FolderPath.TrimEnd([char]92) + [char]92
    foreach ($a in @($Installed)) {
        $nk = ConvertTo-NameKey $a.Name; $pk = ConvertTo-NameKey $a.Publisher
        if ($nk -and ($nk.Contains($fk) -or ($nk.Length -ge 4 -and $fk.Contains($nk)))) { return $true }
        if ($pk -and $pk.Length -ge 4 -and ($pk -eq $fk -or $fk.Contains($pk) -or $pk.Contains($fk))) { return $true }
        foreach ($p in @($a.Paths)) {
            if ($p -and ($p.IndexOf($prefix, [StringComparison]::OrdinalIgnoreCase) -ge 0)) { return $true }
        }
    }
    $false
}

# Pure (unit-tested): does the folder name match a program seen earlier that is not installed now?
function Get-PreviousMatch([string]$FolderName, $PreviousNames, $Installed) {
    $fk = ConvertTo-NameKey $FolderName
    if ($fk.Length -lt 4) { return '' }
    foreach ($n in @($PreviousNames)) {
        $nk = ConvertTo-NameKey $n
        if ($nk.Length -ge 4 -and ($nk -eq $fk -or $nk.Contains($fk) -or $fk.Contains($nk))) { return [string]$n }
    }
    ''
}

# Size and newest write time of a folder tree. Links are not entered.
function Measure-LeftoverFolder([string]$Path, [int]$MaxEntries = 300000) {
    $r = [pscustomobject]@{ Bytes = [long]0; Newest = [datetime]::MinValue; Partial = $false }
    $stack = New-Object Collections.Generic.Stack[string]; $stack.Push($Path); $seen = 0
    while ($stack.Count -gt 0) {
        $dir = $stack.Pop()
        try { $entries = (New-Object IO.DirectoryInfo $dir).GetFileSystemInfos() } catch { $r.Partial = $true; continue }
        foreach ($e in $entries) {
            $seen++; if ($seen -gt $MaxEntries) { $r.Partial = $true; return $r }
            if (($e.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
            if ($e.LastWriteTime -gt $r.Newest) { $r.Newest = $e.LastWriteTime }
            if (($e.Attributes -band [IO.FileAttributes]::Directory) -ne 0) { $stack.Push($e.FullName) } else { $r.Bytes += ([IO.FileInfo]$e).Length }
        }
    }
    $r
}

function Get-LeftoverRoots {
    $list = @(
        @{ Path = $env:ProgramFiles; Kind = 'Program Files' }, @{ Path = ${env:ProgramFiles(x86)}; Kind = 'Program Files' },
        @{ Path = $env:LOCALAPPDATA; Kind = 'AppData (Local)' }, @{ Path = $env:APPDATA; Kind = 'AppData (Roaming)' }, @{ Path = $env:ProgramData; Kind = 'ProgramData' })
    foreach ($r in $list) { if ($r.Path -and [IO.Directory]::Exists($r.Path)) { [pscustomobject]@{ Path = [string]$r.Path; Kind = [string]$r.Kind } } }
}

# Report-only scan. Inputs are injectable so tests need no real registry or AppData.
function Find-LeftoverCandidates {
    param($Roots = (Get-LeftoverRoots), $Installed = @(Get-InstalledEvidence), $PreviousNames = @(), [datetime]$Now = (Get-Date),
          [long]$MinBytes = 5MB, [int]$MinIdleDays = 180, [scriptblock]$Progress)
    $protected = @(Get-LeftoverProtectedNames | ForEach-Object { ConvertTo-NameKey $_ })
    foreach ($root in @($Roots)) {
        $dirs = @(try { (New-Object IO.DirectoryInfo $root.Path).GetDirectories() } catch { @() })
        foreach ($d in $dirs) {
            if (($d.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
            if ($d.Name.StartsWith('.') -or $d.Name.StartsWith('$')) { continue }
            $key = ConvertTo-NameKey $d.Name
            if ($protected -contains $key) { continue }
            if (Test-FolderInstalled $d.Name $d.FullName $Installed) { continue }
            if ($Progress) { & $Progress "Checking $($d.FullName)" }
            $prev = Get-PreviousMatch $d.Name $PreviousNames $Installed
            $m = Measure-LeftoverFolder $d.FullName
            $idle = if ($m.Newest -eq [datetime]::MinValue) { 9999 } else { ($Now - $m.Newest).TotalDays }
            $conf = ''; $reason = ''
            if ($prev) {
                $conf = 'High'; $reason = "An earlier inventory listed '$prev', which is no longer installed."
            } elseif ($m.Bytes -ge $MinBytes -and $idle -ge $MinIdleDays) {
                $conf = 'Medium'; $reason = ("No installed program matches this folder, and nothing in it changed for {0:N0} days." -f $idle)
            }
            if (-not $conf) { continue }
            [pscustomobject]@{
                Path = $d.FullName; Where = $root.Kind; Name = $d.Name; Bytes = $m.Bytes; Newest = $(if ($m.Newest -eq [datetime]::MinValue) { '' } else { $m.Newest.ToString('o') })
                Confidence = $conf; Reason = $reason; Partial = $m.Partial
            }
        }
    }
}
