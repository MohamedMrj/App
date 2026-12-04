#requires -Version 5.1
# Worker / elevated entry point for the Startup page: turn one startup entry on or off. Reversible.
[CmdletBinding()]param(
    [Parameter(Mandatory)][ValidateSet('Disable', 'Enable')][string]$Action,
    [Parameter(Mandatory)][ValidateSet('User', 'Machine')][string]$Scope,
    [Parameter(Mandatory)][ValidateSet('Run', 'Run32', 'Folder')][string]$Kind,
    [Parameter(Mandatory)][string]$Name
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\StartupManager.ps1"
$r = Set-StartupEntryState $Scope $Kind $Name ($Action -eq 'Enable')
Write-Host ("{0}: '{1}' is now {2}. Verified by reading it back. Nothing was deleted; use {3} to undo." -f $Action, $r.Name, $r.Status, $(if ($Action -eq 'Disable') { 'Turn on' } else { 'Turn off' }))
