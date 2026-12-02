#requires -Version 5.1
# UI smoke test: opens the real dashboard (read-only views only), exercises
# every tab's contextual help, project/archive views, report views, audit
# comparisons and handbook search, then closes. No operation is started.
$ErrorActionPreference = 'Stop'
$result = Join-Path $env:TEMP ('pcc-smoke-' + [guid]::NewGuid().ToString('N') + '.txt')
$dash = Join-Path (Split-Path -Parent $PSScriptRoot) 'Dashboard.ps1'
$env:PCC_SMOKE_RESULT = $result
$p = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList @('-NoLogo','-NoProfile','-STA','-ExecutionPolicy','Bypass','-File',"`"$dash`"") -PassThru -WindowStyle Minimized
if (-not $p.WaitForExit(180000)) { $p.Kill(); throw 'Dashboard did not close within 3 minutes.' }
Remove-Item Env:\PCC_SMOKE_RESULT
if (-not (Test-Path $result)) { throw "Dashboard exited (code $($p.ExitCode)) without writing a smoke result." }
$lines = Get-Content $result; Remove-Item $result
$lines
if (@($lines | Where-Object { $_ -match ' FAIL ' }).Count) { exit 1 }
