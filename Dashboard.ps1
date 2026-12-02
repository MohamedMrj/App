#requires -Version 5.1
# PC Control Center v1.2.0 - local Windows Forms UI, no network listener or resident service.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$root = Join-Path $env:LOCALAPPDATA 'SystemManagement'
$engine = Join-Path $PSScriptRoot 'Engine'
. "$engine\Common.ps1"
function Alert([string]$message) { [void][Windows.Forms.MessageBox]::Show($message,'PC Control Center','OK','Information') }
function Ask([string]$message) { [Windows.Forms.MessageBox]::Show($message,'Confirm operation','YesNo','Warning','Button2') -eq [Windows.Forms.DialogResult]::Yes }
function Require-Drive {
    if(-not (Test-Path -LiteralPath $root)){throw 'Local management workspace unavailable.'}
}
$script:task = $null
$script:selectedAudit = $null
$script:reports = @()
$script:auditNames = @{}
$script:refreshingReports = $false
$script:busyButtons = New-Object 'System.Collections.Generic.List[System.Windows.Forms.Control]'
$bg = [Drawing.Color]::FromArgb(242,245,249)
$ink = [Drawing.Color]::FromArgb(28,42,59)
$blue = [Drawing.Color]::FromArgb(29,91,157)
$font = New-Object Drawing.Font('Segoe UI',10)
$form = New-Object Windows.Forms.Form
$form.Text = 'PC Control Center 1.2.0 | SystemManagement'
$form.Size = New-Object Drawing.Size(1250,830)
$form.MinimumSize = New-Object Drawing.Size(1020,680)
$form.StartPosition = 'CenterScreen'
$form.Font = $font
$form.BackColor = $bg
$form.ForeColor = $ink
$form.AutoScaleMode = 'Dpi'
function Panel-Flow([string]$direction='LeftToRight') {
    $p = New-Object Windows.Forms.FlowLayoutPanel
    $p.FlowDirection = $direction; $p.WrapContents = $true; $p.AutoSize = $true
    $p.AutoSizeMode = 'GrowAndShrink'; $p.Padding = New-Object Windows.Forms.Padding(8)
    $p
}
function Text-Label([string]$text,[int]$size=10,[bool]$bold=$false) {
    $l = New-Object Windows.Forms.Label
    $l.Text = $text; $l.AutoSize = $true; $l.ForeColor=$ink
    $style = if($bold){[Drawing.FontStyle]::Bold}else{[Drawing.FontStyle]::Regular}
    $l.Font = New-Object Drawing.Font('Segoe UI',$size,$style)
    $l.Margin = New-Object Windows.Forms.Padding(8,8,8,6)
    $l
}
function Btn($parent,[string]$text,[scriptblock]$action,[bool]$lock=$true) {
    $b=New-Object Windows.Forms.Button
    $b.Text=$text; $b.AutoSize=$true; $b.MinimumSize=New-Object Drawing.Size(120,36)
    $b.FlatStyle='Flat'; $b.FlatAppearance.BorderSize=0; $b.BackColor=$blue; $b.ForeColor=[Drawing.Color]::White
    $b.Margin=New-Object Windows.Forms.Padding(4); $b.Padding=New-Object Windows.Forms.Padding(8,0,8,0)
    $b.Tag=$action
    $b.Add_Click({param($sender,$eventArgs) try { & $sender.Tag } catch { Alert $_.Exception.Message }})
    $parent.Controls.Add($b)
    if($lock){$script:busyButtons.Add($b)}
    $b
}
function Box-Input($parent,[int]$width,[string]$text='') {
    $b=New-Object Windows.Forms.TextBox; $b.Width=$width; $b.Text=$text
    $b.Margin=New-Object Windows.Forms.Padding(5,9,5,4); $parent.Controls.Add($b); $b
}
function Grid-New {
    $g=New-Object Windows.Forms.DataGridView
    $g.Dock='Fill'; $g.ReadOnly=$true; $g.AllowUserToAddRows=$false; $g.AllowUserToDeleteRows=$false
    $g.AllowUserToResizeRows=$false; $g.RowHeadersVisible=$false; $g.MultiSelect=$false
    $g.SelectionMode='FullRowSelect'; $g.BackgroundColor=[Drawing.Color]::White
    $g.BorderStyle='None'; $g.AutoSizeColumnsMode='Fill'; $g.AutoSizeRowsMode='None'
    $g.RowTemplate.Height=27; $g.AlternatingRowsDefaultCellStyle.BackColor=$bg
    $g
}
function Fill-Grid($grid,$rows,[string[]]$cols,[int]$limit=1000) {
    $grid.SuspendLayout()
    try {
        $grid.Rows.Clear(); $grid.Columns.Clear()
        foreach($c in $cols){[void]$grid.Columns.Add($c,$c); if($c -match 'Path|Location|Name|Report'){$grid.Columns[$c].FillWeight=260}}
        foreach($r in ($rows | Select-Object -First $limit)) {
            $cells = [string[]]@(foreach($c in $cols){if($r.PSObject.Properties[$c]){[string]$r.$c}else{''}})
            $index=$grid.Rows.Add()
            for($i=0;$i -lt $cells.Count;$i++){$grid.Rows[$index].Cells[$i].Value=$cells[$i]}
        }
        $grid.ClearSelection()
    } finally { $grid.ResumeLayout() }
}
function Open-Local([string]$path) { Assert-ExternalPath $path; if(-not (Test-Path -LiteralPath $path)){throw "Not found: $path"}; Invoke-Item -LiteralPath $path }
function Read-CsvSafe([string]$path) { if(Test-Path -LiteralPath $path){Import-Csv -LiteralPath $path} }
function Quote-PS([string]$s) { "'" + $s.Replace("'","''") + "'" }
function Set-Busy([bool]$busy) { foreach($b in $script:busyButtons){$b.Enabled=-not $busy} }
# Use a child Windows PowerShell 5.1 process to keep the dashboard responsive.
# User strings are quoted as PowerShell literals, never interpreted as commands.
function Start-Task([string]$label,[string]$command) {
    Require-Drive
    if($null -ne $script:task){throw 'Another operation is already running.'}
    $dir=New-RunFolder (Join-Path $root 'Logs\Dashboard') 'Task'
    $out=Join-Path $dir 'Output.txt'; $err=Join-Path $dir 'Errors.txt'
    $completion=Join-Path $dir 'WorkerExitCode.txt'
    # The marker is written only after the operation returns or throws. It is
    # independent of the occasionally unavailable Start-Process ExitCode property.
    $prefix=@'
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$workerCode = 1
try {
    & {
'@
    $suffix=@'
    } 6>&1
    $workerCode = 0
} catch {
    [Console]::Error.WriteLine($_.ToString())
    [Console]::Error.WriteLine($_.ScriptStackTrace)
} finally {
    [IO.File]::WriteAllText(__COMPLETION_PATH__, [string]$workerCode)
}
exit $workerCode
'@
    $suffix=$suffix.Replace('__COMPLETION_PATH__',(Quote-PS $completion))
    $wrapper=$prefix + "`r`n" + $command + "`r`n" + $suffix
    $encoded=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($wrapper))
    $exe=Join-Path $PSHOME 'powershell.exe'
    $proc=Start-Process -FilePath $exe -ArgumentList @('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-EncodedCommand',$encoded) -RedirectStandardOutput $out -RedirectStandardError $err -WindowStyle Hidden -PassThru
    # Retain the process handle where available to improve ExitCode reliability.
    try { $null=$proc.Handle } catch { }
    $script:task=[pscustomobject]@{Process=$proc;Label=$label;Output=$out;Error=$err;Folder=$dir;Elevated=$false;Completion=$completion}
    Set-Busy $true; $status.Text="Running: $label"; $activity.Text="Starting $label..."; $tabs.SelectedTab=$activityTab
}
function Start-Optimize([bool]$apply) {
    Require-Drive
    if($null -ne $script:task){throw 'Another operation is already running.'}
    if($apply -and -not (Ask 'Windows optimization was already performed. Reapply the default changes? The original restore-point safeguard remains enabled. No OneDrive or Xbox removal flags are added.')){return}
    $command='& ' + (Quote-PS (Join-Path $engine 'Optimize-Windows.ps1'))
    if($apply){$command+=' -Apply'}
    $command+='; Write-Host "Review the output before closing."; Read-Host "Press Enter to close"'
    $encoded=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
    $proc=Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList @('-NoLogo','-NoProfile','-ExecutionPolicy','Bypass','-EncodedCommand',$encoded) -Verb RunAs -PassThru
    $script:task=[pscustomobject]@{Process=$proc;Label='Windows optimization (external console)';Output='';Error='';Folder=(Join-Path $env:LOCALAPPDATA 'WindowsOptimization');Elevated=$true}
    Set-Busy $true; $status.Text='Windows optimization console opened'; $tabs.SelectedTab=$activityTab; $activity.Text='Review the elevated console and its output. Close it when finished.'
}
# Main layout
$header=Panel-Flow; $header.Dock='Top'; $header.BackColor=[Drawing.Color]::White
$header.Controls.Add((Text-Label 'PC CONTROL CENTER' 19 $true)); $header.Controls.Add((Text-Label 'Local workspace  /  C: local workspace | D: optional archive' 11))
$status=New-Object Windows.Forms.ToolStripStatusLabel; $status.Text='Ready'; $status.Spring=$true; $status.TextAlign='MiddleLeft'
$strip=New-Object Windows.Forms.StatusStrip; [void]$strip.Items.Add($status)
$tabs=New-Object Windows.Forms.TabControl; $tabs.Dock='Fill'; $tabs.Padding=New-Object Drawing.Point(16,7)
$form.Controls.Add($tabs); $form.Controls.Add($strip); $form.Controls.Add($header)
function Tab-New([string]$name){$t=New-Object Windows.Forms.TabPage; $t.Text=$name; $t.BackColor=$bg; $tabs.TabPages.Add($t); $t}
function Tab-Layout($tab,$content,$toolbar){$content.Dock='Fill';$toolbar.Dock='Top';$tab.Controls.Add($content);$tab.Controls.Add($toolbar)}
# Overview
$overview=Tab-New 'Overview'
$overviewBody=Panel-Flow 'TopDown'; $overviewBody.AutoSize=$false; $overviewBody.WrapContents=$false; $overviewBody.AutoScroll=$true
$overviewBody.Controls.Add((Text-Label 'Live storage' 20 $true))
$driveCards=Panel-Flow; $driveCards.WrapContents=$false; $overviewBody.Controls.Add($driveCards)
$driveLabels=@{}; $driveBars=@{}
foreach($letter in @('C','D')){
    $card=New-Object Windows.Forms.Panel; $card.Size=New-Object Drawing.Size(430,120); $card.BackColor=[Drawing.Color]::White; $card.Margin=New-Object Windows.Forms.Padding(8)
    $l=Text-Label "$letter`:" 15 $true; $l.Location=New-Object Drawing.Point(14,12); $card.Controls.Add($l)
    $p=New-Object Windows.Forms.ProgressBar; $p.Location=New-Object Drawing.Point(20,80); $p.Size=New-Object Drawing.Size(390,20); $p.Maximum=100; $card.Controls.Add($p)
    $driveLabels[$letter]=$l;$driveBars[$letter]=$p;$driveCards.Controls.Add($card)
}
$summary=Text-Label 'No report loaded.' 12; $overviewBody.Controls.Add($summary)
$overviewBody.Controls.Add((Text-Label 'Quick actions' 16 $true))
$quick=Panel-Flow; $overviewBody.Controls.Add($quick)
[void](Btn $quick 'Run storage audit' { Run-Audit })
[void](Btn $quick 'Open latest report' { Open-Latest } $false)
[void](Btn $quick 'Development folder' { Open-Local 'C:\Development' } $false)
[void](Btn $quick 'Management logs' { Open-Local (Join-Path $root 'Logs') } $false)
$overviewBody.Controls.Add((Text-Label 'No automatic deletion. Audits are read-only apart from their own reports. Keep a separate backup of important files.' 10))
$overviewBar=Panel-Flow
[void](Btn $overviewBar 'Refresh dashboard' { Refresh-All } $false)
[void](Btn $overviewBar 'Import old D: history' { Start-Task 'Import previous history' ('& '+(Quote-PS (Join-Path $PSScriptRoot 'Import-History.ps1'))) })
[void](Btn $overviewBar 'Create desktop shortcut' { New-Shortcut } $false)
Tab-Layout $overview $overviewBody $overviewBar
# Audit history and detailed views
$reportsTab=Tab-New 'Storage & reports'; $reportsBar=Panel-Flow
$reportsBar.Controls.Add((Text-Label 'Audit snapshot'))
$reportPick=New-Object Windows.Forms.ComboBox; $reportPick.DropDownStyle='DropDownList'; $reportPick.Width=385; $reportsBar.Controls.Add($reportPick)
$reportGrid=Grid-New
[void](Btn $reportsBar 'Run audit' { Run-Audit })
[void](Btn $reportsBar 'Open HTML' { if($script:selectedAudit){Open-Local (Join-Path $script:selectedAudit 'Report.html')}else{throw 'No completed audit.'} } $false)
[void](Btn $reportsBar 'Open report folder' { if($script:selectedAudit){Open-Local $script:selectedAudit}else{throw 'No completed audit.'} } $false)
$viewBar=Panel-Flow; $viewBar.Controls.Add((Text-Label 'View'))
$viewPick=New-Object Windows.Forms.ComboBox; $viewPick.DropDownStyle='DropDownList'; $viewPick.Width=190
[void]$viewPick.Items.AddRange([object[]]@('Largest folders','Largest files','Cache locations','Folder changes','Application changes','Installed applications','Scan issues','Drive history'))
$viewBar.Controls.Add($viewPick); $viewBar.Controls.Add((Text-Label 'Filter'))
$filter=Box-Input $viewBar 240
$viewInfo=Text-Label '' 9; $viewBar.Controls.Add($viewInfo)
$reportBars=Panel-Flow 'TopDown'; $reportBars.WrapContents=$false; $reportBars.Controls.Add($reportsBar); $reportBars.Controls.Add($viewBar)
Tab-Layout $reportsTab $reportGrid $reportBars
# History and arbitrary snapshot comparison (read-only except optional labels).
$historyTab=Tab-New 'Audit history'
$historyBar=Panel-Flow 'TopDown'; $historyBar.WrapContents=$false
$historyBar.Controls.Add((Text-Label 'Audit history and comparison' 15 $true))
$compareRow=Panel-Flow; $historyBar.Controls.Add($compareRow)
$compareRow.Controls.Add((Text-Label 'From'))
$compareFrom=New-Object Windows.Forms.ComboBox; $compareFrom.DropDownStyle='DropDownList'; $compareFrom.Width=370; $compareRow.Controls.Add($compareFrom)
$compareRow.Controls.Add((Text-Label 'To'))
$compareTo=New-Object Windows.Forms.ComboBox; $compareTo.DropDownStyle='DropDownList'; $compareTo.Width=370; $compareRow.Controls.Add($compareTo)
$compareActions=Panel-Flow; $historyBar.Controls.Add($compareActions)
[void](Btn $compareActions 'Baseline to latest' { Select-Comparison $true; Compare-Audits 'Drives' } $false)
[void](Btn $compareActions 'Previous to latest' { Select-Comparison $false; Compare-Audits 'Drives' } $false)
[void](Btn $compareActions 'Compare drives' { Compare-Audits 'Drives' } $false)
[void](Btn $compareActions 'Compare folders' { Compare-Audits 'Folders' } $false)
[void](Btn $compareActions 'Compare apps' { Compare-Audits 'Apps' } $false)
[void](Btn $compareActions 'All audit runs' { Show-AuditRuns } $false)
$nameRow=Panel-Flow; $historyBar.Controls.Add($nameRow)
$nameRow.Controls.Add((Text-Label 'Label for To snapshot'))
$auditNameInput=Box-Input $nameRow 290
[void](Btn $nameRow 'Save label' { Save-AuditLabel } $false)
[void](Btn $nameRow 'Clear label' { $auditNameInput.Text=''; Save-AuditLabel } $false)
$historyInfo=Text-Label 'Choose two completed audits to compare.' 10; $historyBar.Controls.Add($historyInfo)
$historyGrid=Grid-New; Tab-Layout $historyTab $historyGrid $historyBar
# Software
$softwareTab=Tab-New 'Software'; $softwareBar=Panel-Flow 'TopDown'; $softwareBar.WrapContents=$false
$softwareBar.Controls.Add((Text-Label 'Tracked Winget operations' 15 $true))
$softwareRow=Panel-Flow; $softwareBar.Controls.Add($softwareRow); $softwareRow.Controls.Add((Text-Label 'Package ID'))
$package=New-Object Windows.Forms.ComboBox; $package.Width=260; $package.DropDownStyle='DropDown'
[void]$package.Items.AddRange([object[]]@('Git.Git','Microsoft.VisualStudioCode','astral-sh.uv','OpenJS.NodeJS.LTS','GitHub.cli','Microsoft.PowerShell','7zip.7zip','Valve.Steam','Unity.UnityHub','Docker.DockerDesktop'))
$softwareRow.Controls.Add($package)
[void](Btn $softwareRow 'Package details' { Package-Details })
[void](Btn $softwareRow 'Install' { Package-Action 'install' })
[void](Btn $softwareRow 'Uninstall' { Package-Action 'uninstall' })
$locRow=Panel-Flow; $softwareBar.Controls.Add($locRow); $locRow.Controls.Add((Text-Label 'Optional install folder'))
$location=Box-Input $locRow 300
[void](Btn $locRow 'Browse' { $d=New-Object Windows.Forms.FolderBrowserDialog; if($d.ShowDialog() -eq 'OK'){$location.Text=$d.SelectedPath};$d.Dispose() } $false)
[void](Btn $locRow 'Installed inventory' { Refresh-Apps } $false)
[void](Btn $locRow 'Winget list' { Start-Task 'Winget list' '& winget.exe list --disable-interactivity; if($LASTEXITCODE -ne 0){throw "Winget list failed: $LASTEXITCODE"}' })
[void](Btn $locRow 'Install history' { Open-Local (Join-Path $root 'Logs\Installations') } $false)
$softwareBar.Controls.Add((Text-Label 'Installers may ignore the preferred path. Winget may require an interactive agreement or elevation. No agreements are accepted silently.' 9))
$softwareGrid=Grid-New; Tab-Layout $softwareTab $softwareGrid $softwareBar
# Cleanup
$cleanupTab=Tab-New 'Cleanup'; $cleanupBar=Panel-Flow 'TopDown'; $cleanupBar.WrapContents=$false
$cleanupBar.Controls.Add((Text-Label 'Regeneratable project dependencies' 15 $true))
$cleanRow=Panel-Flow; $cleanupBar.Controls.Add($cleanRow)
[void](Btn $cleanRow 'Refresh candidates' { Refresh-Cleanup } $false)
[void](Btn $cleanRow 'Preview selected' { Cleanup-Action $false })
[void](Btn $cleanRow 'Delete selected' { Cleanup-Action $true })
[void](Btn $cleanRow 'Open selected folder' { Open-Local (Selected-Candidate) } $false)
[void](Btn $cleanRow 'Cleanup history' { Open-Local (Join-Path $root 'Logs\Cleanup') } $false)
$cleanupBar.Controls.Add((Text-Label 'From the latest completed audit only. Preview first. Deletion is permanent; close related apps and back up custom data. Links and unsafe trees are refused.' 9))
$cleanupGrid=Grid-New; Tab-Layout $cleanupTab $cleanupGrid $cleanupBar
# Development configuration
$configTab=Tab-New 'Development'; $configBar=Panel-Flow 'TopDown'; $configBar.WrapContents=$false
$configBar.Controls.Add((Text-Label 'Development storage paths' 15 $true))
$configRow=Panel-Flow; $configBar.Controls.Add($configRow)
[void](Btn $configRow 'Verify paths' { Refresh-Config } $false)
[void](Btn $configRow 'Set offline-safe C: paths' { Restore-DevelopmentPaths })
[void](Btn $configRow 'Open configuration' { Open-Local (Join-Path $root 'Configuration') } $false)
[void](Btn $configRow 'Open projects' { Open-Local 'D:\Development\Projects' } $false)
[void](Btn $configRow 'Open caches' { Open-Local 'C:\Development\Caches' } $false)
$configRow2=Panel-Flow; $configBar.Controls.Add($configRow2)
[void](Btn $configRow2 'Open active SSD projects' { Open-Local 'C:\Development\ActiveProjects' } $false)
[void](Btn $configRow2 'WSL status' { Start-Task 'WSL status' '& wsl.exe --version; & wsl.exe --status; & wsl.exe --list --all --verbose' })
$configBar.Controls.Add((Text-Label 'Expected vs persistent user environment variables. Restore configured paths only when needed. It backs up values and does not migrate files.' 9))
$configGrid=Grid-New; Tab-Layout $configTab $configGrid $configBar
# Projects and tool inventory
$projectsTab=Tab-New 'Projects'; $projectsBar=Panel-Flow 'TopDown'; $projectsBar.WrapContents=$false
$projectsBar.Controls.Add((Text-Label 'Projects | active SSD and optional Seagate' 15 $true))
$projectRow=Panel-Flow; $projectsBar.Controls.Add($projectRow)
[void](Btn $projectRow 'Refresh projects' { Refresh-Projects } $false)
[void](Btn $projectRow 'Open selected' { Open-Local (Selected-Project) } $false)
[void](Btn $projectRow 'Open in VS Code' { Open-ProjectCode } $false)
[void](Btn $projectRow 'New local folder' { New-ProjectFolder })
[void](Btn $projectRow 'Restore locked dependencies' { Restore-ProjectDependencies })
$projectInfo=Text-Label 'Project roots are direct children; sizes are from latest audit.' 9; $projectsBar.Controls.Add($projectInfo)
$projectsGrid=Grid-New; Tab-Layout $projectsTab $projectsGrid $projectsBar
$devToolsTab=Tab-New 'Dev tools'; $devToolsBar=Panel-Flow 'TopDown'; $devToolsBar.WrapContents=$false
$devToolsBar.Controls.Add((Text-Label 'Development tool and package inspection' 15 $true))
$devToolsRow=Panel-Flow; $devToolsBar.Controls.Add($devToolsRow)
[void](Btn $devToolsRow 'Refresh tools' { Refresh-DevTools } $false)
[void](Btn $devToolsRow 'uv Python versions' { Start-Task 'uv Python versions' '& uv python list --only-installed; if($LASTEXITCODE -ne 0){throw "uv failed: $LASTEXITCODE"}' })
[void](Btn $devToolsRow 'uv tools' { Start-Task 'uv tools' '& uv tool list; if($LASTEXITCODE -ne 0){throw "uv failed: $LASTEXITCODE"}' })
[void](Btn $devToolsRow 'npm global packages' { Start-Task 'npm global packages' '& npm.cmd list -g --depth=0; if($LASTEXITCODE -ne 0){throw "npm failed: $LASTEXITCODE"}' })
[void](Btn $devToolsRow 'npm locations' { Start-Task 'npm locations' '& npm.cmd config get cache; if($LASTEXITCODE -ne 0){throw "npm failed: $LASTEXITCODE"}; & npm.cmd root -g; if($LASTEXITCODE -ne 0){throw "npm failed: $LASTEXITCODE"}' })
[void](Btn $devToolsRow 'VS Code extensions' { Start-Task 'VS Code extensions' '& code.cmd --list-extensions --show-versions; if($LASTEXITCODE -ne 0){throw "code failed: $LASTEXITCODE"}' })
$devToolsBar.Controls.Add((Text-Label 'Tool paths come from this dashboard process. Restart after installs or user environment changes.' 9))
$devToolsGrid=Grid-New; Tab-Layout $devToolsTab $devToolsGrid $devToolsBar
# System utilities
$systemTab=Tab-New 'System'; $systemBar=Panel-Flow 'TopDown'; $systemBar.WrapContents=$false
$systemBody=Panel-Flow 'TopDown'; $systemBody.AutoSize=$false; $systemBody.WrapContents=$false; $systemBody.AutoScroll=$true
$systemBody.Controls.Add((Text-Label 'Windows controls' 16 $true))
$sysRow=Panel-Flow; $systemBody.Controls.Add($sysRow)
[void](Btn $sysRow 'Installed apps' { Start-Process 'ms-settings:appsfeatures' } $false)
[void](Btn $sysRow 'Storage settings' { Start-Process 'ms-settings:storagesense' } $false)
[void](Btn $sysRow 'Windows Update' { Start-Process 'ms-settings:windowsupdate' } $false)
[void](Btn $sysRow 'Startup apps' { Start-Process 'ms-settings:startupapps' } $false)
$systemBody.Controls.Add((Text-Label 'Windows optimization (optional; normally leave alone)' 15 $true))
$optRow=Panel-Flow; $systemBody.Controls.Add($optRow)
[void](Btn $optRow 'Preview optimization' { Start-Optimize $false })
[void](Btn $optRow 'Apply optimization' { Start-Optimize $true })
[void](Btn $optRow 'Optimization logs' { Open-Local (Join-Path $env:LOCALAPPDATA 'WindowsOptimization') } $false)
$systemBody.Controls.Add((Text-Label 'The optimization tool opens its own elevated console and preserves the existing restore-point safeguard.' 9))
$systemBody.Controls.Add((Text-Label 'Portable tools and inventory' 15 $true))
$toolsRow=Panel-Flow; $systemBody.Controls.Add($toolsRow)
[void](Btn $toolsRow 'Portable apps folder' { Open-Local 'D:\Software\Portable' } $false)
[void](Btn $toolsRow 'Original baseline inventory' { Open-Local (Join-Path $root 'Inventory') } $false)
[void](Btn $toolsRow 'Dashboard files' { Open-Local $PSScriptRoot } $false)
Tab-Layout $systemTab $systemBody $systemBar
# Activity
$activityTab=Tab-New 'Activity'; $activityBar=Panel-Flow
[void](Btn $activityBar 'Open task logs' { Open-Local (Join-Path $root 'Logs\Dashboard') } $false)
[void](Btn $activityBar 'Back to overview' { $tabs.SelectedTab=$overview } $false)
$activity=New-Object Windows.Forms.TextBox; $activity.Multiline=$true; $activity.ReadOnly=$true; $activity.ScrollBars='Both'; $activity.WordWrap=$false; $activity.Font=New-Object Drawing.Font('Consolas',10); $activity.BackColor=[Drawing.Color]::White; $activity.Text='Ready. Start an operation using the dashboard.'
Tab-Layout $activityTab $activity $activityBar
# Actions and report loading. All long-running operations use the worker above.
function Run-Audit { Start-Task 'Storage audit' ('& '+(Quote-PS (Join-Path $engine 'Audit-PC.ps1'))) }
function Get-AuditRuns {
    $path=Join-Path $root 'Logs\Audits'
    if(Test-Path -LiteralPath $path){Get-ChildItem -LiteralPath $path -Directory -Filter 'Audit-*' | Sort-Object Name -Descending}
}
function Test-CompletedAudit($report) {
    foreach($name in @('Complete.json','Drives.json','Apps.json','Folders.csv','Report.html')){
        if(-not (Test-Path -LiteralPath (Join-Path $report.FullName $name) -PathType Leaf)){return $false}
    }
    try {
        $meta=ConvertFrom-Json -InputObject (Get-Content -LiteralPath (Join-Path $report.FullName 'Complete.json') -Raw)
        return ($null -ne $meta -and $null -ne $meta.PSObject.Properties['Completed'] -and -not [string]::IsNullOrWhiteSpace([string]$meta.Completed))
    } catch { return $false }
}
function Get-CompletedAudits { Get-AuditRuns | Where-Object { Test-CompletedAudit $_ } }
function Get-AuditDate($report) {
    if($report.Name -match '^Audit-(\d{8}-\d{6})-'){
        try { return [datetime]::ParseExact($Matches[1],'yyyyMMdd-HHmmss',[Globalization.CultureInfo]::InvariantCulture).ToString('dd MMM yyyy, HH:mm:ss',[Globalization.CultureInfo]::InvariantCulture) } catch { }
    }
    return $report.Name
}
function Read-AuditNames {
    $script:auditNames=@{}
    $p=Join-Path $root 'Configuration\AuditLabels.json'
    if(Test-Path -LiteralPath $p){
        $data=ConvertFrom-Json -InputObject (Get-Content -LiteralPath $p -Raw)
        if($null -ne $data){foreach($prop in $data.PSObject.Properties){if($prop.Name -match '^Audit-\d{8}-\d{6}-[a-f0-9]+$'){$script:auditNames[$prop.Name]=[string]$prop.Value}}}
    }
}
function Get-AuditDisplay($report) {
    $label=Get-AuditDate $report
    if($script:reports.Count -gt 0){
        if($report.Name -eq $script:reports[0].Name){$label+=' | Latest'}
        if($report.Name -eq $script:reports[-1].Name){$label+=' | Baseline'}
    }
    if(@($script:reports | Where-Object { (Get-AuditDate $_) -eq (Get-AuditDate $report) }).Count -gt 1){$label+=' | '+($report.Name -split '-')[-1]}
    try { $scope=@(Read-SnapshotRows (Join-Path $report.FullName 'Drives.json') 'Drive' | ForEach-Object {$_.Drive}); $label+=' | '+($scope -join '+') } catch { }
    if($script:auditNames.ContainsKey($report.Name)){$label+=' | '+$script:auditNames[$report.Name]}
    return $label
}
function Open-Latest {
    $latest=Get-CompletedAudits | Select-Object -First 1
    if(-not $latest){throw 'Run an audit first.'}
    Open-Local (Join-Path $latest.FullName 'Report.html')
}
function Select-Comparison([bool]$baseline) {
    if($script:reports.Count -lt 2){throw 'At least two completed audits are required.'}
    $compareFrom.SelectedIndex=$(if($baseline){$script:reports.Count-1}else{1})
    $compareTo.SelectedIndex=0
}
function Refresh-Reports {
    Read-AuditNames
    $script:reports=@(Get-CompletedAudits)
    $script:refreshingReports=$true
    foreach($pick in @($reportPick,$compareFrom,$compareTo)){$pick.BeginUpdate()}
    try {
        foreach($pick in @($reportPick,$compareFrom,$compareTo)){$pick.Items.Clear()}
        foreach($r in $script:reports){
            $display=Get-AuditDisplay $r
            foreach($pick in @($reportPick,$compareFrom,$compareTo)){[void]$pick.Items.Add($display)}
        }
        if($script:reports.Count -gt 0){
            $reportPick.SelectedIndex=0; $script:selectedAudit=$script:reports[0].FullName
            $compareTo.SelectedIndex=0; $compareFrom.SelectedIndex=$script:reports.Count-1
        }else{$script:selectedAudit=$null}
    }finally{
        foreach($pick in @($reportPick,$compareFrom,$compareTo)){$pick.EndUpdate()}
        $script:refreshingReports=$false
    }
    Update-AuditNameInput
    if($viewPick.SelectedIndex -lt 0){$viewPick.SelectedIndex=0}
    Refresh-ReportGrid
    Show-AuditRuns
}
function Update-AuditNameInput {
    $auditNameInput.Text=''
    if($compareTo.SelectedIndex -ge 0 -and $compareTo.SelectedIndex -lt $script:reports.Count){
        $name=$script:reports[$compareTo.SelectedIndex].Name
        if($script:auditNames.ContainsKey($name)){$auditNameInput.Text=$script:auditNames[$name]}
    }
}
function Save-AuditLabel {
    Require-Drive
    if($compareTo.SelectedIndex -lt 0){throw 'Select a completed To snapshot first.'}
    $name=$script:reports[$compareTo.SelectedIndex].Name
    $label=$auditNameInput.Text.Trim()
    if($label.Length -gt 80 -or $label -match '[\r\n\t]'){throw 'Use a single-line label of up to 80 characters.'}
    Read-AuditNames
    if($label){$script:auditNames[$name]=$label}else{$script:auditNames.Remove($name)}
    $p=Join-Path $root 'Configuration\AuditLabels.json'
    $tmp=$p+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
    Save-Json $script:auditNames $tmp
    if(Test-Path -LiteralPath $p){[IO.File]::Replace($tmp,$p,($p+'.bak.'+[guid]::NewGuid().ToString('N')))}else{[IO.File]::Move($tmp,$p)}
    Refresh-Reports
    for($i=0;$i -lt $script:reports.Count;$i++){if($script:reports[$i].Name -eq $name){$compareTo.SelectedIndex=$i;break}}
    $status.Text='Snapshot label saved. Original audit files unchanged.'
}
function Show-AuditRuns {
    $rows=@(foreach($r in @(Get-AuditRuns)){
        $state='Incomplete / unverified'; $issues=''; $files=''; $role=''
        if(Test-CompletedAudit $r){
            $meta=ConvertFrom-Json -InputObject (Get-Content -LiteralPath (Join-Path $r.FullName 'Complete.json') -Raw)
            $issues=[string]$meta.ScanErrors; $files=[string]$meta.Files
            $state=if([int]$meta.ScanErrors -gt 0){'Completed with scan issues'}else{'Completed'}
            if($script:reports.Count -gt 0){if($r.Name -eq $script:reports[0].Name){$role='Latest'};if($r.Name -eq $script:reports[-1].Name){if($role){$role+=' / '};$role+='Baseline'}}
        }
        $label=if($script:auditNames.ContainsKey($r.Name)){$script:auditNames[$r.Name]}else{''}
        [pscustomobject]@{Started=(Get-AuditDate $r);Status=$state;Role=$role;Label=$label;Files=$files;ScanIssues=$issues;Snapshot=$r.Name}
    })
    Fill-Grid $historyGrid $rows @('Started','Status','Role','Label','Files','ScanIssues','Snapshot')
    $historyInfo.Text="$($script:reports.Count) completed / $($rows.Count) total runs. Incomplete runs are excluded from comparisons."
}
function Color-Changes($grid,[string]$column) {
    if(-not $grid.Columns.Contains($column)){return}
    foreach($row in $grid.Rows){
        $v=0.0
        if([double]::TryParse([string]$row.Cells[$column].Value,[ref]$v)){
            if($v -gt 0){$row.Cells[$column].Style.ForeColor=[Drawing.Color]::Firebrick}
            elseif($v -lt 0){$row.Cells[$column].Style.ForeColor=[Drawing.Color]::ForestGreen}
        }
    }
}
function Compare-Audits([string]$kind) {
    if($compareFrom.SelectedIndex -lt 0 -or $compareTo.SelectedIndex -lt 0){throw 'Choose two completed audits.'}
    if($compareFrom.SelectedIndex -eq $compareTo.SelectedIndex){throw 'Choose two different snapshots.'}
    $a=$script:reports[$compareFrom.SelectedIndex]; $b=$script:reports[$compareTo.SelectedIndex]
    if(-not (Test-CompletedAudit $a) -or -not (Test-CompletedAudit $b)){throw 'One of the selected audits is incomplete.'}
    $rows=@(); $cols=@()
    switch($kind){
        'Drives' {
            $cols=@('Drive','BeforeUsedGiB','AfterUsedGiB','ChangeGiB','BeforeFreeGiB','AfterFreeGiB')
            $old=@{}; foreach($d in @(Read-SnapshotRows (Join-Path $a.FullName 'Drives.json') 'Drive')){$old[$d.Drive]=$d}
            $rows=@(foreach($d in @(Read-SnapshotRows (Join-Path $b.FullName 'Drives.json') 'Drive')){
                if($old.ContainsKey($d.Drive)){$o=$old[$d.Drive]; [pscustomobject]@{Drive=$d.Drive;BeforeUsedGiB=[math]::Round($o.UsedBytes/1GB,3);AfterUsedGiB=[math]::Round($d.UsedBytes/1GB,3);ChangeGiB=[math]::Round(($d.UsedBytes-$o.UsedBytes)/1GB,3);BeforeFreeGiB=[math]::Round($o.FreeBytes/1GB,3);AfterFreeGiB=[math]::Round($d.FreeBytes/1GB,3)}}
            })
        }
        'Apps' {
            $cols=@('Change','Name','Before','After','Location')
            $before=@(Read-SnapshotRows (Join-Path $a.FullName 'Apps.json') 'Id'); $after=@(Read-SnapshotRows (Join-Path $b.FullName 'Apps.json') 'Id')
            $rows=@(Get-AppChanges $before $after | Sort-Object Change,Name)
        }
        'Folders' {
            $cols=@('Path','BeforeGiB','AfterGiB','ChangeGiB','Observation')
            $drivesA=@(Read-SnapshotRows (Join-Path $a.FullName 'Drives.json') 'Drive' | ForEach-Object {$_.Drive})
            $drivesB=@(Read-SnapshotRows (Join-Path $b.FullName 'Drives.json') 'Drive' | ForEach-Object {$_.Drive})
            $both=@($drivesA | Where-Object {$_ -in $drivesB})
            $old=@{}; $new=@{}
            foreach($f in @(Read-CsvSafe (Join-Path $a.FullName 'Folders.csv'))){$old[$f.Path]=[long]$f.Bytes}
            foreach($f in @(Read-CsvSafe (Join-Path $b.FullName 'Folders.csv'))){$new[$f.Path]=[long]$f.Bytes}
            $rows=@(foreach($path in $new.Keys){
                if($path.Substring(0,1) -notin $both){continue}
                if($old.ContainsKey($path)){
                    $diff=$new[$path]-$old[$path]
                    if([math]::Abs($diff) -ge 10MB){[pscustomobject]@{Path=$path;BeforeGiB=[math]::Round($old[$path]/1GB,3);AfterGiB=[math]::Round($new[$path]/1GB,3);ChangeGiB=[math]::Round($diff/1GB,3);Observation='Seen in both';SortBytes=[math]::Abs($diff)}}
                }elseif($new[$path] -ge 10MB){[pscustomobject]@{Path=$path;BeforeGiB='';AfterGiB=[math]::Round($new[$path]/1GB,3);ChangeGiB='';Observation='Not observed before';SortBytes=$new[$path]}}
            };foreach($path in $old.Keys){if($path.Substring(0,1) -notin $both){continue};if(-not $new.ContainsKey($path) -and $old[$path] -ge 10MB){[pscustomobject]@{Path=$path;BeforeGiB=[math]::Round($old[$path]/1GB,3);AfterGiB='';ChangeGiB='';Observation='Not observed after';SortBytes=$old[$path]}}})
            $rows=@($rows | Sort-Object SortBytes -Descending)
        }
    }
    Fill-Grid $historyGrid $rows $cols 1000
    Color-Changes $historyGrid 'ChangeGiB'
    $extra=if($kind -eq 'Folders'){' | >=10 MiB; overlapping logical sizes; offline drives excluded; missing is not proof of deletion.'}elseif($kind -eq 'Apps'){' | Registered inventory only.'}else{' | Red = used space increased; green = decreased.'}
    $historyInfo.Text="Showing $([Math]::Min(1000,$rows.Count)) of $($rows.Count) $kind rows$extra"
}
function Refresh-ReportGrid {
    $rows=@(); $cols=@('Path','GiB'); $view=[string]$viewPick.SelectedItem
    if($view -eq 'Drive history'){
        $cols=@('Audit','Drive','UsedGiB','FreeGiB','ChangeFromBaselineGiB')
        $baseline=@{}
        foreach($report in ($script:reports | Sort-Object Name)){
            foreach($d in @(Read-SnapshotRows (Join-Path $report.FullName 'Drives.json') 'Drive')){
                if(-not $baseline.ContainsKey($d.Drive)){$baseline[$d.Drive]=[long]$d.UsedBytes}
                $rows += [pscustomobject]@{Audit=(Get-AuditDate $report);Drive=$d.Drive;UsedGiB=[math]::Round($d.UsedBytes/1GB,2);FreeGiB=[math]::Round($d.FreeBytes/1GB,2);ChangeFromBaselineGiB=[math]::Round(($d.UsedBytes-$baseline[$d.Drive])/1GB,2)}
            }
        }
        # Preserve chronological order from snapshot enumeration.
    }elseif($script:selectedAudit){
        $file=''
        switch($view){
            'Largest folders' {$file='Folders.csv'}
            'Largest files' {$file='LargeFiles.csv'}
            'Cache locations' {$file='Caches.csv'}
            'Folder changes' {$file='FolderChanges.csv';$cols=@('Path','ChangeGiB')}
            'Application changes' {$file='AppChanges.csv';$cols=@('Change','Name','Before','After','Location')}
            'Installed applications' {$cols=@('Name','Version','Location','Type');$rows=@(Read-SnapshotRows (Join-Path $script:selectedAudit 'Apps.json') 'Id' | Sort-Object Name)}
            'Scan issues' {$cols=@('Issue');$p=Join-Path $script:selectedAudit 'ScanIssues.txt';if(Test-Path -LiteralPath $p){$rows=@(Get-Content -LiteralPath $p | ForEach-Object {[pscustomobject]@{Issue=$_}})}}
        }
        if($file){$rows=@(Read-CsvSafe (Join-Path $script:selectedAudit $file))}
    }
    $term=$filter.Text.Trim()
    if($term){$rows=@($rows | Where-Object { ((@($_.PSObject.Properties | ForEach-Object {$_.Value}) -join ' ')).IndexOf($term,[StringComparison]::OrdinalIgnoreCase) -ge 0 })}
    Fill-Grid $reportGrid $rows $cols 1000
    Color-Changes $reportGrid 'ChangeGiB'
    Color-Changes $reportGrid 'ChangeFromBaselineGiB'
    $viewInfo.Text="Showing $([Math]::Min(1000,$rows.Count)) of $($rows.Count) rows"
}
function Refresh-Apps { Fill-Grid $softwareGrid @(Get-AppSnapshot | Sort-Object Name) @('Name','Version','Location','Type') 1000 }
function Refresh-Cleanup {
    $latest=Get-CompletedAudits | Select-Object -First 1
    $rows=@();if($latest){$rows=@(Read-CsvSafe (Join-Path $latest.FullName 'CleanupCandidates.csv'))}
    if(-not (Test-ExternalDrive)){$rows=@($rows | Where-Object {$_.Path -notmatch '^D:\\'})}
    Fill-Grid $cleanupGrid $rows @('Path','Kind','GiB') 1000
}
function Refresh-Config {
    $expected=Get-ExpectedPaths
    $rows=@(foreach($k in $expected.Keys){
        $actual=[Environment]::GetEnvironmentVariable($k,'User');$current=[Environment]::GetEnvironmentVariable($k,'Process')
        $state=if($actual -ne $expected[$k]){'Different / missing'}elseif(-not (Test-Path -LiteralPath $actual)){'Folder unavailable'}elseif($current -ne $actual){'Restart launcher to refresh'}else{'OK'}
        [pscustomobject]@{Variable=$k;ExpectedPath=$expected[$k];UserPath=$actual;Status=$state}
    })
    Fill-Grid $configGrid $rows @('Variable','ExpectedPath','UserPath','Status')
}
function Restore-DevelopmentPaths {
    Require-Drive
    if(-not (Ask 'Set the eight development environment variables to the offline-safe C: paths? Existing values will be backed up. This creates directories and changes user environment variables; it does not migrate or delete existing data.')){return}
    $expected=Get-ExpectedPaths
    New-Item -ItemType Directory -Path 'C:\Development\ActiveProjects' -Force | Out-Null
    $backup=[ordered]@{}
    foreach($k in $expected.Keys){$backup[$k]=[Environment]::GetEnvironmentVariable($k,'User')}
    $dir=New-RunFolder (Join-Path $root 'Logs\Dashboard') 'DevelopmentPaths'
    Save-Json $backup (Join-Path $dir 'PreviousUserVariables.json')
    foreach($k in $expected.Keys){
        New-Item -ItemType Directory -Path $expected[$k] -Force | Out-Null
        [Environment]::SetEnvironmentVariable($k,$expected[$k],'User')
        [Environment]::SetEnvironmentVariable($k,$expected[$k],'Process')
    }
    Save-Json $expected (Join-Path $dir 'AppliedUserVariables.json')
    Save-Json $expected (Join-Path $root 'Configuration\DevelopmentPaths.json')
    Refresh-Config
    Alert "Configured paths. Previous values saved in $dir. Restart other terminals or applications to pick up the changes."
}
function Refresh-Projects {
    $roots=@('C:\Development\ActiveProjects')
    if(Test-ExternalDrive){$roots+=@('D:\Development\Projects','D:\Development\ArchivedProjects')}
    $sizes=@{}; $latest=Get-CompletedAudits | Select-Object -First 1
    if($latest){foreach($f in @(Read-CsvSafe (Join-Path $latest.FullName 'Folders.csv'))){$sizes[$f.Path]=$f.GiB}}
    $rows=@(foreach($pr in $roots){
        if(-not (Test-Path -LiteralPath $pr -PathType Container)){continue}
        foreach($d in @(Get-ChildItem -LiteralPath $pr -Directory -ErrorAction SilentlyContinue)){
            if(Test-Link $d){continue}
            $kinds=@(); foreach($m in @('package.json','pyproject.toml','requirements.txt','ProjectSettings\ProjectVersion.txt','.git')){if(Test-Path -LiteralPath (Join-Path $d.FullName $m)){$kinds+=$m}}
            [pscustomobject]@{Name=$d.Name;Path=$d.FullName;Markers=($kinds -join ', ');AuditGiB=$(if($sizes.ContainsKey($d.FullName)){$sizes[$d.FullName]}else{'Not scanned'})}
        }
    })
    Fill-Grid $projectsGrid $rows @('Name','Path','Markers','AuditGiB')
    $projectInfo.Text="$($rows.Count) direct project folders | $(if(Test-ExternalDrive){'D: online'}else{'D: offline; external projects omitted'}) | Sizes from latest audit, not live."
}
function Selected-Project {
    if($projectsGrid.SelectedRows.Count -ne 1){throw 'Select one project first.'}
    $p=[string]$projectsGrid.SelectedRows[0].Cells['Path'].Value
    Assert-ExternalPath $p
    if(-not (Test-Path -LiteralPath $p -PathType Container)){throw 'Project unavailable.'}
    return $p
}
function Open-ProjectCode { $p=Selected-Project; $exe=(Get-Command code.cmd -ErrorAction Stop).Source; & $exe $p }
function New-ProjectFolder {
    $d=New-Object Windows.Forms.Form; $d.Text='New local project folder'; $d.Size=New-Object Drawing.Size(460,160); $d.StartPosition='CenterParent'
    $p=Panel-Flow; $p.Dock='Fill'; $d.Controls.Add($p); $p.Controls.Add((Text-Label 'Folder name'))
    $name=Box-Input $p 220; $ok=New-Object Windows.Forms.Button; $ok.Text='Create'; $ok.DialogResult='OK'; $p.Controls.Add($ok); $d.AcceptButton=$ok
    try { if($d.ShowDialog($form) -ne 'OK'){return}; $n=$name.Text.Trim(); if($n -notmatch '^[A-Za-z0-9][A-Za-z0-9_-]{0,79}$'){throw 'Use 1-80 letters, numbers, underscores or hyphens.'}; $target=Join-Path 'C:\Development\ActiveProjects' $n; New-Item -ItemType Directory -Path 'C:\Development\ActiveProjects' -Force | Out-Null; New-Item -ItemType Directory -Path $target -ErrorAction Stop | Out-Null; Refresh-Projects } finally {$d.Dispose()}
}
function Restore-ProjectDependencies {
    $p=Selected-Project
    $expected=Get-ExpectedPaths
    foreach($k in $expected.Keys){if([Environment]::GetEnvironmentVariable($k,'Process') -ne $expected[$k]){throw 'First use Development > Set offline-safe C: paths and restart other tools.'}}
    if($p -match '^D:\\'){throw 'Restore on an active local copy under C: to avoid disconnecting a running package installation.'}
    if((Test-Path -LiteralPath (Join-Path $p 'uv.lock')) -and (Test-Path -LiteralPath (Join-Path $p 'pyproject.toml'))){$cmd='& uv sync --locked';$tool='uv sync --locked'}
    elseif((Test-Path -LiteralPath (Join-Path $p 'package-lock.json')) -and (Test-Path -LiteralPath (Join-Path $p 'package.json'))){$cmd='& npm.cmd ci';$tool='npm ci (replaces node_modules)'}
    else{throw 'No supported lockfile at project root. Supported: uv.lock or package-lock.json.'}
    if(-not (Ask "Run $tool in $p ? This can download packages, modify the local environment and execute package build/install scripts. Proceed only for trusted projects.")){return}
    Start-Task "Restore dependencies: $p" ('Set-Location -LiteralPath '+(Quote-PS $p)+'; '+$cmd+'; if($LASTEXITCODE -ne 0){throw "Dependency restore failed: $LASTEXITCODE"}')
}
function Refresh-DevTools {
    $rows=@(foreach($n in @('git.exe','code.cmd','uv.exe','python.exe','node.exe','npm.cmd','pnpm.cmd','gh.exe','pwsh.exe','wsl.exe','docker.exe')){
        $c=Get-Command $n -ErrorAction SilentlyContinue | Select-Object -First 1
        [pscustomobject]@{Tool=$n;Status=$(if($c){'Found on PATH'}else{'Not found on PATH'});Path=$(if($c){$c.Source}else{''})}
    })
    Fill-Grid $devToolsGrid $rows @('Tool','Status','Path')
}
function Refresh-All {
    Require-Drive
    $driveLabels['D'].Text="D: Seagate | Offline or not recognized"; $driveBars['D'].Value=0
    foreach($d in @(Get-DriveSnapshot)){
        $used=[math]::Round($d.UsedBytes/1GB,2);$free=[math]::Round($d.FreeBytes/1GB,2)
        $percent=if($d.TotalBytes -gt 0){[int][math]::Round(100*$d.UsedBytes/$d.TotalBytes)}else{0}
        $driveLabels[$d.Drive].Text="$($d.Drive):   $($d.Label)`r`n$free GiB free  |  $used GiB used"
        $driveBars[$d.Drive].Value=[Math]::Max(0,[Math]::Min(100,$percent))
    }
    Refresh-Reports; Refresh-Cleanup; Refresh-Config; Refresh-Apps; Refresh-Projects; Refresh-DevTools
    if($script:reports.Count -gt 0){
        $latest=$script:reports[0]
        $meta=ConvertFrom-Json -InputObject (Get-Content -LiteralPath (Join-Path $latest.FullName 'Complete.json') -Raw)
        $summary.Text="Latest completed audit: $(Get-AuditDate $latest)`r`n$($meta.Files) files scanned  |  $($meta.ScanErrors) scan issues  |  $($script:reports.Count) completed snapshots"
    }else{$summary.Text='No completed audits. Click Run storage audit to create a baseline.'}
}
function Get-PackageId {
    $id=$package.Text.Trim()
    if($id -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]+$'){throw 'Enter a valid Winget package ID (for example Git.Git).'}
    $id
}
function Package-Details {
    $id=Get-PackageId
    Start-Task "Package details: $id" ('& winget.exe show --id '+(Quote-PS $id)+' --exact --source winget --disable-interactivity; if($LASTEXITCODE -ne 0){throw "Winget show failed: $LASTEXITCODE"}')
}
function Package-Action([string]$action) {
    $id=Get-PackageId; $loc=$location.Text.Trim()
    if($action -eq 'uninstall' -and $loc){throw 'Clear the optional installation folder before uninstalling.'}
    if($loc){Assert-ExternalPath $loc}
    if($loc -and ($loc -notmatch '^[CD]:\\' -or -not (Test-Path -LiteralPath $loc -PathType Container))){throw 'Choose an existing folder on C: or D:.'}
    if(-not (Ask "$action package $id?`r`n`r`nThe operation will be tracked. Installer agreements and UAC prompts may require your attention. Uninstalling may leave user data behind.")){return}
    $cmd='& '+(Quote-PS (Join-Path $engine 'Install-Tracked.ps1'))+' -Id '+(Quote-PS $id)+' -Action '+(Quote-PS $action)+' -Apply -DashboardConfirmed'
    if($loc){$cmd+=' -Location '+(Quote-PS $loc)}
    Start-Task "$action $id" $cmd
}
function Selected-Candidate {
    if($cleanupGrid.SelectedRows.Count -ne 1){throw 'Select one candidate row first.'}
    [string]$cleanupGrid.SelectedRows[0].Cells['Path'].Value
}
function Cleanup-Action([bool]$apply){
    $path=Selected-Candidate
    Assert-ExternalPath $path
    if($apply -and -not (Ask "Permanently delete this project dependency directory?`r`n`r`n$path`r`n`r`nThis bypasses the Recycle Bin. Close related apps and ensure your dependencies can be rebuilt and any unique files are backed up. The engine will revalidate the path.")){return}
    $cmd='& '+(Quote-PS (Join-Path $engine 'Cleanup-PC.ps1'))+' -Path '+(Quote-PS $path)
    if($apply){$cmd+=' -Apply -Confirm:$false -DashboardConfirmed'}
    Start-Task $(if($apply){'Cleanup deletion'}else{'Cleanup preview'}) $cmd
}
function New-Shortcut {
    $desktop=[Environment]::GetFolderPath('DesktopDirectory')
    $path=Join-Path $desktop 'PC Control Center.lnk'
    if((Test-Path -LiteralPath $path) -and -not (Ask 'Replace the existing PC Control Center shortcut?')){return}
    $shell=New-Object -ComObject WScript.Shell; $shortcut=$shell.CreateShortcut($path)
    $shortcut.TargetPath=Join-Path $PSHOME 'powershell.exe'
    $shortcut.Arguments='-NoLogo -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "'+(Join-Path $PSScriptRoot 'Dashboard.ps1')+'"'
    $shortcut.WorkingDirectory=$PSScriptRoot; $shortcut.Description='Local PC storage and software management'; $shortcut.Save()
    Alert 'Desktop shortcut created. The Seagate drive is optional.'
}
# Wire events only after controls and functions exist.
$reportPick.Add_SelectedIndexChanged({
    try { if($script:refreshingReports){return}; if($reportPick.SelectedIndex -ge 0 -and $reportPick.SelectedIndex -lt $script:reports.Count){$script:selectedAudit=$script:reports[$reportPick.SelectedIndex].FullName;Refresh-ReportGrid} }catch{$status.Text=$_.Exception.Message}
})
$compareTo.Add_SelectedIndexChanged({if(-not $script:refreshingReports){Update-AuditNameInput}})
$viewPick.Add_SelectedIndexChanged({try{Refresh-ReportGrid}catch{$status.Text=$_.Exception.Message}})
$filter.Add_TextChanged({try{Refresh-ReportGrid}catch{$status.Text=$_.Exception.Message}})
$timer=New-Object Windows.Forms.Timer; $timer.Interval=1200
function Read-TaskLog([string]$path){
    if($path -and (Test-Path -LiteralPath $path)){try{(Get-Content -LiteralPath $path -Tail 220 -ErrorAction Stop) -join "`r`n"}catch{''}}else{''}
}
# Never discard non-routine or unparseable stderr. Raw logs remain unchanged.
function Read-TaskErrors([string]$path){
    if(-not $path -or -not (Test-Path -LiteralPath $path)){return ''}
    try {
        $raw=Get-Content -LiteralPath $path -Raw -ErrorAction Stop
        if([string]::IsNullOrWhiteSpace($raw)){return ''}
        if($raw -match '^#< CLIXML\s*'){
            $xmlText=$raw -replace '^#< CLIXML\s*',''
            try {
                $doc=New-Object System.Xml.XmlDocument
                $doc.XmlResolver=$null
                $doc.LoadXml($xmlText)
                if($doc.DocumentType -or $doc.DocumentElement.LocalName -ne 'Objs'){return $raw}
                $records=@($doc.DocumentElement.ChildNodes | Where-Object { $_.NodeType -eq [System.Xml.XmlNodeType]::Element })
                $other=@($records | Where-Object { $_.GetAttribute('S') -notin @('progress','information') })
                if($records.Count -gt 0 -and $other.Count -eq 0){return ''}
            } catch { }
        }
        # Preserve text, error records, warnings and mixed or incomplete XML.
        return $raw
    } catch { return '' }
}
$timer.Add_Tick({
    if($null -eq $script:task){return}
    try{
        $t=$script:task
        if(-not $t.Elevated){
            $message=(Read-TaskLog $t.Output);$errors=(Read-TaskErrors $t.Error)
            if($errors){$message+="`r`n`r`n--- STDERR (review) ---`r`n$errors"}
            if($message -and $activity.Text -ne $message){$activity.Text=$message;$activity.SelectionStart=$activity.TextLength;$activity.ScrollToCaret()}
        }
        if($t.Process.HasExited){
            $code=$null; $workerResult=$null
            if($t.Elevated){
                $result='Console closed. Review its original output and optimization logs to verify success.'
            }else{
                try { $t.Process.WaitForExit(); $code=$t.Process.ExitCode } catch { }
                # Read final output after the child has exited, not just the last timer tick.
                $message=Read-TaskLog $t.Output; $errors=Read-TaskErrors $t.Error
                if($errors){$message+="`r`n`r`n--- STDERR (review) ---`r`n$errors"}
                $activity.Text=$message
                if(Test-Path -LiteralPath $t.Completion){
                    try {
                        $rawCode=(Get-Content -LiteralPath $t.Completion -Raw -ErrorAction Stop).Trim()
                        if($rawCode -match '^[01]$'){$workerResult=[int]$rawCode}
                    }catch{ }
                }
                if(($null -ne $code -and $code -ne 0) -or $workerResult -eq 1){
                    $result="Operation failed or was cancelled (process exit: $code; worker result: $workerResult). Review output."
                }elseif($workerResult -eq 0){
                    $result='Operation finished (worker confirmed success). Review output for details.'
                    if($errors){$result+=' Standard error contains additional diagnostics.'}
                }else{
                    $result='Operation ended, but completion could not be verified. Review the saved output and logs before retrying.'
                }
            }
            $activity.AppendText("`r`n`r`n$result`r`nRecords: $($t.Folder)")
            $t.Process.Dispose(); $script:task=$null; Set-Busy $false; $status.Text=$result
            try{Refresh-All}catch{$status.Text="Operation ended; refresh failed: $($_.Exception.Message)"}
        }
    }catch{$status.Text="Activity monitor: $($_.Exception.Message)"}
})
$form.Add_FormClosing({param($sender,$eventArgs) if($null -ne $script:task){$eventArgs.Cancel=$true;Alert 'An operation is still running. Wait until it finishes to avoid interrupting an installation or cleanup.'}})
try { Refresh-All } catch { $status.Text="Initial refresh failed: $($_.Exception.Message)"; Alert $status.Text }
$timer.Start()
[void]$form.ShowDialog()
$timer.Stop();$timer.Dispose();$form.Dispose()
