# Shared functions, Windows PowerShell 5.1. No changes outside report folders.
Set-StrictMode -Version 2
$script:PccVersion = '1.10.0'
function Get-ManagementRoot { Join-Path $env:LOCALAPPDATA 'SystemManagement' }

# --- Settings -------------------------------------------------------------
# Defaults live in code; Configuration\Settings.json (user data, outside the
# repository) overrides individual keys. A missing or unreadable file is never
# fatal: the application must start without D: and without configuration.
function Get-PccDefaultSettings {
    # DevRoot is where this PC keeps development data. Default: <system drive>\Development.
    $dev = Join-Path $(if ($env:SystemDrive) { $env:SystemDrive } else { 'C:' }) 'Development'
    [ordered]@{
        DevRoot = $dev
        ExternalDrive = [ordered]@{ Letter='D'; Label=''; VolumeGuid=''; SerialNumber=0 }
        ActiveProjectRoots = @((Join-Path $dev 'ActiveProjects'))
        ExternalProjectRoots = @('D:\Development\Projects','D:\Development\ArchivedProjects')
        ArchiveRoot = 'D:\Development\ArchivedProjects'
        RestoreRoot = (Join-Path $dev 'ActiveProjects')
        FirstRunDone = $false
        AlertFreePercent = 15
        AlertFreeGB = 30
        InactiveDays = 90
        Theme = 'Light'
        ShowAdvanced = $false
    }
}
function Get-PccSettingsPath { Join-Path (Get-ManagementRoot) 'Configuration\Settings.json' }
function Get-PccSettings {
    $s = Get-PccDefaultSettings
    $p = Get-PccSettingsPath
    if (Test-Path -LiteralPath $p -PathType Leaf) {
        try {
            $data = ConvertFrom-Json -InputObject (Get-Content -LiteralPath $p -Raw)
            foreach ($prop in $data.PSObject.Properties) {
                if (-not $s.Contains($prop.Name)) { continue }
                if ($prop.Name -eq 'ExternalDrive' -and $null -ne $prop.Value) {
                    foreach ($k in @('Letter','Label','VolumeGuid','SerialNumber')) {
                        if ($prop.Value.PSObject.Properties[$k]) { $s.ExternalDrive[$k] = $prop.Value.$k }
                    }
                } elseif ($prop.Name -match 'Roots$') {
                    # Enumerate explicitly: PS 5.1 may deserialize arrays as one object.
                    $s[$prop.Name] = @(foreach ($r in $prop.Value) { [string]$r })
                } else { $s[$prop.Name] = $prop.Value }
            }
        } catch { Write-Warning "Settings.json unreadable; defaults used. $($_.Exception.Message)" }
    }
    $s
}
function Save-PccSettings($Settings) {
    $p = Get-PccSettingsPath
    New-Item -ItemType Directory -Path (Split-Path -Parent $p) -Force | Out-Null
    Write-JsonAtomic $Settings $p
}
# Write to a temporary file, then replace, keeping one .previous copy.
function Write-JsonAtomic($Object,[string]$Path) {
    $tmp = $Path + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
    Save-Json $Object $tmp
    if (Test-Path -LiteralPath $Path) {
        $prev = $Path + '.previous'
        if (Test-Path -LiteralPath $prev) { Remove-Item -LiteralPath $prev -Force }
        [IO.File]::Replace($tmp, $Path, $prev)
    } else { [IO.File]::Move($tmp, $Path) }
}

# --- Volume identity ------------------------------------------------------
# Get-Volume costs ~1.3 s per call on this PC; these Win32 calls cost ~30 ms.
if (-not ('PCC.Vol' -as [type])) {
    Add-Type -Namespace PCC -Name Vol -MemberDefinition @'
[DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
public static extern bool GetVolumeNameForVolumeMountPoint(string mountPoint, System.Text.StringBuilder name, int len);
[DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
public static extern bool GetVolumeInformation(string root, System.Text.StringBuilder label, int labelLen, out uint serial, out uint maxComp, out uint flags, System.Text.StringBuilder fs, int fsLen);
'@
}
function Get-VolumeIdentity([string]$Letter) {
    $Letter = $Letter.TrimEnd(':','\').ToUpperInvariant()
    if ($Letter -notmatch '^[A-Z]$') { return $null }
    $root = "${Letter}:\"
    try {
        $d = New-Object IO.DriveInfo $Letter
        if (-not $d.IsReady) { return $null }
        $name = New-Object Text.StringBuilder 64
        if (-not [PCC.Vol]::GetVolumeNameForVolumeMountPoint($root, $name, 64)) { return $null }
        $label = New-Object Text.StringBuilder 261; $fs = New-Object Text.StringBuilder 261
        $serial = [uint32]0; $max = [uint32]0; $flags = [uint32]0
        if (-not [PCC.Vol]::GetVolumeInformation($root, $label, 261, [ref]$serial, [ref]$max, [ref]$flags, $fs, 261)) { return $null }
        $guid = ''
        if ($name.ToString() -match '\{([0-9a-fA-F-]{36})\}') { $guid = $Matches[1].ToLowerInvariant() }
        [pscustomobject]@{
            Letter=$Letter; VolumeGuid=$guid; SerialNumber=[long]$serial; Label=$label.ToString(); FileSystem=$fs.ToString()
            TotalBytes=[long]$d.TotalSize; FreeBytes=[long]$d.TotalFreeSpace; DriveType=[string]$d.DriveType
        }
    } catch { return $null }
}
function Test-ExternalIdentity($Identity, $Expected) {
    if ($null -eq $Identity) { return $false }
    if ($Expected.VolumeGuid) {
        # Registered identity: GUID and serial must both match. Label is cosmetic.
        return ($Identity.VolumeGuid -eq ([string]$Expected.VolumeGuid).ToLowerInvariant() -and [long]$Identity.SerialNumber -eq [long]$Expected.SerialNumber)
    }
    # Legacy v1.2 heuristic, used only until the drive is registered.
    if (-not $Expected.Label) { return $false }   # nothing to compare: an unregistered drive is never assumed to be ours
    return ($Identity.Label -eq $Expected.Label -and $Identity.FileSystem -eq 'NTFS' -and $Identity.TotalBytes -gt 1700GB -and $Identity.TotalBytes -lt 2000GB)
}
$script:ExternalCache = $null
# Cached for a few seconds so one dashboard refresh does not re-query the
# volume repeatedly. Destructive operations must pass -NoCache.
function Test-ExternalDrive([switch]$NoCache) {
    $now = [DateTime]::UtcNow
    if (-not $NoCache -and $null -ne $script:ExternalCache -and ($now - $script:ExternalCache.At).TotalSeconds -lt 5) { return $script:ExternalCache.Online }
    $expected = (Get-PccSettings).ExternalDrive
    $online = Test-ExternalIdentity (Get-VolumeIdentity $expected.Letter) $expected
    $script:ExternalCache = @{ At = $now; Online = $online }
    return $online
}
# Reports where the registered external volume is, even under another letter.
function Find-ExternalDrive {
    $expected = (Get-PccSettings).ExternalDrive
    if (-not $expected.VolumeGuid) { return $null }
    foreach ($d in [IO.DriveInfo]::GetDrives()) {
        $id = Get-VolumeIdentity $d.Name.Substring(0,1)
        if (Test-ExternalIdentity $id $expected) { return $id }
    }
    return $null
}
function Assert-ExternalPath([string]$Path,[switch]$NoCache) {
    $letter = (Get-PccSettings).ExternalDrive.Letter
    if($Path -match ('^' + [regex]::Escape($letter) + ':') -and -not (Test-ExternalDrive -NoCache:$NoCache)){throw "Expected external drive ${letter}: is offline or does not match its registered identity. No external operation was started."}
}
function New-RunFolder([string]$Root, [string]$Kind) {
    Assert-ExternalPath $Root
    $path = Join-Path $Root ("{0}-{1}-{2}" -f $Kind,(Get-Date -Format 'yyyyMMdd-HHmmss'),([guid]::NewGuid().ToString('N').Substring(0,6)))
    New-Item -ItemType Directory -Path $path -Force -ErrorAction Stop | Out-Null
    $path
}
# Offline drives are omitted, never reported as empty.
function Get-DriveSnapshot([switch]$LocalOnly) {
    $letters = @('C')
    if (-not $LocalOnly -and (Test-ExternalDrive)) { $letters += (Get-PccSettings).ExternalDrive.Letter }
    foreach ($l in $letters) {
        $v = Get-VolumeIdentity $l
        if ($null -eq $v) { continue }
        [pscustomobject]@{ Drive = $l; Label = $v.Label; TotalBytes = $v.TotalBytes; FreeBytes = $v.FreeBytes; UsedBytes = [long]($v.TotalBytes-$v.FreeBytes) }
    }
}
# True when $Path resolves (canonically) to a location strictly inside $Root.
function Test-PathUnder([string]$Path,[string]$Root) {
    if (-not $Path -or -not $Root) { return $false }
    if (-not [IO.Path]::IsPathRooted($Path) -or $Path.StartsWith('\\')) { return $false }
    $p = [IO.Path]::GetFullPath($Path).TrimEnd('\')
    $r = [IO.Path]::GetFullPath($Root).TrimEnd('\') + '\'
    return ($p.Length -gt $r.Length -and $p.StartsWith($r, [StringComparison]::OrdinalIgnoreCase))
}
# Every existing component from $Path up to its drive root must be a real
# directory, not a junction, symbolic link or mount point.
function Assert-NoReparseAncestors([string]$Path) {
    $dir = [IO.Path]::GetFullPath($Path).TrimEnd('\')
    while ($dir) {
        if ($dir -match '^[A-Za-z]:$') { break }   # drive root reached
        if (Test-Path -LiteralPath $dir) {
            $entry = Get-Item -LiteralPath $dir -Force
            if (-not $entry.PSIsContainer -or (Test-Link $entry)) { throw "Unsafe path component (link or not a folder): $dir" }
        }
        $next = Split-Path -Parent $dir
        if (-not $next -or $next -eq $dir) { break }
        $dir = $next.TrimEnd('\')
    }
}
function Get-ExpectedPaths {
    $d = (Get-PccSettings).DevRoot
    [ordered]@{
        UV_CACHE_DIR = "$d\Caches\uv"; UV_PYTHON_INSTALL_DIR = "$d\SDKs\Python"; UV_TOOL_DIR = "$d\Environments\uv-tools"
        PIP_CACHE_DIR = "$d\Caches\pip"; NPM_CONFIG_CACHE = "$d\Caches\npm"; NUGET_PACKAGES = "$d\Caches\nuget"
        GRADLE_USER_HOME = "$d\Caches\gradle"; HF_HOME = "$d\AIModels\HuggingFace"
    }
}
function Get-AppSnapshot {
    $keys = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*','HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*')
    foreach ($key in $keys) {
        foreach ($entry in @(Get-ItemProperty -Path $key -ErrorAction SilentlyContinue)) {
            $props = $entry.PSObject.Properties
            if ($props['DisplayName'] -and $entry.DisplayName) {
                [pscustomobject]@{ Id = [string]$entry.PSPath; Name = [string]$entry.DisplayName; Version = if($props['DisplayVersion']){[string]$entry.DisplayVersion}else{''}; Location = if($props['InstallLocation']){[string]$entry.InstallLocation}else{''}; Type = 'Registry' }
            }
        }
    }
    foreach ($app in @(Get-AppxPackage -ErrorAction Stop)) {
        [pscustomobject]@{ Id = 'Appx:' + $app.PackageFamilyName; Name = $app.Name; Version = [string]$app.Version; Location = $app.InstallLocation; Type = 'Appx-current-user' }
    }
}
function Save-Json($Object,[string]$Path) { ConvertTo-Json -InputObject $Object -Depth 8 | Set-Content -LiteralPath $Path -Encoding UTF8 }
function Get-AppChanges($Before,$After) {
    $a=@{}; $b=@{}
    foreach($x in @($Before)){ if($null -ne $x){$a[$x.Id]=$x} }
    foreach($x in @($After)){ if($null -ne $x){$b[$x.Id]=$x} }
    foreach($id in $b.Keys){
        if(-not $a.ContainsKey($id)){[pscustomobject]@{Change='Added';Name=$b[$id].Name;Before='';After=$b[$id].Version;Location=$b[$id].Location}}
        elseif($a[$id].Version -ne $b[$id].Version -or $a[$id].Location -ne $b[$id].Location){[pscustomobject]@{Change='Changed';Name=$b[$id].Name;Before=$a[$id].Version;After=$b[$id].Version;Location=$b[$id].Location}}
    }
    foreach($id in $a.Keys){if(-not $b.ContainsKey($id)){[pscustomobject]@{Change='Removed';Name=$a[$id].Name;Before=$a[$id].Version;After='';Location=$a[$id].Location}}}
}
function Test-Link($Item) { [bool]($Item.Attributes -band [IO.FileAttributes]::ReparsePoint) }
function Get-ProjectCandidate([string]$Path) {
    $name = Split-Path -Leaf $Path; $parent = Split-Path -Parent $Path
    if ($name -eq 'node_modules' -and (Test-Path -LiteralPath (Join-Path $parent 'package.json') -PathType Leaf)) { return 'Node dependencies' }
    if ($name -eq '.venv' -and (Test-Path -LiteralPath (Join-Path $Path 'pyvenv.cfg') -PathType Leaf) -and ((Test-Path -LiteralPath (Join-Path $parent 'pyproject.toml') -PathType Leaf) -or (Test-Path -LiteralPath (Join-Path $parent 'requirements.txt') -PathType Leaf))) { return 'Python environment' }
    if ($name -eq 'Library' -and (Test-Path -LiteralPath (Join-Path $parent 'ProjectSettings\ProjectVersion.txt') -PathType Leaf) -and (Test-Path -LiteralPath (Join-Path $parent 'Packages\manifest.json') -PathType Leaf) -and (Test-Path -LiteralPath (Join-Path $parent 'Assets') -PathType Container)) { return 'Unity generated Library' }
}

# ConvertFrom-Json in Windows PowerShell can emit an array as a single object.
# Enumerate with foreach, then emit one validated row at a time.
function Read-SnapshotRows([string]$Path,[string]$RequiredProperty) {
    $decoded = ConvertFrom-Json -InputObject (Get-Content -LiteralPath $Path -Raw)
    foreach($row in $decoded) {
        if($null -eq $row -or -not $row.PSObject.Properties[$RequiredProperty]) {
            throw "Invalid snapshot row in $Path (expected $RequiredProperty)."
        }
        Write-Output $row
    }
}

# --- Storage folder index (Storage page: browse folders) ---------------------
# Folders.csv of an audit holds one row per folder (60k+ rows). PowerShell loops
# are slow for that, so a small compiled class parses it (about 0.2 s).
function Get-ParentPath([string]$Path) {
    if ($Path.Length -le 3) { return '' }
    $i = $Path.LastIndexOf('\')
    if ($i -lt 0) { return '' }
    $p = $Path.Substring(0, $i)
    if ($p.Length -eq 2) { $p += '\' }
    $p
}
# Returns Children (parent path -> list of folder rows with Path, Name, Bytes),
# Size (path -> bytes) and Roots (drive roots found, e.g. C:\). Dictionaries are
# case-insensitive. The parse runs in a small compiled class: the same loop in
# PowerShell takes about 2 s for 60k rows, and Import-Csv alone 0.4 s.
if (-not ('PCC.FolderIndex' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.IO;
namespace PCC {
    public class FolderRow { public string Path; public string Name; public long Bytes; }
    public class FolderIndex {
        public Dictionary<string, List<FolderRow>> Children = new Dictionary<string, List<FolderRow>>(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, long> Size = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
        public FolderRow[] Roots = new FolderRow[0];
        // Folders.csv is written by Export-Csv with every field quoted. A Windows
        // path cannot contain a double quote, so splitting on "," is exact.
        public static FolderIndex Read(string csvPath) {
            FolderIndex idx = new FolderIndex();
            List<FolderRow> roots = new List<FolderRow>();
            int pathCol = 0, bytesCol = 1; bool first = true;
            string[] sep = new string[] { "\",\"" };
            foreach (string line in File.ReadLines(csvPath)) {
                if (line.Length == 0) continue;
                string[] parts = line.Trim('"').Split(sep, StringSplitOptions.None);
                if (first) {
                    first = false;
                    for (int i = 0; i < parts.Length; i++) { if (parts[i] == "Path") pathCol = i; else if (parts[i] == "Bytes") bytesCol = i; }
                    continue;
                }
                if (parts.Length <= Math.Max(pathCol, bytesCol)) continue;
                long bytes;
                if (!long.TryParse(parts[bytesCol], out bytes)) continue;
                string path = parts[pathCol];
                if (path.Length == 0) continue;
                idx.Size[path] = bytes;
                int cut = path.LastIndexOf('\\');
                FolderRow row = new FolderRow();
                row.Path = path; row.Bytes = bytes; row.Name = path.Substring(cut + 1);
                if (path.Length <= 3) { row.Name = path; roots.Add(row); continue; }
                string parent = (cut <= 2) ? path.Substring(0, 3) : path.Substring(0, cut);
                List<FolderRow> list;
                if (!idx.Children.TryGetValue(parent, out list)) { list = new List<FolderRow>(); idx.Children[parent] = list; }
                list.Add(row);
            }
            idx.Roots = roots.ToArray();
            return idx;
        }
    }
}
'@
}
function Read-FolderIndex([string]$CsvPath) {
    if (-not (Test-Path -LiteralPath $CsvPath -PathType Leaf)) { return (New-Object PCC.FolderIndex) }
    [PCC.FolderIndex]::Read($CsvPath)
}

# --- Storage check retention --------------------------------------------------
# Every storage check is about 8 MB. Old ones can be removed; the newest
# checks, the oldest completed one (the baseline) and named checks are kept.
$script:AuditNamePattern = '^Audit-\d{8}-\d{6}-[a-f0-9]+$'
function Test-AuditRunComplete([string]$Dir) {
    foreach ($name in @('Complete.json','Drives.json','Apps.json','Folders.csv','Report.html')) {
        if (-not (Test-Path -LiteralPath (Join-Path $Dir $name) -PathType Leaf)) { return $false }
    }
    try {
        $meta = ConvertFrom-Json -InputObject (Get-Content -LiteralPath (Join-Path $Dir 'Complete.json') -Raw)
        return ($null -ne $meta -and $null -ne $meta.PSObject.Properties['Completed'] -and -not [string]::IsNullOrWhiteSpace([string]$meta.Completed))
    } catch { return $false }
}
function Get-DirectoryBytes([string]$Dir) {
    $sum = [long]0
    try { foreach ($f in [IO.Directory]::EnumerateFiles($Dir, '*', [IO.SearchOption]::AllDirectories)) { $sum += ([IO.FileInfo]$f).Length } } catch { }
    $sum
}
function Get-AuditPrunePlan([string]$AuditRoot,[int]$Keep = 10,[string[]]$KeepNames = @()) {
    if (-not (Test-Path -LiteralPath $AuditRoot -PathType Container)) { return @() }
    $dirs = @(Get-ChildItem -LiteralPath $AuditRoot -Directory -Force | Where-Object { $_.Name -match $script:AuditNamePattern -and -not (Test-Link $_) } | Sort-Object { $_.Name } -Descending)
    $complete = @($dirs | Where-Object { Test-AuditRunComplete $_.FullName })
    $keepSet = @{}
    foreach ($d in @($complete | Select-Object -First $Keep)) { $keepSet[$d.Name] = $true }
    if ($complete.Count) { $keepSet[$complete[-1].Name] = $true }
    foreach ($n in $KeepNames) { $keepSet[$n] = $true }
    $plan = New-Object 'System.Collections.Generic.List[object]'
    foreach ($d in $dirs) {
        if ($keepSet.ContainsKey($d.Name)) { continue }
        $isComplete = (@($complete | Where-Object { $_.Name -eq $d.Name }).Count -gt 0)
        if (-not $isComplete -and $d.LastWriteTime -gt (Get-Date).AddDays(-1)) { continue }   # may still be running
        $plan.Add([pscustomobject]@{ Name = $d.Name; Path = $d.FullName; Bytes = (Get-DirectoryBytes $d.FullName); Reason = $(if ($isComplete) { 'Older storage check' } else { 'Unfinished storage check' }) })
    }
    $plan.ToArray()
}
function Remove-AuditRuns($Plan,[string]$AuditRoot) {
    $root = [IO.Path]::GetFullPath($AuditRoot).TrimEnd('\')
    $removed = 0; $bytes = [long]0
    foreach ($p in @($Plan)) {
        if ($null -eq $p) { continue }
        $full = [IO.Path]::GetFullPath([string]$p.Path).TrimEnd('\')
        if ((Split-Path -Parent $full) -ne $root -or (Split-Path -Leaf $full) -notmatch $script:AuditNamePattern) { throw "Refusing to remove outside the storage check folder: $full" }
        if (-not (Test-Path -LiteralPath $full -PathType Container)) { continue }
        if (Test-Link (Get-Item -LiteralPath $full -Force)) { throw "Refusing to remove a link: $full" }
        Remove-Item -LiteralPath $full -Recurse -Force -ErrorAction Stop
        $removed++; $bytes += [long]$p.Bytes
    }
    [pscustomobject]@{ Removed = $removed; Bytes = $bytes }
}

# ConvertFrom-Json in Windows PowerShell 5.1 may hand back a top-level JSON array as ONE object.
# This emits the rows themselves, so @(ConvertFrom-JsonArray $text) is always a flat array
# (empty for empty input).
function ConvertFrom-JsonArray([string]$Text) {
    if ([string]::IsNullOrWhiteSpace($Text)) { return }
    $d = ConvertFrom-Json -InputObject $Text
    foreach ($r in $d) { $r }
}
# --- Check cache: the last result of a read-only check, so it survives a restart and can feed Home and Apps ---
function Get-CheckCachePath([string]$Name) { Join-Path (Get-ManagementRoot) ('Logs\Checks\' + $Name + '.json') }
function Write-CheckCache([string]$Name, $Rows, [hashtable]$Meta = @{}) {
    $p = Get-CheckCachePath $Name
    New-Item -ItemType Directory -Path (Split-Path -Parent $p) -Force | Out-Null
    $o = [ordered]@{ Time = (Get-Date).ToString('o'); Rows = @($Rows) }
    foreach ($k in $Meta.Keys) { $o[$k] = $Meta[$k] }
    Save-Json ([pscustomobject]$o) $p
}
# Returns $null when there is no usable cache. Rows is always an array; Time is a datetime.
function Read-CheckCache([string]$Name) {
    $p = Get-CheckCachePath $Name
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { return $null }
    try {
        $o = ConvertFrom-Json -InputObject (Get-Content -LiteralPath $p -Raw)
        $t = [datetime]::Parse([string]$o.Time, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind)
        $ext = $false; if ($o.PSObject.Properties['ExternalIncluded']) { $ext = [bool]$o.ExternalIncluded }
        [pscustomobject]@{ Time = $t; Rows = @($o.Rows); ExternalIncluded = $ext }
    } catch { $null }
}