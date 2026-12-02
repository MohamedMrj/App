# Shared functions, Windows PowerShell 5.1. No changes outside report folders.
Set-StrictMode -Version 2
function Get-ManagementRoot { Join-Path $env:LOCALAPPDATA 'SystemManagement' }
function Test-ExternalDrive {
    try {
        $v=Get-Volume -DriveLetter D -ErrorAction Stop
        return ($v.FileSystemLabel -eq 'Seagate' -and $v.Size -gt 1700GB -and $v.Size -lt 2000GB -and (Test-Path -LiteralPath 'D:\'))
    } catch { return $false }
}
function Assert-ExternalPath([string]$Path) {
    if($Path -match '^D:\\' -and -not (Test-ExternalDrive)){throw 'Expected Seagate D: is offline or does not match. No external operation was started.'}
}
function New-RunFolder([string]$Root, [string]$Kind) {
    Assert-ExternalPath $Root
    $path = Join-Path $Root ("{0}-{1}-{2}" -f $Kind,(Get-Date -Format 'yyyyMMdd-HHmmss'),([guid]::NewGuid().ToString('N').Substring(0,6)))
    New-Item -ItemType Directory -Path $path -Force -ErrorAction Stop | Out-Null
    $path
}
function Get-DriveSnapshot {
    $includeD=Test-ExternalDrive
    foreach ($v in (Get-Volume | Where-Object { $_.DriveLetter -eq 'C' -or ($includeD -and $_.DriveLetter -eq 'D') })) {
        [pscustomobject]@{ Drive = [string]$v.DriveLetter; Label = $v.FileSystemLabel; TotalBytes = [long]$v.Size; FreeBytes = [long]$v.SizeRemaining; UsedBytes = [long]($v.Size-$v.SizeRemaining) }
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
