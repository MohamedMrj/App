# Shared functions, Windows PowerShell 5.1. No changes outside report folders.
Set-StrictMode -Version 2
$script:PccVersion = '1.4.0'
function Get-ManagementRoot { Join-Path $env:LOCALAPPDATA 'SystemManagement' }

# --- Settings -------------------------------------------------------------
# Defaults live in code; Configuration\Settings.json (user data, outside the
# repository) overrides individual keys. A missing or unreadable file is never
# fatal: the application must start without D: and without configuration.
function Get-PccDefaultSettings {
    [ordered]@{
        ExternalDrive = [ordered]@{ Letter='D'; Label='Seagate'; VolumeGuid=''; SerialNumber=0 }
        ActiveProjectRoots = @('C:\Development\ActiveProjects')
        ExternalProjectRoots = @('D:\Development\Projects','D:\Development\ArchivedProjects')
        ArchiveRoot = 'D:\Development\ArchivedProjects'
        RestoreRoot = 'C:\Development\ActiveProjects'
        InactiveDays = 90
        Theme = 'Light'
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
    [ordered]@{
        UV_CACHE_DIR='C:\Development\Caches\uv';UV_PYTHON_INSTALL_DIR='C:\Development\SDKs\Python';UV_TOOL_DIR='C:\Development\Environments\uv-tools';PIP_CACHE_DIR='C:\Development\Caches\pip';NPM_CONFIG_CACHE='C:\Development\Caches\npm';NUGET_PACKAGES='C:\Development\Caches\nuget';GRADLE_USER_HOME='C:\Development\Caches\gradle';HF_HOME='C:\Development\AIModels\HuggingFace'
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
