#requires -Version 5.1
# Worker entry point: Packages page -> Update / Uninstall one package. The dashboard has already
# shown a preview and asked for confirmation. The command is rebuilt and re-validated here from
# the row's fields, so nothing typed by the UI can become a command line.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Update', 'Uninstall')][string]$Action,
    [Parameter(Mandatory)][string]$Ecosystem, [Parameter(Mandatory)][string]$Name, [string]$Version = '',
    [Parameter(Mandatory)][string]$Scope, [string]$Owner = '', [Parameter(Mandatory)][string]$Location, [Parameter(Mandatory)][string]$Folder,
    [string]$ResultFolder
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Common.ps1"
. "$PSScriptRoot\DevStorage.ps1"
. "$PSScriptRoot\DevCaches.ps1"
. "$PSScriptRoot\Packages.ps1"
. "$PSScriptRoot\PackageActions.ps1"
$say = { param($m) Write-Host ("{0}  {1}" -f (Get-Date -Format 'HH:mm:ss'), $m) }
$row = [pscustomobject]@{ Ecosystem = $Ecosystem; Name = $Name; Version = $Version; Scope = $Scope; Owner = $Owner; Location = $Location; Folder = $Folder }
& $say ("{0} {1} ({2}, {3})" -f $Action, $Name, $Ecosystem, $Scope)
$r = Invoke-PackageAction -Row $row -Action $Action -Progress $say
if ($ResultFolder) { Save-Json @($r) (Join-Path $ResultFolder 'PackageAction.json') }
& $say ("{0}: {1}" -f $r.Outcome, $r.Detail)
if ($r.Outcome -eq 'Failed' -or $r.Outcome -eq 'Refused') { throw ("Package {0} did not complete: {1}" -f $Action.ToLower(), $r.Detail) }
