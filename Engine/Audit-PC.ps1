#requires -Version 5.1
# v1.1: explicitly enumerate JSON snapshot arrays in Windows PowerShell 5.1.
# v1.3: -LocalOnly scans C: only (quick audit); scope is recorded in Complete.json.
[CmdletBinding()]
param([ValidateRange(1,10000)][int]$LargeFileMB=500,[switch]$OpenReport,[switch]$LocalOnly,[string]$ReportRoot=(Join-Path $env:LOCALAPPDATA 'SystemManagement\Logs\Audits'))
$ErrorActionPreference='Stop'
. "$PSScriptRoot\Common.ps1"
$run=New-RunFolder $ReportRoot 'Audit'
$previous=Get-ChildItem -LiteralPath $ReportRoot -Directory | Where-Object { $_.FullName -ne $run -and (Test-Path -LiteralPath (Join-Path $_.FullName 'Complete.json')) } | Sort-Object Name -Descending | Select-Object -First 1
$drives=@(Get-DriveSnapshot -LocalOnly:$LocalOnly); $apps=@(Get-AppSnapshot)
Save-Json $drives (Join-Path $run 'Drives.json'); Save-Json $apps (Join-Path $run 'Apps.json')
$totals=@{}; $large=New-Object 'System.Collections.Generic.List[object]'; $candidates=New-Object 'System.Collections.Generic.List[object]'; $issues=New-Object 'System.Collections.Generic.List[string]'
$skipped=0; $count=0
$pccSettings=Get-PccSettings; $devRoot=$pccSettings.DevRoot; $extLetter=$pccSettings.ExternalDrive.Letter
$projectRoots=@(@($devRoot)+@($pccSettings.ExternalProjectRoots) | ForEach-Object { $_.TrimEnd('\')+'\' })
foreach($drive in @($drives | ForEach-Object {$_.Drive})) {
    if($drive -eq $extLetter -and -not (Test-ExternalDrive -NoCache)){throw 'External drive disconnected before scanning; audit incomplete.'}
    $root="${drive}:\"; $stack=New-Object 'System.Collections.Generic.Stack[object]'
    $stack.Push(@{Path=$root;Exit=$false})
    Write-Host "Scanning $root (read-only; may take time on HDD)" -ForegroundColor Cyan
    while($stack.Count -gt 0){
        $frame=$stack.Pop(); $p=[string]$frame.Path
        if($frame.Exit){
            $parent=Split-Path -Parent $p
            if($parent -and $totals.ContainsKey($parent)){$totals[$parent]+=$totals[$p]}
            continue
        }
        $totals[$p]=[long]0
        $stack.Push(@{Path=$p;Exit=$true})
        try{$items=@(Get-ChildItem -LiteralPath $p -Force -ErrorAction Stop)}catch{$issues.Add("$p : $($_.Exception.Message)");continue}
        foreach($item in $items){
            if(Test-Link $item){$skipped++;continue}
            if($item.PSIsContainer){$stack.Push(@{Path=$item.FullName;Exit=$false});continue}
            $n=[long]$item.Length; $totals[$p]+=$n; $count++
            if($n -ge ([long]$LargeFileMB*1MB)){$large.Add([pscustomobject]@{Path=$item.FullName;Bytes=$n;GiB=[math]::Round($n/1GB,3)})}
        }
    }
}
if(@($drives | Where-Object {$_.Drive -eq $extLetter}).Count -and -not (Test-ExternalDrive -NoCache)){throw 'External drive disconnected during scan; audit incomplete.'}
# Roots and app/cache paths, plus top directories. Parent and child totals overlap.
$folders=@(foreach($p in $totals.Keys){[pscustomobject]@{Path=$p;Bytes=[long]$totals[$p];GiB=[math]::Round($totals[$p]/1GB,3)}})
foreach($f in $folders){
    $inside=$false; foreach($r in $projectRoots){if($f.Path.StartsWith($r,[StringComparison]::OrdinalIgnoreCase)){$inside=$true;break}}
    if($inside -and (Split-Path -Leaf $f.Path) -in @('node_modules','.venv','Library') -and (Split-Path -Parent $f.Path) -notmatch '\\(node_modules|\.venv|Library)(\\|$)'){
        $kind=Get-ProjectCandidate $f.Path
        if($kind){$candidates.Add([pscustomobject]@{Path=$f.Path;Kind=$kind;GiB=$f.GiB;Bytes=$f.Bytes})}
    }
}
$cachePaths=@("$devRoot\Caches","$devRoot\SDKs","$devRoot\Environments","$devRoot\AIModels",$env:TEMP,$env:LOCALAPPDATA,$env:APPDATA,(Join-Path $env:SystemDrive 'ProgramData'),"${extLetter}:\Development\Caches","${extLetter}:\Development\AIModels","${extLetter}:\Development\SDKs","${extLetter}:\Development\WSL","${extLetter}:\Development\Containers",(Join-Path $env:USERPROFILE '.nuget'),(Join-Path $env:USERPROFILE '.gradle'),(Join-Path $env:USERPROFILE '.vscode'))
$caches=@(foreach($p in ($cachePaths | Select-Object -Unique)){if($p -and $totals.ContainsKey($p)){[pscustomobject]@{Path=$p;GiB=[math]::Round($totals[$p]/1GB,3);Bytes=[long]$totals[$p]}}})
$folders | Sort-Object Bytes -Descending | Export-Csv (Join-Path $run 'Folders.csv') -NoTypeInformation -Encoding UTF8
$large | Sort-Object Bytes -Descending | Export-Csv (Join-Path $run 'LargeFiles.csv') -NoTypeInformation -Encoding UTF8
if($candidates.Count){$candidates | Sort-Object Bytes -Descending | Export-Csv (Join-Path $run 'CleanupCandidates.csv') -NoTypeInformation -Encoding UTF8}else{'"Path","Kind","GiB","Bytes"' | Set-Content (Join-Path $run 'CleanupCandidates.csv') -Encoding UTF8}
$caches | Export-Csv (Join-Path $run 'Caches.csv') -NoTypeInformation -Encoding UTF8
$issues | Set-Content (Join-Path $run 'ScanIssues.txt') -Encoding UTF8
$delta=@(); $appChanges=@(); $growth=@(); $comparison='First completed audit (baseline).'
if($previous){
    $comparison="Compared with $($previous.Name); only folders observed in both scans are compared. Offline drives are omitted."
    $oldDrives=@(Read-SnapshotRows (Join-Path $previous.FullName 'Drives.json') 'Drive')
    $delta=@(foreach($d in $drives){$o=$oldDrives | Where-Object { $_.Drive -eq $d.Drive } | Select-Object -First 1;if($o){[pscustomobject]@{Drive=$d.Drive;UsedChangeGiB=[math]::Round(($d.UsedBytes-$o.UsedBytes)/1GB,3)}}})
    $oldApps=@(Read-SnapshotRows (Join-Path $previous.FullName 'Apps.json') 'Id')
    $appChanges=@(Get-AppChanges $oldApps $apps)
    $oldFolders=@{}; foreach($f in (Import-Csv (Join-Path $previous.FullName 'Folders.csv'))){$oldFolders[$f.Path]=[long]$f.Bytes}
    $growth=@(foreach($f in $folders){if(-not $oldFolders.ContainsKey($f.Path)){continue};$old=$oldFolders[$f.Path];$diff=$f.Bytes-$old;if([math]::Abs($diff) -ge 100MB){[pscustomobject]@{Path=$f.Path;ChangeGiB=[math]::Round($diff/1GB,3);ChangeBytes=$diff}}})
}
$delta | Export-Csv (Join-Path $run 'DriveChanges.csv') -NoTypeInformation -Encoding UTF8
$appChanges | Export-Csv (Join-Path $run 'AppChanges.csv') -NoTypeInformation -Encoding UTF8
$growth | Sort-Object ChangeBytes -Descending | Export-Csv (Join-Path $run 'FolderChanges.csv') -NoTypeInformation -Encoding UTF8
function Section([string]$Title,$Rows){
    "<h2>$Title</h2>"
    if(@($Rows).Count -gt 0){$Rows | ConvertTo-Html -Fragment}else{'<p>No entries.</p>'}
}
$body=@(
    '<h1>PC storage audit</h1>'
    ('<p>Scanned drives: '+(($drives | ForEach-Object {$_.Drive}) -join ', ') + '. Offline drives are not scanned.</p>')
    '<p>Local report. Paths may contain personal information. Folder sizes are logical bytes; overlapping totals, hardlinks, compression and skipped files mean they cannot be reconciled exactly to volume usage.</p>'
    "<p>$comparison | Files scanned: $count | Reparse entries skipped: $skipped | Scan errors: $($issues.Count)</p>"
    (Section 'Drive usage (GiB)' @($drives | Select-Object Drive,Label,@{N='Used';E={[math]::Round($_.UsedBytes/1GB,2)}},@{N='Free';E={[math]::Round($_.FreeBytes/1GB,2)}}))
    (Section 'Drive changes' $delta)
    (Section 'Largest folders (overlapping)' @($folders | Sort-Object Bytes -Descending | Select-Object -First 50 Path,GiB))
    (Section 'Largest files' @($large | Sort-Object Bytes -Descending | Select-Object -First 60 Path,GiB))
    (Section 'Cache and application data locations (review only)' $caches)
    (Section 'Project cleanup candidates (not automatically safe)' @($candidates | Sort-Object Bytes -Descending))
    (Section 'Largest folder growth' @($growth | Sort-Object ChangeBytes -Descending | Select-Object -First 40 Path,ChangeGiB))
    (Section 'Installed app changes' $appChanges)
    (Section 'Installed applications' @($apps | Sort-Object Name | Select-Object Name,Version,Location,Type))
    '<p>CSV/JSON files and scan issues are stored beside this report. Inventory is registry + current-user Appx only, not a complete list of portable apps or packages.</p>'
)
$css='<style>body{font:15px Segoe UI,Arial;margin:36px;color:#182230;background:#f6f8fb}h1{font-size:30px}h2{margin-top:32px;font-size:20px}table{border-collapse:collapse;width:100%;background:white;table-layout:auto}th,td{padding:9px;text-align:left;border-bottom:1px solid #dce3eb;overflow-wrap:anywhere}th{background:#e8eef5}p{max-width:1000px;line-height:1.6}</style>'
$report=Join-Path $run 'Report.html'
ConvertTo-Html -Title 'PC storage audit' -Head $css -Body ($body -join "`n") | Set-Content -LiteralPath $report -Encoding UTF8
Save-Json ([pscustomobject]@{Completed=(Get-Date).ToString('o');Files=$count;SkippedLinks=$skipped;ScanErrors=$issues.Count;Scope=$(if($LocalOnly){'Local'}else{'Full'});Drives=(($drives | ForEach-Object {$_.Drive}) -join '+');Version=$script:PccVersion}) (Join-Path $run 'Complete.json')
Write-Host "Report: $report" -ForegroundColor Green
if($OpenReport){Start-Process $report}
