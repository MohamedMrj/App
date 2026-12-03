#requires -Version 5.1
# Read-only measurement of where development tools keep their data.
# Nothing here writes, deletes or follows links. ASCII-only (PS 5.1 reads BOM-less files as ANSI).

# Known locations from the PC Management Handbook, plus the configured environment variables.
function Get-DevStorageLocations {
    $d = if (Get-Command Get-PccSettings -ErrorAction SilentlyContinue) { (Get-PccSettings).DevRoot } else { Join-Path $env:SystemDrive Development }
    $list = New-Object Collections.Generic.List[object]
    $add = {
        param($name, $kind, $path)
        $list.Add([pscustomobject]@{ Name = $name; Kind = $kind; Path = $path })
    }
    & $add 'Active projects' 'Projects' ([IO.Path]::Combine($d, 'ActiveProjects'))
    & $add 'Python versions (uv)' 'SDK' ([IO.Path]::Combine($d, 'SDKs\Python'))
    & $add 'uv cache' 'Cache' ([IO.Path]::Combine($d, 'Caches\uv'))
    & $add 'pip cache' 'Cache' ([IO.Path]::Combine($d, 'Caches\pip'))
    & $add 'npm cache' 'Cache' ([IO.Path]::Combine($d, 'Caches\npm'))
    & $add 'pnpm store' 'Cache' ([IO.Path]::Combine($d, 'Caches\pnpm'))
    & $add 'NuGet packages' 'Cache' ([IO.Path]::Combine($d, 'Caches\nuget'))
    & $add 'Gradle home' 'Cache' ([IO.Path]::Combine($d, 'Caches\gradle'))
    & $add 'uv tools' 'Environment' ([IO.Path]::Combine($d, 'Environments\uv-tools'))
    & $add 'npm global packages' 'Environment' ([IO.Path]::Combine($d, 'Environments\npm-global'))
    & $add 'Hugging Face models' 'Models' ([IO.Path]::Combine($d, 'AIModels\HuggingFace'))
    $local = [Environment]::GetFolderPath('LocalApplicationData')
    $home2 = [Environment]::GetFolderPath('UserProfile')
    if ($local) {
        & $add 'npm cache (default)' 'Default location' (Join-Path $local 'npm-cache')
        & $add 'pip cache (default)' 'Default location' (Join-Path $local 'pip\Cache')
        & $add 'uv cache (default)' 'Default location' (Join-Path $local 'uv')
        & $add 'pnpm store (default)' 'Default location' (Join-Path $local 'pnpm')
    }
    if ($home2) {
        & $add 'NuGet (default)' 'Default location' (Join-Path $home2 '.nuget\packages')
        & $add 'Gradle (default)' 'Default location' (Join-Path $home2 '.gradle')
        & $add 'VS Code extensions' 'Extensions' (Join-Path $home2 '.vscode\extensions')
        & $add 'Hugging Face (default)' 'Default location' (Join-Path $home2 '.cache\huggingface')
    }
    foreach ($x in @(Get-DevBigItemLocations)) { & $add $x.Name $x.Kind $x.Path }
    $list.ToArray()
}

# WSL distributions (each keeps its disk image in its own folder), Docker Desktop data and
# Unity editors: the usual multi-gigabyte items. Inputs are injectable for tests. Read-only.
function Get-DevBigItemLocations {
    param($WslEntries = $null, [string]$LocalAppData = $env:LOCALAPPDATA, [string]$ProgramFilesDir = $env:ProgramFiles, [string]$ProgramDataDir = $env:ProgramData)
    if ($null -eq $WslEntries) {
        $WslEntries = @(try { Get-ChildItem 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss' -ErrorAction Stop | ForEach-Object { Get-ItemProperty -LiteralPath $_.PSPath } } catch { @() })
    }
    foreach ($w in @($WslEntries)) {
        if ($w -and $w.PSObject.Properties['DistributionName'] -and $w.PSObject.Properties['BasePath'] -and $w.BasePath) {
            $bp = ([string]$w.BasePath) -replace '^\\\\\?\\', ''
            [pscustomobject]@{ Name = "WSL: $($w.DistributionName)"; Kind = 'WSL'; Path = $bp }
        }
    }
    if ($LocalAppData) { [pscustomobject]@{ Name = 'Docker Desktop (user data)'; Kind = 'Docker'; Path = [IO.Path]::Combine($LocalAppData, 'Docker') } }
    if ($ProgramDataDir) { [pscustomobject]@{ Name = 'Docker Desktop (shared data)'; Kind = 'Docker'; Path = [IO.Path]::Combine($ProgramDataDir, 'DockerDesktop') } }
    if ($ProgramFilesDir) {
        $hub = [IO.Path]::Combine($ProgramFilesDir, 'Unity', 'Hub', 'Editor')
        if ([IO.Directory]::Exists($hub)) {
            foreach ($e in @((New-Object IO.DirectoryInfo $hub).GetDirectories())) {
                if (($e.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0) { [pscustomobject]@{ Name = "Unity editor $($e.Name)"; Kind = 'Unity'; Path = $e.FullName } }
            }
        }
    }
}

# Logical size of a folder. Links are counted as entries, never entered. Unreadable folders
# are counted in Errors instead of failing the whole measurement.
function Measure-DevFolder {
    param([Parameter(Mandatory)][string]$Path, [int]$MaxEntries = 2000000)
    $r = [pscustomobject]@{ Path = $Path; Exists = $false; Bytes = [long]0; Files = 0; Errors = 0; Truncated = $false; Links = 0 }
    if (-not [IO.Directory]::Exists($Path)) { return $r }
    $r.Exists = $true
    $stack = New-Object Collections.Generic.Stack[string]
    $stack.Push($Path)
    $seen = 0
    while ($stack.Count -gt 0) {
        $dir = $stack.Pop()
        $di = New-Object IO.DirectoryInfo $dir
        try { $entries = $di.GetFileSystemInfos() } catch { $r.Errors++; continue }
        foreach ($e in $entries) {
            $seen++
            if ($seen -gt $MaxEntries) { $r.Truncated = $true; return $r }
            if (($e.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { $r.Links++; continue }
            if (($e.Attributes -band [IO.FileAttributes]::Directory) -ne 0) { $stack.Push($e.FullName) }
            else { $r.Files++; $r.Bytes += ([IO.FileInfo]$e).Length }
        }
    }
    $r
}

function Get-DevStorageReport {
    param($Locations = (Get-DevStorageLocations), [scriptblock]$Progress)
    foreach ($loc in $Locations) {
        if ($Progress) { & $Progress "Measuring $($loc.Name)" }
        $m = Measure-DevFolder -Path $loc.Path
        $state = if (-not $m.Exists) { 'Not present' } elseif ($m.Truncated) { 'Partial (very large)' } elseif ($m.Errors -gt 0) { "Partial ($($m.Errors) unreadable)" } else { 'Measured' }
        [pscustomobject]@{ Name = $loc.Name; Kind = $loc.Kind; Path = $loc.Path; Exists = $m.Exists; Bytes = $m.Bytes; Files = $m.Files; Status = $state }
    }
}
