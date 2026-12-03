#requires -Version 5.1
# Builds a zip of the application for sharing. Contains code and docs only: no logs,
# archives, settings, history, .git folder or built launcher. Nothing personal leaves this PC.
# Usage: powershell -ExecutionPolicy Bypass -File New-SharePackage.ps1 [-OutFolder <folder>]
param([string]$OutFolder = [Environment]::GetFolderPath('Desktop'))
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$version = ([regex]::Match((Get-Content -LiteralPath (Join-Path $root 'Engine\Common.ps1') -Raw), "PccVersion = '([^']+)'")).Groups[1].Value
$stage = Join-Path ([IO.Path]::GetTempPath()) ('pcc-share-' + [guid]::NewGuid().ToString('N'))
$target = Join-Path $stage 'PC-Control-Center'
New-Item -ItemType Directory -Path $target -Force | Out-Null
$excludedFolders = @('.git', 'Logs', 'Archives', 'Configuration', 'Inventory')
try {
    Get-ChildItem -LiteralPath $root -Recurse -File -Force | ForEach-Object {
        $rel = $_.FullName.Substring($root.Length).TrimStart([char]92)
        $parts = $rel.Split([char]92)
        if ($excludedFolders -contains $parts[0]) { return }
        if ($_.Extension -eq '.exe') { return }
        $dest = Join-Path $target $rel
        New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
        Copy-Item -LiteralPath $_.FullName -Destination $dest
    }
    New-Item -ItemType Directory -Path $OutFolder -Force | Out-Null
    $zip = Join-Path $OutFolder "PC-Control-Center-$version.zip"
    if (Test-Path -LiteralPath $zip) { throw "Already exists, not overwritten: $zip" }
    Compress-Archive -Path $target -DestinationPath $zip
    Write-Host "Created $zip"
} finally { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
