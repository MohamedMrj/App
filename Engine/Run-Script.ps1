#requires -Version 5.1
# Worker / elevated-console entry point for the Scripts page: runs ONE catalog script by id.
[CmdletBinding()]param([Parameter(Mandatory)][string]$Id, [switch]$Transcript, [string]$ResultFolder)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Scripts.ps1"
if ($Transcript) {
    $log = Join-Path (Get-ScriptsLogDir) ("{0}-{1}.txt" -f $Id, (Get-Date -Format 'yyyyMMdd-HHmmss'))
    try { Start-Transcript -LiteralPath $log | Out-Null } catch {}
}
try { Invoke-CatalogScript $Id $ResultFolder }
finally { if ($Transcript) { try { Stop-Transcript | Out-Null } catch {} } }
