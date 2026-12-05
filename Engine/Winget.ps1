#requires -Version 5.1
# Helpers for turning winget's exit codes into plain-language advice, and for
# the "this package needs an install folder" case (for example Battle.net).
# Pure functions: nothing here runs winget or touches the disk except
# New-AutoInstallFolder, which only creates the folder it was asked for.

# winget exit codes (HRESULTs). Only codes whose meaning is documented are listed.
$script:WingetCodes = @{
    '8A150019' = @{ Name='NEEDS_ADMIN';       Message='This operation needs administrator rights.';                                   Fix='Click Install again and accept the Windows permission prompt (UAC).' }
    '8A150008' = @{ Name='DOWNLOAD_FAILED';   Message='The installer could not be downloaded.';                                      Fix='Check your internet connection and try again. If it keeps failing the publisher''s download server may be down.' }
    '8A150010' = @{ Name='NO_INSTALLER';      Message='This package has no installer that fits this PC.';                              Fix='It may be for a different architecture or Windows version. Look for another package with Search.' }
    '8A150011' = @{ Name='HASH_MISMATCH';     Message='The downloaded installer did not match its checksum, so it was not run.';      Fix='This is a safety check. Try again later; if it repeats, the package list is out of date or the file was changed.' }
    '8A150014' = @{ Name='NOT_FOUND';         Message='winget found no package with that ID.';                                         Fix='Use Search to find the exact ID.' }
    '8A150016' = @{ Name='MULTIPLE_FOUND';    Message='More than one package matched.';                                                Fix='Use the exact package ID (Search shows it).' }
    '8A15005F' = @{ Name='LOCATION_REQUIRED'; Message='This package requires an install folder, and none was given.';                 Fix='Type a folder in "Install folder (optional)" and install again. The app can also pick a folder for you.' }
    '8A150061' = @{ Name='ALREADY_INSTALLED'; Message='This package is already installed.';                                           Fix='Nothing to do. Use Packages or Apps to update or remove it.' }
    # Upgrade cases (1.12.0). Codes and meanings from winget's returnCodes.md.
    '8A15002B' = @{ Name='UPDATE_NOT_APPLICABLE'; Message='winget found no update that applies to this program.';              Fix='It may already be up to date, or the newer version does not fit this PC. Run "Programs with updates" again to see the current list.' }
    '8A150068' = @{ Name='PACKAGE_IS_PINNED';     Message='This program is pinned, so winget will not update it.';             Fix='Pins are your own choice. Remove the pin in a terminal (winget pin remove --id <ID>) if you want it updated.' }
    '8A150050' = @{ Name='UPGRADE_VERSION_UNKNOWN'; Message='winget cannot tell which version is installed, so it will not update it automatically.'; Fix='Programs like this usually update themselves. Open the program and use its own update option.' }
    '8A15004F' = @{ Name='UPGRADE_VERSION_NOT_NEWER'; Message='The offered version is not newer than the installed one.';      Fix='Nothing to do.' }
    '8A150101' = @{ Name='PACKAGE_IN_USE';        Message='The program is running, so its installer cannot replace it.';         Fix='Close the program (check the taskbar and the system tray), then try again.' }
    '8A150111' = @{ Name='PACKAGE_IN_USE_BY_APP'; Message='Another program is using this program.';                              Fix='Close other programs that use it, then try again.' }
    '8A150102' = @{ Name='INSTALL_IN_PROGRESS';   Message='Another installation is already running.';                            Fix='Wait until it finishes (or restart Windows), then try again.' }
    '8A150103' = @{ Name='FILE_IN_USE';           Message='One or more of the program''s files are in use.';                     Fix='Close the program, then try again.' }
    '8A150109' = @{ Name='REBOOT_TO_FINISH';      Message='The update needs a restart of Windows to finish.';                   Fix='Restart the PC when it suits you; the new version is used after that.' }
    '8A15010A' = @{ Name='REBOOT_FOR_INSTALL';    Message='The installer needs a restart of Windows before it can run.';        Fix='Restart the PC, then try again.' }
    '8A15010C' = @{ Name='CANCELLED_BY_USER';     Message='The installation was cancelled (for example the Windows permission prompt was refused).'; Fix='Try again and accept the prompt if you want the update.' }
    '8A15010E' = @{ Name='DOWNGRADE';             Message='A newer version of this program is already installed.';             Fix='Nothing to do.' }
    '8A15010F' = @{ Name='BLOCKED_BY_POLICY';     Message='An organisation policy blocks this installation.';                    Fix='Ask whoever manages this PC.' }
    '8A150108' = @{ Name='CONTACT_SUPPORT';       Message='The program''s installer reported an error.';                        Fix='Try again later. If it repeats, update the program from its own website or its own update option.' }
}

function ConvertTo-WingetHex($Code) {
    if ($null -eq $Code) { return '' }
    ('0x{0:X8}' -f ([uint32]([int64]$Code -band 0xFFFFFFFFL)))
}

# Always returns an object: Known, Name, Message, Fix, Hex, NeedsLocation.
function Get-WingetExitInfo($Code) {
    if ($null -eq $Code -or "$Code" -notmatch '^-?\d+$') {
        return [pscustomobject]@{ Known=$false; Name='NO_EXIT_CODE'; Message='winget did not report an exit code.'; Fix='Review the output above; the operation may have been cancelled or closed.'; Hex=''; NeedsLocation=$false }
    }
    $u = [uint32]([int64]$Code -band 0xFFFFFFFFL)
    $hex = ConvertTo-WingetHex $Code
    if ($u -eq 0) { return [pscustomobject]@{ Known=$true; Name='OK'; Message='winget reported success.'; Fix=''; Hex=$hex; NeedsLocation=$false } }
    $e = $script:WingetCodes[('{0:X8}' -f $u)]
    if ($e) { return [pscustomobject]@{ Known=$true; Name=$e.Name; Message=$e.Message; Fix=$e.Fix; Hex=$hex; NeedsLocation=($e.Name -eq 'LOCATION_REQUIRED') } }
    [pscustomobject]@{ Known=$false; Name='UNKNOWN'; Message="winget failed with code $Code ($hex)."; Fix='Review the output above. Searching the hex code with "winget" usually explains it.'; Hex=$hex; NeedsLocation=$false }
}

# Folder name that is safe on NTFS for a package id such as Blizzard.BattleNet.
function Get-SafeFolderName([string]$Text) {
    $n = ($Text -replace '[^A-Za-z0-9._-]', '_').Trim('. _')
    if (-not $n) { $n = 'App' }
    if ($n.Length -gt 60) { $n = $n.Substring(0, 60) }
    if ($n -match '^(CON|PRN|AUX|NUL|COM\d|LPT\d)(\..*)?$') { $n = "_$n" }
    $n
}

# Where an app that insists on an install folder goes when you did not choose one.
function Get-AutoInstallLocation([string]$Root, [string]$Id) {
    if (-not $Root) { throw 'No install root was given.' }
    if ($Root -notmatch '^[A-Za-z]:\\') { throw 'The install root must be a folder on a local drive.' }
    Join-Path $Root (Get-SafeFolderName $Id)
}

function New-AutoInstallFolder([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) { New-Item -ItemType Directory -Path $Path -Force -ErrorAction Stop | Out-Null }
    $Path
}

# One plain sentence for a failed winget run, for tasks that only search or show details.
function Get-WingetFailText($Code, [string]$What = 'winget') {
    $i = Get-WingetExitInfo $Code
    $t = "$What did not finish: $($i.Message) $($i.Fix)".Trim()
    if ($i.Hex) { $t += " (code $($i.Hex))" }
    $t
}

# ---- Upgrade list (1.12.0) -----------------------------------------------------
# winget prints tables: a header row, a rule of dashes, then fixed-width rows.
# Columns are found from the header row's word positions, so this works in any
# display language (English "Name Id Version Available Source", Swedish
# "Namn ID Version Tillganglig Kalla"). Text before a table names its section.
$script:WingetIdPattern = '^[A-Za-z0-9][A-Za-z0-9._+-]{0,127}$'
# Launchers that keep themselves up to date. Listed, but never ticked by default.
$script:SelfUpdatingIds = @('Blizzard.BattleNet', 'Valve.Steam', 'EpicGames.EpicGamesLauncher', 'Ubisoft.Connect', 'ElectronicArts.EADesktop', 'GOG.Galaxy', 'Discord.Discord')

function Test-WingetId([string]$Id) { [bool]($Id -match $script:WingetIdPattern) }

# Removes progress spinners: winget redraws with carriage returns, so only the text after the last CR counts.
function Get-WingetCleanLines([string]$Text) {
    if (-not $Text) { return @() }
    @(foreach ($l in ($Text -split "`n")) {
        $x = $l.TrimEnd("`r")
        $i = $x.LastIndexOf("`r"); if ($i -ge 0) { $x = $x.Substring($i + 1) }
        $x -replace '[\x00-\x08\x0B\x0C\x0E-\x1F]', ''
    })
}

# Returns tables: @{ Lead = text before the table; Columns = header words; Rows = string[] cell arrays }.
function ConvertFrom-WingetTables([string]$Text) {
    $lines = @(Get-WingetCleanLines $Text)
    $tables = New-Object 'System.Collections.Generic.List[object]'
    $lead = New-Object 'System.Collections.Generic.List[string]'
    $i = 0
    while ($i -lt $lines.Count) {
        $isHeader = ($i + 1 -lt $lines.Count) -and ($lines[$i + 1].Trim() -match '^-{10,}$') -and ($lines[$i].Trim().Length -gt 0)
        if (-not $isHeader) { if ($lines[$i].Trim()) { $lead.Add($lines[$i].Trim()) }; $i++; continue }
        $header = $lines[$i]
        $starts = @([regex]::Matches($header, '\S+') | ForEach-Object { $_.Index })
        $names = @([regex]::Matches($header, '\S+') | ForEach-Object { $_.Value })
        $rows = New-Object 'System.Collections.Generic.List[object]'
        $i += 2
        while ($i -lt $lines.Count -and $lines[$i].Trim()) {
            $l = $lines[$i]
            if ($i + 1 -lt $lines.Count -and $lines[$i + 1].Trim() -match '^-{10,}$') { break }
            $cells = New-Object 'System.Collections.Generic.List[string]'
            for ($c = 0; $c -lt $starts.Count; $c++) {
                $a = $starts[$c]; $b = $(if ($c + 1 -lt $starts.Count) { $starts[$c + 1] } else { [int]::MaxValue })
                if ($a -ge $l.Length) { $cells.Add(''); continue }
                $cells.Add($l.Substring($a, [math]::Min($b, $l.Length) - $a).Trim())
            }
            $rows.Add($cells.ToArray())
            $i++
        }
        $tables.Add(@{ Lead = ($lead.ToArray() -join ' '); Columns = $names; Rows = $rows.ToArray() })
        $lead.Clear()
    }
    $tables.ToArray()
}

function Test-WingetVersionUnknown([string]$Version) {
    (-not $Version) -or ($Version -match '^(?i)(unknown|ok.nd|-)$') -or ($Version -match '^[<>]') -or ($Version -notmatch '\d')
}

# Rows of "winget upgrade": Id, Name, Version, Available, Source, Section (Normal | Explicit | Pinned | Other),
# Unknown, InAll (part of Update all), Selectable and a plain Note.
function ConvertFrom-WingetUpgradeText([string]$Text) {
    $first = $true
    foreach ($t in @(ConvertFrom-WingetTables $Text)) {
        if ($t.Columns.Count -lt 5) { $first = $false; continue }
        $section = if ($t.Lead -match '(?i)\bpin') { 'Pinned' } elseif ($t.Lead -match '(?i)explicit|target') { 'Explicit' } elseif ($first) { 'Normal' } else { 'Other' }
        $first = $false
        foreach ($r in $t.Rows) {
            $id = $r[1]; $name = $r[0]; $ver = $r[2]; $avail = $r[3]; $src = $r[$r.Count - 1]
            if (-not (Test-WingetId $id) -or -not $avail -or $avail -match '\s') { continue }
            $unknown = Test-WingetVersionUnknown $ver
            $selfUpd = $script:SelfUpdatingIds -contains $id
            $note = if ($section -eq 'Pinned') { 'Pinned: you chose to keep this version. Not updated here.' }
                    elseif ($section -eq 'Explicit') { 'winget wants this one chosen on its own. Tick it to update it; Update all skips it.' }
                    elseif ($section -eq 'Other') { 'Listed separately by winget. Tick it to update it; Update all skips it.' }
                    elseif ($unknown) { 'Installed version unknown. Programs like this usually update themselves; Update all skips it.' }
                    elseif ($selfUpd) { 'Updates itself when you open it; Update all skips it.' }
                    else { '' }
            [pscustomobject]@{
                Id = $id; Name = $name; Version = $ver; Available = $avail; Source = $src; Section = $section; Unknown = $unknown
                Selectable = ($section -ne 'Pinned')
                InAll = ($section -eq 'Normal' -and -not $unknown -and -not $selfUpd)
                Note = $note
            }
        }
    }
}

function Get-WingetExe([string]$WingetPath) {
    if ($WingetPath) { return $WingetPath }
    $c = Get-Command winget.exe -ErrorAction SilentlyContinue
    if (-not $c) { throw 'winget is not available on this PC.' }
    $c.Source
}

# Runs winget (read-only) and returns @{ Text; Rows }. Throws a plain sentence when winget fails.
function Get-WingetUpgrades([string]$WingetPath) {
    $w = Get-WingetExe $WingetPath
    $text = (& $w upgrade --include-unknown --accept-source-agreements --disable-interactivity 2>&1 | ForEach-Object { [string]$_ }) -join "`n"
    $code = $LASTEXITCODE
    $rows = @(ConvertFrom-WingetUpgradeText $text)
    if ($code -ne 0 -and -not $rows.Count) {
        $n = (Get-WingetExitInfo $code).Name
        if ($n -notin @('UPDATE_NOT_APPLICABLE', 'NOT_FOUND')) { throw (Get-WingetFailText $code 'Reading the update list') }
    }
    [pscustomobject]@{ Text = $text; Rows = $rows }
}

# Installed version of one package as winget sees it ($null when it is not installed).
function ConvertFrom-WingetListVersion([string]$Text, [string]$Id) {
    foreach ($t in @(ConvertFrom-WingetTables $Text)) {
        if ($t.Columns.Count -lt 3) { continue }
        foreach ($r in $t.Rows) { if ($r[1] -eq $Id) { return $r[2] } }
    }
    $null
}
function Get-WingetInstalledVersion([string]$Id, [string]$WingetPath) {
    if (-not (Test-WingetId $Id)) { throw "Not a valid package id: $Id" }
    $w = Get-WingetExe $WingetPath
    $text = (& $w list --id $Id --exact --accept-source-agreements --disable-interactivity 2>&1 | ForEach-Object { [string]$_ }) -join "`n"
    ConvertFrom-WingetListVersion $text $Id
}

# Honest outcome of one update, decided by reading the version back - never by the exit code alone.
# Result: Succeeded | Unchanged | Failed | Restart needed | Unverified
function Get-UpgradeOutcome([string]$Before, [string]$After, [string]$Available, $ExitCode) {
    $info = Get-WingetExitInfo $ExitCode
    $ok = ($info.Name -eq 'OK')
    $why = if ($ok) { '' } else { "$($info.Message) $($info.Fix)".Trim() }
    $mk = { param($r, $n) [pscustomobject]@{ Result = $r; Before = $Before; After = $(if ($null -eq $After) { '' } else { $After }); Available = $Available; ExitCode = $ExitCode; Hex = $info.Hex; Note = $n } }
    if ($null -eq $After -or $After -eq '') {
        return (& $mk 'Failed' $(if ($ok) { 'winget no longer lists the program after the update. Check it in Apps.' } else { $why }))
    }
    $moved = ($After -ne $Before)
    $unknownAfter = Test-WingetVersionUnknown $After
    if ($moved -and -not $unknownAfter) {
        $n = if ($After -ne $Available -and $Available) { "Now $After (winget offered $Available)." } else { '' }
        if (-not $ok) { $n = ("$n winget also reported: $($info.Message)").Trim() }
        return (& $mk 'Succeeded' $n)
    }
    if ($info.Name -eq 'REBOOT_TO_FINISH') { return (& $mk 'Restart needed' $why) }
    if (-not $ok) { return (& $mk 'Failed' $why) }
    if ($unknownAfter) { return (& $mk 'Unverified' 'winget reported success, but the installed version cannot be read, so the update cannot be confirmed. Open the program to check.') }
    & $mk 'Unchanged' 'winget reported success, but the installed version did not change.'
}
