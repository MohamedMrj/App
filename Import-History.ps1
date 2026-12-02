#requires -Version 5.1
$ErrorActionPreference='Stop'
. "$PSScriptRoot\Engine\Common.ps1"
if(-not (Test-ExternalDrive)){throw 'Connect the expected Seagate D: and retry.'}
$dest=Get-ManagementRoot
$source='D:\SystemManagement'
if(-not (Test-Path -LiteralPath $source)){throw 'Previous SystemManagement folder not found.'}
foreach($category in @('Audits','Installations','Cleanup','Dashboard')){
    $from=Join-Path $source ('Logs\'+$category); $to=Join-Path $dest ('Logs\'+$category)
    New-Item -ItemType Directory -Path $to -Force | Out-Null
    if(-not (Test-Path -LiteralPath $from)){continue}
    foreach($run in @(Get-ChildItem -LiteralPath $from -Directory)){
        if(Test-Link $run){continue}
        $target=Join-Path $to $run.Name
        if(Test-Path -LiteralPath $target){continue}
        # Never publish a partly copied run. Reject reparse points before copying.
        $unsafe=$false
        foreach($item in @(Get-ChildItem -LiteralPath $run.FullName -Recurse -Force -ErrorAction Stop)){if(Test-Link $item){$unsafe=$true;break}}
        if($unsafe){Write-Warning "Skipped linked run: $($run.Name)";continue}
        $stage=Join-Path $to ('.import-'+[guid]::NewGuid().ToString('N'))
        Copy-Item -LiteralPath $run.FullName -Destination $stage -Recurse -ErrorAction Stop
        Move-Item -LiteralPath $stage -Destination $target -ErrorAction Stop
        Write-Output "Imported $category/$($run.Name)"
    }
}
foreach($rel in @('Configuration\AuditLabels.json','Configuration\DevelopmentPaths.json','Inventory\Initial-Applications.txt','Inventory\Initial-Applications.json','Inventory\Initial-Storage.csv')){
    $from=Join-Path $source $rel; $to=Join-Path $dest $rel
    if((Test-Path -LiteralPath $from -PathType Leaf) -and -not (Test-Path -LiteralPath $to)){Copy-Item -LiteralPath $from -Destination $to}
}
Write-Output 'History import finished. Original external files are unchanged; existing local runs are not overwritten.'
