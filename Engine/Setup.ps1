#requires -Version 5.1
# First-run setup: pure helpers used by the wizard in Dashboard.ps1 (unit-tested).
# ASCII-only on purpose.

# A fresh install has no Settings.json. An existing install (file present, even without the
# FirstRunDone key) is never nagged. Only an explicit FirstRunDone=false shows the wizard again.
function Test-FirstRunNeeded([string]$SettingsPath) {
    if (-not (Test-Path -LiteralPath $SettingsPath -PathType Leaf)) { return $true }
    try {
        $d = ConvertFrom-Json -InputObject (Get-Content -LiteralPath $SettingsPath -Raw)
        if ($null -ne $d -and $d.PSObject.Properties['FirstRunDone'] -and -not [bool]$d.FirstRunDone) { return $true }
    } catch { }
    $false
}

# Returns an error text, or '' when the folder is acceptable as a development root.
function Test-DevRootValid([string]$Path) {
    if (-not $Path -or -not [IO.Path]::IsPathRooted($Path)) { return 'Enter a full folder path, for example C:\Development.' }
    if ($Path.StartsWith('\\')) { return 'Network folders are not supported.' }
    try { $full = [IO.Path]::GetFullPath($Path).TrimEnd([char]92) } catch { return 'That is not a valid path.' }
    if ($full.Length -le 2) { return 'Choose a folder, not a whole drive.' }
    $drive = $full.Substring(0, 3)
    if (-not [IO.Directory]::Exists($drive)) { return "Drive $drive does not exist on this PC." }
    foreach ($b in @($env:SystemRoot, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData)) {
        if (-not $b) { continue }
        $bb = $b.TrimEnd([char]92)
        if ($full.Equals($bb, 'OrdinalIgnoreCase') -or $full.StartsWith($bb + [char]92, 'OrdinalIgnoreCase')) { return 'Pick a folder outside Windows and Program Files.' }
    }
    if ($full -match '[<>"|?*]') { return 'The path contains characters Windows does not allow.' }
    ''
}

# Applies the wizard answers to a settings object; derived paths follow the chosen folders.
function Get-SetupSettings($Current, [string]$DevRoot, [string]$ExternalLetter, [string]$Theme, [bool]$ShowAdvanced) {
    $s = $Current
    $err = Test-DevRootValid $DevRoot
    if ($err) { throw $err }
    $root = [IO.Path]::GetFullPath($DevRoot).TrimEnd([char]92)
    $s.DevRoot = $root
    $s.ActiveProjectRoots = @(($root + '\ActiveProjects'))
    $s.RestoreRoot = $root + '\ActiveProjects'
    if ($ExternalLetter) {
        if ($ExternalLetter -notmatch '^[A-Za-z]$') { throw 'Invalid drive letter.' }
        $L = $ExternalLetter.ToUpperInvariant()
        if ($L -ne [string]$s.ExternalDrive.Letter) {
            # A different letter means a different device: the old registration no longer applies.
            $s.ExternalDrive.Letter = $L; $s.ExternalDrive.VolumeGuid = ''; $s.ExternalDrive.SerialNumber = 0; $s.ExternalDrive.Label = ''
        }
        $s.ArchiveRoot = $L + ':\Development\ArchivedProjects'
        $s.ExternalProjectRoots = @(($L + ':\Development\Projects'), $s.ArchiveRoot)
    }
    if ($Theme -in @('Light', 'Dark')) { $s.Theme = $Theme }
    $s.ShowAdvanced = $ShowAdvanced
    $s.FirstRunDone = $true
    $s
}

# Drive letters that could be an external drive: ready, not the system drive.
function Get-ExternalCandidateLetters {
    $sys = ([string]$env:SystemDrive).TrimEnd(':').ToUpperInvariant()
    foreach ($d in [IO.DriveInfo]::GetDrives()) {
        try {
            if ($d.IsReady -and $d.DriveType -in @('Fixed', 'Removable') -and $d.Name.Substring(0, 1).ToUpperInvariant() -ne $sys) { $d.Name.Substring(0, 1).ToUpperInvariant() }
        } catch { }
    }
}
