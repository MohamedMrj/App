#requires -Version 5.1
# Startup manager: lists programs that start with Windows and turns them off or on the way Task Manager
# does, by setting the "StartupApproved" flag. Nothing is deleted: the Run entry or shortcut stays,
# Windows just skips it. Re-enabling restores it. Machine-wide entries need administrator rights.
# ASCII-only on purpose.

$script:RunBase = 'Software\Microsoft\Windows\CurrentVersion\Run'
$script:ApprovedBase = 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved'

# One source = where entries live and where their enabled/disabled flag lives.
function Get-StartupSources([string]$UserHive = 'HKCU:\', [string]$MachineHive = 'HKLM:\', [string]$UserFolder = $null, [string]$CommonFolder = $null) {
    if (-not $UserFolder) { $UserFolder = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup' }
    if (-not $CommonFolder) { $CommonFolder = Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\StartUp' }
    @(
        [pscustomobject]@{ Scope = 'User'; Kind = 'Run'; Where = 'Your sign-in (registry)'; Path = (Join-Path $UserHive $script:RunBase); Approved = (Join-Path $UserHive ($script:ApprovedBase + '\Run')) }
        [pscustomobject]@{ Scope = 'Machine'; Kind = 'Run'; Where = 'All users (registry)'; Path = (Join-Path $MachineHive $script:RunBase); Approved = (Join-Path $MachineHive ($script:ApprovedBase + '\Run')) }
        [pscustomobject]@{ Scope = 'Machine'; Kind = 'Run32'; Where = 'All users, 32-bit (registry)'; Path = (Join-Path $MachineHive ('SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run')); Approved = (Join-Path $MachineHive ($script:ApprovedBase + '\Run32')) }
        [pscustomobject]@{ Scope = 'User'; Kind = 'Folder'; Where = 'Your Startup folder'; Path = $UserFolder; Approved = (Join-Path $UserHive ($script:ApprovedBase + '\StartupFolder')) }
        [pscustomobject]@{ Scope = 'Machine'; Kind = 'Folder'; Where = 'All users Startup folder'; Path = $CommonFolder; Approved = (Join-Path $MachineHive ($script:ApprovedBase + '\StartupFolder')) }
    )
}

# StartupApproved value: first byte even (02, 06) = enabled, odd (03) = disabled. No value = enabled.
function Test-StartupEnabled($Bytes) {
    if ($null -eq $Bytes -or $Bytes.Length -lt 1) { return $true }
    (([int]$Bytes[0]) -band 1) -eq 0
}

function New-StartupApprovedBytes([bool]$Enable) {
    $b = New-Object byte[] 12
    if ($Enable) { $b[0] = 2 } else { $b[0] = 3; [BitConverter]::GetBytes([DateTime]::UtcNow.ToFileTimeUtc()).CopyTo($b, 4) }
    , $b
}

# The program a command line starts (first token, quoted or not), for the publisher column.
function Get-CommandExecutable([string]$Command) {
    if (-not $Command) { return '' }
    $c = [Environment]::ExpandEnvironmentVariables($Command.Trim())
    if ($c.StartsWith('"')) { $e = $c.IndexOf('"', 1); if ($e -gt 1) { return $c.Substring(1, $e - 1) } }
    $m = [regex]::Match($c, '^(.+?\.(exe|bat|cmd|lnk|com))(\s|$)', 'IgnoreCase')
    if ($m.Success) { return $m.Groups[1].Value }
    ($c -split '\s+')[0]
}

function Get-StartupPublisher([string]$Exe) {
    try { if ($Exe -and (Test-Path -LiteralPath $Exe -PathType Leaf) -and $Exe -notmatch '\.lnk$') { return [string](Get-Item -LiteralPath $Exe).VersionInfo.CompanyName } } catch {}
    ''
}

function Get-StartupEntries($Sources = $null) {
    if (-not $Sources) { $Sources = Get-StartupSources }
    foreach ($s in $Sources) {
        $approved = $null
        if (Test-Path -LiteralPath $s.Approved) { $approved = Get-Item -LiteralPath $s.Approved }
        $items = @()
        if ($s.Kind -eq 'Folder') {
            if (Test-Path -LiteralPath $s.Path -PathType Container) {
                $items = @(Get-ChildItem -LiteralPath $s.Path -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' } | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Command = $_.FullName } })
            }
        } elseif (Test-Path -LiteralPath $s.Path) {
            $k = Get-Item -LiteralPath $s.Path
            $items = @($k.GetValueNames() | Where-Object { $_ } | ForEach-Object { [pscustomobject]@{ Name = $_; Command = [string]$k.GetValue($_, '', 'DoNotExpandEnvironmentNames') } })
        }
        foreach ($i in $items) {
            $bytes = $null
            if ($approved -and ($approved.GetValueNames() -contains $i.Name)) { $bytes = [byte[]]$approved.GetValue($i.Name) }
            $exe = Get-CommandExecutable $i.Command
            [pscustomobject]@{
                Name = $i.Name; Enabled = (Test-StartupEnabled $bytes); Status = $(if (Test-StartupEnabled $bytes) { 'On' } else { 'Off' })
                Where = $s.Where; Scope = $s.Scope; Kind = $s.Kind; Command = $i.Command; Publisher = (Get-StartupPublisher $exe)
                NeedsAdmin = ($s.Scope -eq 'Machine'); ApprovedPath = $s.Approved
            }
        }
    }
}

# Sets one entry on or off. The entry must exist exactly as listed (no wildcards, no new names).
function Set-StartupEntryState([string]$Scope, [string]$Kind, [string]$Name, [bool]$Enable, $Sources = $null) {
    if (-not $Sources) { $Sources = Get-StartupSources }
    $entry = @(Get-StartupEntries $Sources | Where-Object { $_.Scope -ceq $Scope -and $_.Kind -ceq $Kind -and $_.Name -ceq $Name }) | Select-Object -First 1
    if (-not $entry) { throw "No startup entry '$Name' found in that location." }
    if ($Scope -eq 'Machine') {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        if (-not (New-Object Security.Principal.WindowsPrincipal $id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Changing an all-users startup entry needs administrator rights.' }
    }
    if (-not (Test-Path -LiteralPath $entry.ApprovedPath)) { [void](New-Item -Path $entry.ApprovedPath -Force) }
    Set-ItemProperty -LiteralPath $entry.ApprovedPath -Name $Name -Value (New-StartupApprovedBytes $Enable) -Type Binary
    $after = @(Get-StartupEntries $Sources | Where-Object { $_.Scope -ceq $Scope -and $_.Kind -ceq $Kind -and $_.Name -ceq $Name }) | Select-Object -First 1
    if (-not $after -or $after.Enabled -ne $Enable) { throw "The change to '$Name' could not be verified." }
    $after
}
