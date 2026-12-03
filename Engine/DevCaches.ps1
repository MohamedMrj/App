#requires -Version 5.1
# Developer cache clean-up through each tool's OWN official command (allowlist below).
# Preview is read-only. Nothing is ever deleted by this app directly: the tool decides what
# is removed, and every cache is rebuilt by the tool on demand (the cost is a re-download).
# ASCII-only on purpose (PS 5.1 reads BOM-less files as ANSI).

# Fixed allowlist. Each entry: how to find the tool, how to ask it where its cache is,
# and the official clean-up command. No user-supplied text ever reaches a command line.
function Get-DevCacheTools {
    @(
        [pscustomobject]@{ Id = 'uv';    Name = 'uv (Python packages)';      Exe = 'uv.exe';     DirArgs = @('cache','dir');          CleanArgs = @('cache','clean');          Note = 'Python packages are downloaded again when needed.' }
        [pscustomobject]@{ Id = 'npm';   Name = 'npm (JavaScript packages)'; Exe = 'npm.cmd';    DirArgs = @('config','get','cache'); CleanArgs = @('cache','clean','--force'); Note = 'Packages are downloaded again when needed.' }
        [pscustomobject]@{ Id = 'pnpm';  Name = 'pnpm store (unused only)';  Exe = 'pnpm.cmd';   DirArgs = @('store','path');         CleanArgs = @('store','prune');          Note = 'Removes only packages that no project uses any more.' }
        [pscustomobject]@{ Id = 'pip';   Name = 'pip (Python packages)';     Exe = 'pip.exe';    DirArgs = @('cache','dir');          CleanArgs = @('cache','purge');          Note = 'Packages are downloaded again when needed.' }
        [pscustomobject]@{ Id = 'nuget'; Name = 'NuGet (.NET packages)';     Exe = 'dotnet.exe'; DirArgs = @('nuget','locals','global-packages','--list'); CleanArgs = @('nuget','locals','all','--clear'); Note = 'Packages are restored again when you build.' }
    )
}

function Resolve-DevToolExe([string]$Exe) {
    $c = Get-Command $Exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { $c.Source } else { '' }
}

# Runs a tool with fixed arguments; returns text and exit code. Never throws on stderr.
function Invoke-DevTool([string]$ExePath, [string[]]$ToolArgs, [int]$TimeoutSec = 120, [string]$WorkDir = '') {
    $psi = New-Object Diagnostics.ProcessStartInfo
    if ($ExePath -match '\.(cmd|bat)$') { $psi.FileName = $env:ComSpec; $psi.Arguments = '/c ""' + $ExePath + '" ' + ($ToolArgs -join ' ') + '"' }
    else { $psi.FileName = $ExePath; $psi.Arguments = ($ToolArgs -join ' ') }
    if ($WorkDir) { $psi.WorkingDirectory = $WorkDir }
    $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
    $p = [Diagnostics.Process]::Start($psi)
    $so = $p.StandardOutput.ReadToEndAsync(); $se = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($TimeoutSec * 1000)) { try { $p.Kill() } catch { }; return [pscustomobject]@{ Code = -1; Text = 'Timed out.'; TimedOut = $true } }
    [pscustomobject]@{ Code = $p.ExitCode; Text = (($so.Result + "`n" + $se.Result).Trim()); TimedOut = $false }
}

# Read-only: which tools exist, where their cache is, how big it is.
function Get-DevCachePlan {
    param($Tools = (Get-DevCacheTools), [scriptblock]$Progress)
    foreach ($t in $Tools) {
        $exe = Resolve-DevToolExe $t.Exe
        $row = [ordered]@{ Id = $t.Id; Name = $t.Name; Found = [bool]$exe; Exe = $exe; CacheDir = ''; Bytes = [long]0; Command = ($t.Exe + ' ' + ($t.CleanArgs -join ' ')); Note = $t.Note; Status = 'Not installed' }
        if ($exe) {
            if ($Progress) { & $Progress "Checking $($t.Name)" }
            $r = Invoke-DevTool $exe $t.DirArgs 30
            $dir = ''
            if ($r.Code -eq 0) {
                $line = $r.Text -split "`r?`n" | Where-Object { $_ -match '[A-Za-z]:\\' } | Select-Object -Last 1
                if ($line) { $dir = ([regex]::Match([string]$line, '[A-Za-z]:\\.*$')).Value.Trim() }
            }
            if ($dir -and [IO.Directory]::Exists($dir)) {
                $m = Measure-DevFolder -Path $dir
                $row.CacheDir = $dir; $row.Bytes = $m.Bytes
                $row.Status = if ($m.Truncated -or $m.Errors) { 'Partial size' } else { 'Ready' }
            } else { $row.Status = 'Cache folder not found' }
        }
        [pscustomobject]$row
    }
}

# Runs the official clean command for the chosen ids only. Reports before/after honestly.
function Invoke-DevCacheClean {
    param([Parameter(Mandatory)][string[]]$Ids, $Tools = (Get-DevCacheTools), [scriptblock]$Progress)
    foreach ($id in $Ids) {
        $t = @($Tools | Where-Object { $_.Id -eq $id })
        if ($t.Count -ne 1) { [pscustomobject]@{ Id = $id; Outcome = 'Refused'; FreedBytes = [long]0; Detail = 'Not an approved tool.' }; continue }
        $t = $t[0]
        $exe = Resolve-DevToolExe $t.Exe
        if (-not $exe) { [pscustomobject]@{ Id = $id; Outcome = 'Skipped'; FreedBytes = [long]0; Detail = 'Tool not installed.' }; continue }
        $plan = @(Get-DevCachePlan -Tools @($t))[0]
        if (-not $plan.CacheDir) { [pscustomobject]@{ Id = $id; Outcome = 'Skipped'; FreedBytes = [long]0; Detail = 'Cache folder not found.' }; continue }
        if ($Progress) { & $Progress "Running: $($plan.Command)" }
        $r = Invoke-DevTool $exe $t.CleanArgs 600
        $after = (Measure-DevFolder -Path $plan.CacheDir).Bytes
        $freed = [long][Math]::Max(0, $plan.Bytes - $after)
        $outcome = if ($r.TimedOut -or $r.Code -ne 0) { 'Failed' } else { 'Succeeded' }
        $detail = if ($r.Text.Length -gt 400) { $r.Text.Substring(0, 400) } else { $r.Text }
        [pscustomobject]@{ Id = $id; Outcome = $outcome; FreedBytes = $freed; Detail = $detail }
    }
}
