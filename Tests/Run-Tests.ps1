#requires -Version 5.1
# Runs the automated tests with the in-box Pester 3.4 in Windows PowerShell 5.1.
# Nothing is installed. Tests use temporary folders only; they never touch
# %LOCALAPPDATA%\SystemManagement data or the external drive.
param([string]$TestName)
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -ne 'Desktop') { throw 'Run with Windows PowerShell 5.1 (powershell.exe), the runtime the application uses.' }
Import-Module Pester -RequiredVersion 3.4.0 -ErrorAction Stop
$params = @{ Path = $PSScriptRoot; PassThru = $true }
if ($TestName) { $params.TestName = $TestName }
$r = Invoke-Pester @params
if ($r.FailedCount -gt 0) { exit 1 }
