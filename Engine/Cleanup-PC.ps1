#requires -Version 5.1
[CmdletBinding(SupportsShouldProcess=$true,ConfirmImpact='High')]
param([string]$Path,[switch]$Apply,[switch]$DashboardConfirmed)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\Common.ps1"
$root=Join-Path (Get-ManagementRoot) 'Logs\Audits'
if(-not (Test-Path -LiteralPath $root)){throw 'Run Audit-PC.ps1 first.'}
$latest=Get-ChildItem -LiteralPath $root -Directory | Where-Object {Test-Path -LiteralPath (Join-Path $_.FullName 'Complete.json')} | Sort-Object Name -Descending | Select-Object -First 1
if(-not $latest){throw 'No completed audit. Run Audit-PC.ps1 first.'}
$candidates=@(Import-Csv -LiteralPath (Join-Path $latest.FullName 'CleanupCandidates.csv'))
if(-not $Path){
    $candidates | Sort-Object {[long]$_.Bytes} -Descending | Format-Table Kind,GiB,Path -AutoSize
    Write-Host 'Preview only. For deletion, specify one exact candidate path and -Apply.'
    Write-Host 'Caches and temporary files are review-only. See Caches.csv and Report.html in the latest audit.'
    Write-Host "Audit: $($latest.FullName)"
    return
}
if(-not [IO.Path]::IsPathRooted($Path) -or $Path -notmatch '^[A-Za-z]:\\'){throw 'Supply a complete drive path.'}
$target=[IO.Path]::GetFullPath($Path).TrimEnd('\')
Assert-ExternalPath $target
$pccS=Get-PccSettings
$allowed=@(@($pccS.ActiveProjectRoots)+@($pccS.ExternalProjectRoots) | ForEach-Object { $_.TrimEnd('\')+'\' })
$ok=$false;foreach($p in $allowed){if($target.StartsWith($p,[StringComparison]::OrdinalIgnoreCase)){$ok=$true;break}}
if(-not $ok){throw 'Outside the approved project roots.'}
$parent=Split-Path -Parent $target
if($parent -match '\\(node_modules|\.venv|Library)(\\|$)'){throw 'Nested dependency directories are not supported. Choose the top-level project dependency folder.'}
$match=@($candidates | Where-Object Path -eq $target)
if($match.Count -ne 1){throw 'Target not found in latest audit. Run a fresh audit.'}
# Every ancestor must be a real directory, not a junction, symlink or mount point.
$dir=$target
while($dir){
    $entry=Get-Item -LiteralPath $dir -Force
    if(-not $entry.PSIsContainer -or (Test-Link $entry)){throw "Unsafe path component: $dir"}
    $next=Split-Path -Parent $dir;if($next -eq $dir){break};$dir=$next
}
$kind=Get-ProjectCandidate $target
if(-not $kind -or $kind -ne $match[0].Kind){throw 'Project markers no longer match the audited candidate.'}
if($kind -eq 'Node dependencies'){
    $locks=@('package-lock.json','npm-shrinkwrap.json','pnpm-lock.yaml','yarn.lock','bun.lock','bun.lockb')
    if(-not @($locks | Where-Object {Test-Path -LiteralPath (Join-Path $parent $_) -PathType Leaf}).Count){throw 'No package lockfile beside package.json. Preserve a reproducible lockfile first.'}
}
if($kind -eq 'Python environment'){
    if(-not ((Test-Path -LiteralPath (Join-Path $parent 'uv.lock')) -or (Test-Path -LiteralPath (Join-Path $parent 'poetry.lock')) -or (Test-Path -LiteralPath (Join-Path $parent 'requirements.txt')))){throw 'No supported dependency lockfile or requirements.txt beside the environment.'}
}
if($kind -eq 'Unity generated Library' -and (Get-Process -Name Unity -ErrorAction SilentlyContinue)){throw 'Close Unity before removing Library.'}
Write-Host "Candidate: $target ($kind; previous scan $($match[0].GiB) GiB)"
Write-Host 'Close related apps and back up any custom data. Deletion is permanent, not Recycle Bin. Lockfiles do not guarantee that all files can be recreated.'
if(-not $Apply){Write-Host 'Preview only. Add -Apply to proceed.';return}
if(-not $PSCmdlet.ShouldProcess($target,'Permanently remove one regeneratable project directory')){return}
if(-not $DashboardConfirmed -and (Read-Host 'Type the full candidate path exactly to confirm deletion') -cne $target){Write-Host 'Cancelled.';return}
$run=New-RunFolder (Join-Path (Get-ManagementRoot) 'Logs\Cleanup') 'Cleanup'
Save-Json ([pscustomobject]@{Path=$target;Kind=$kind;Started=(Get-Date).ToString('o')}) (Join-Path $run 'Request.json')
# Refuse trees containing reparse points, inaccessible entries or embedded Git metadata.
# Intentionally conservative: pnpm trees containing junctions must be managed manually.
$stack=New-Object 'System.Collections.Generic.Stack[string]';$stack.Push($target)
while($stack.Count -gt 0){
    $current=$stack.Pop();$item=Get-Item -LiteralPath $current -Force
    if(Test-Link $item){throw "Reparse point encountered: $current"}
    foreach($child in (Get-ChildItem -LiteralPath $current -Force -ErrorAction Stop)){
        if((Test-Link $child) -or $child.Name -eq '.git'){throw "Unsafe entry encountered: $($child.FullName)"}
        if($child.PSIsContainer){$stack.Push($child.FullName)}
    }
}
try{
    Remove-Item -LiteralPath $target -Recurse -Force -ErrorAction Stop
    Save-Json ([pscustomobject]@{Status='Removed';Finished=(Get-Date).ToString('o')}) (Join-Path $run 'Result.json')
    Write-Host "Removed: $target" -ForegroundColor Green
}catch{
    Save-Json ([pscustomobject]@{Status='Failed or partially removed';Error=$_.Exception.Message}) (Join-Path $run 'Result.json');throw
}
