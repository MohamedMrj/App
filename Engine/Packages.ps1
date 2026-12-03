#requires -Version 5.1
# Package inventory: libraries and tools installed for coding projects, on the whole PC.
# READ ONLY and it never runs pip, npm, uv or any other tool: it only reads the folders those
# tools leave behind (dist-info, package.json, extension folders). So it is fast, safe, works
# when the tools are missing, and cannot change anything. ASCII-only on purpose.

function New-PackageRow([string]$Ecosystem, [string]$Name, [string]$Version, [string]$Scope, [string]$Owner, [string]$Location) {
    [pscustomobject]@{ Ecosystem = $Ecosystem; Name = $Name; Version = $Version; Scope = $Scope; Owner = $Owner; Location = $Location }
}

# "typing_extensions-4.12.2.dist-info" -> name, version (version never contains a dash).
function ConvertFrom-DistInfoName([string]$Folder) {
    if ($Folder -notmatch '^(?<n>.+)-(?<v>[^-]+)\.dist-info$') { return $null }
    [pscustomobject]@{ Name = $Matches['n']; Version = $Matches['v'] }
}

# "ms-python.python-2024.1.0-win32-x64" -> id, version (a platform suffix is dropped).
function ConvertFrom-ExtensionFolder([string]$Folder) {
    if ($Folder -notmatch '^(?<id>[^.\s]+\.[^\s]+?)-(?<v>\d+(\.\d+)*)(-[A-Za-z0-9_.]+)*$') { return $null }
    [pscustomobject]@{ Id = $Matches['id']; Version = $Matches['v'] }
}

function Get-DirectoryNames([string]$Path) {
    if (-not [IO.Directory]::Exists($Path)) { return @() }
    try { @((New-Object IO.DirectoryInfo $Path).GetDirectories()) } catch { @() }
}

# Python packages of one environment (a .venv, a uv tool, or a system site-packages folder).
function Get-PythonPackages([string]$SitePackages, [string]$Scope, [string]$Owner) {
    foreach ($d in (Get-DirectoryNames $SitePackages)) {
        $p = ConvertFrom-DistInfoName $d.Name
        if ($p) { New-PackageRow 'Python' $p.Name $p.Version $Scope $Owner $SitePackages }
    }
}

# Node packages directly inside one node_modules folder (scoped @x/y included).
# Only the top level is read: for pnpm this is the project's own dependencies.
function Get-NodePackages([string]$NodeModules, [string]$Scope, [string]$Owner, [int]$Max = 3000) {
    $count = 0
    foreach ($d in (Get-DirectoryNames $NodeModules)) {
        if ($d.Name.StartsWith('.')) { continue }
        $targets = if ($d.Name.StartsWith('@')) { @(Get-DirectoryNames $d.FullName) } else { @($d) }
        foreach ($t in $targets) {
            $count++; if ($count -gt $Max) { return }
            $name = if ($d.Name.StartsWith('@')) { $d.Name + '/' + $t.Name } else { $t.Name }
            $ver = ''
            $pj = Join-Path $t.FullName 'package.json'
            if ([IO.File]::Exists($pj)) {
                try { $j = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($pj)); if ($j.PSObject.Properties['version']) { $ver = [string]$j.version } } catch { }
            }
            New-PackageRow 'Node' $name $ver $Scope $Owner $NodeModules
        }
    }
}

function Get-EditorExtensions([string]$ExtensionsDir) {
    foreach ($d in (Get-DirectoryNames $ExtensionsDir)) {
        $e = ConvertFrom-ExtensionFolder $d.Name
        if ($e) { New-PackageRow 'VS Code' $e.Id $e.Version 'Editor' 'VS Code' $ExtensionsDir }
    }
}

function Get-NuGetPackages([string]$PackagesDir) {
    foreach ($d in (Get-DirectoryNames $PackagesDir)) {
        $vers = @(Get-DirectoryNames $d.FullName | ForEach-Object { $_.Name })
        New-PackageRow '.NET (NuGet)' $d.Name ($vers -join ', ') 'Cache' 'NuGet' $PackagesDir
    }
}

# uv-managed Python interpreters: folder names like cpython-3.12.4-windows-x86_64-none.
function Get-PythonInterpreters([string]$Dir) {
    foreach ($d in (Get-DirectoryNames $Dir)) {
        if ($d.Name -match '^(?<impl>[a-z]+)-(?<v>\d+(\.\d+)*)') { New-PackageRow 'Python' ($Matches['impl'] + ' (interpreter)') $Matches['v'] 'Interpreter' 'uv' $Dir }
    }
}

# The whole inventory. Every location is injectable so tests need no real PC state.
function Get-PackageInventory {
    param($ProjectRoots, [string]$DevRoot, [string]$UserProfile = [Environment]::GetFolderPath('UserProfile'), [string]$AppData = $env:APPDATA,
          [string]$LocalAppData = $env:LOCALAPPDATA, [scriptblock]$Progress)
    # 1. Projects: each direct child of a project root, its .venv and node_modules.
    foreach ($root in @($ProjectRoots)) {
        foreach ($proj in (Get-DirectoryNames $root)) {
            if (($proj.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or $proj.Name.StartsWith('.')) { continue }
            if ($Progress) { & $Progress "Reading $($proj.Name)" }
            # The project folder itself, and one level below it (a folder that groups several projects).
            $spots = @(@{ Dir = $proj.FullName; Owner = $proj.Name })
            foreach ($sub in (Get-DirectoryNames $proj.FullName)) {
                if (($sub.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or $sub.Name.StartsWith('.') -or $sub.Name -eq 'node_modules') { continue }
                $spots += @{ Dir = $sub.FullName; Owner = ($proj.Name + [char]92 + $sub.Name) }
            }
            foreach ($spot in $spots) {
                foreach ($venv in '.venv', 'venv') {
                    $site = [IO.Path]::Combine($spot.Dir, $venv, 'Lib', 'site-packages')
                    if ([IO.Directory]::Exists($site)) { Get-PythonPackages $site 'Project' $spot.Owner }
                }
                $nm = [IO.Path]::Combine($spot.Dir, 'node_modules')
                if ([IO.Directory]::Exists($nm)) { Get-NodePackages $nm 'Project' $spot.Owner }
            }
        }
    }
    # 2. Python tools installed with uv (each tool is its own environment).
    if ($DevRoot) {
        $tools = [IO.Path]::Combine($DevRoot, 'Environments', 'uv-tools')
        foreach ($t in (Get-DirectoryNames $tools)) {
            $site = [IO.Path]::Combine($t.FullName, 'Lib', 'site-packages')
            if ([IO.Directory]::Exists($site)) { Get-PythonPackages $site 'Tool' ('uv tool: ' + $t.Name) }
        }
        Get-PythonInterpreters ([IO.Path]::Combine($DevRoot, 'SDKs', 'Python'))
        # 3. Global npm packages (configured folder first, then the npm default).
        Get-NodePackages ([IO.Path]::Combine($DevRoot, 'Environments', 'npm-global', 'node_modules')) 'Global' 'npm global'
        Get-NuGetPackages ([IO.Path]::Combine($DevRoot, 'Caches', 'nuget'))
    }
    if ($AppData) { Get-NodePackages ([IO.Path]::Combine($AppData, 'npm', 'node_modules')) 'Global' 'npm global (default)' }
    if ($UserProfile) {
        Get-EditorExtensions ([IO.Path]::Combine($UserProfile, '.vscode', 'extensions'))
        Get-NuGetPackages ([IO.Path]::Combine($UserProfile, '.nuget', 'packages'))
    }
    # 4. Python installed system-wide for the user (python.org installer layout).
    if ($LocalAppData) {
        $py = [IO.Path]::Combine($LocalAppData, 'Programs', 'Python')
        foreach ($v in (Get-DirectoryNames $py)) {
            $site = [IO.Path]::Combine($v.FullName, 'Lib', 'site-packages')
            if ([IO.Directory]::Exists($site)) { Get-PythonPackages $site 'Global' ('Python ' + $v.Name) }
        }
    }
}
