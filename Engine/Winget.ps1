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
