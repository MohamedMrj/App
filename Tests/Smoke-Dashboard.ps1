#requires -Version 5.1
# UI smoke test: opens the real dashboard (read-only views only), exercises
# every page's contextual help, project/archive views, report views, audit
# comparisons, handbook search, KPIs, charts and the attention list, then
# closes. No operation is started.
# -Screenshots <folder>: also saves a PNG of every page in light and dark theme
# (the saved theme preference is restored afterwards).
param([string]$Screenshots, [switch]$FreshInstall)
$ErrorActionPreference = 'Stop'
# -FreshInstall: run against an empty, temporary LOCALAPPDATA (what a new user on another PC sees).
$realLocal = $env:LOCALAPPDATA
if ($FreshInstall) { $env:LOCALAPPDATA = Join-Path ([IO.Path]::GetTempPath()) ('pcc-fresh-' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $env:LOCALAPPDATA | Out-Null }
$result = Join-Path $env:TEMP ('pcc-smoke-' + [guid]::NewGuid().ToString('N') + '.txt')
$dash = Join-Path (Split-Path -Parent $PSScriptRoot) 'Dashboard.ps1'
$env:PCC_SMOKE_RESULT = $result
if ($Screenshots) { New-Item -ItemType Directory -Path $Screenshots -Force | Out-Null; $env:PCC_SMOKE_SHOTS = (Resolve-Path $Screenshots).Path }
# The smoke test switches theme and advanced mode, which saves settings: put the user's file back afterwards.
$settingsFile = Join-Path $env:LOCALAPPDATA 'SystemManagement\Configuration\Settings.json'
$settingsBackup = if (Test-Path -LiteralPath $settingsFile) { [IO.File]::ReadAllBytes($settingsFile) } else { $null }
try {
    $p = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList @('-NoLogo','-NoProfile','-STA','-ExecutionPolicy','Bypass','-File',"`"$dash`"") -PassThru
    if (-not $p.WaitForExit(240000)) { $p.Kill(); throw 'Dashboard did not close within 4 minutes.' }
} finally { Remove-Item Env:\PCC_SMOKE_RESULT -ErrorAction SilentlyContinue; Remove-Item Env:\PCC_SMOKE_SHOTS -ErrorAction SilentlyContinue
    if ($null -ne $settingsBackup) { [IO.File]::WriteAllBytes($settingsFile, $settingsBackup) } elseif (Test-Path -LiteralPath $settingsFile) { Remove-Item -LiteralPath $settingsFile }
}
if (-not (Test-Path $result)) { throw "Dashboard exited (code $($p.ExitCode)) without writing a smoke result." }
if ($FreshInstall) { $fresh = $env:LOCALAPPDATA; $env:LOCALAPPDATA = $realLocal; Remove-Item -LiteralPath $fresh -Recurse -Force -ErrorAction SilentlyContinue }
$lines = [IO.File]::ReadAllLines($result, [Text.Encoding]::UTF8); Remove-Item $result
$lines
if (@($lines | Where-Object { $_ -match ' FAIL ' }).Count) { exit 1 }
