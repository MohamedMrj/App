#requires -Version 5.1
# PC Control Center - local Windows Forms UI, no network listener or resident service.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$root = Join-Path $env:LOCALAPPDATA 'SystemManagement'
$engine = Join-Path $PSScriptRoot 'Engine'
. "$engine\Common.ps1"
. "$engine\Worker.ps1"
. "$engine\Projects.ps1"
. "$engine\Help.ps1"
$appVersion = $script:PccVersion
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
$form.Text = "PC Control Center $appVersion | SystemManagement"
$form.KeyPreview = $true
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
    # Numeric columns sort as numbers (cells hold invariant-culture strings).
    $g.Add_SortCompare({ param($sender,$e)
        $a=0.0; $b=0.0; $inv=[Globalization.CultureInfo]::InvariantCulture; $st=[Globalization.NumberStyles]::Float
        if([double]::TryParse([string]$e.CellValue1,$st,$inv,[ref]$a) -and [double]::TryParse([string]$e.CellValue2,$st,$inv,[ref]$b)){ $e.SortResult=$a.CompareTo($b); $e.Handled=$true }
    })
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
function Quote-PS([string]$s) { ConvertTo-PSLiteral $s }
function Set-Busy([bool]$busy) {
    foreach($b in $script:busyButtons){$b.Enabled=-not $busy}
    if($cancelButton){$cancelButton.Enabled=$busy -and $null -ne $script:task -and -not $script:task.Elevated}
}
# Use a child Windows PowerShell 5.1 process to keep the dashboard responsive.
# User strings are quoted as PowerShell literals, never interpreted as commands.
# Worker logic (completion marker, CLIXML filtering) lives in Engine\Worker.ps1.
# $onSuccess runs on the UI thread only when the worker confirms success; it
# receives the task folder, so engines can hand back structured results.
function Start-Task([string]$label,[string]$command,[scriptblock]$onSuccess=$null,[string]$cancelWarning='') {
    Require-Drive
    if($null -ne $script:task){throw 'Another operation is already running.'}
    $dir=New-RunFolder (Join-Path $root 'Logs\Dashboard') 'Task'
    $w=Start-WorkerProcess $command $dir
    $script:task=[pscustomobject]@{Process=$w.Process;Label=$label;Output=$w.Output;Error=$w.Error;Folder=$dir;Elevated=$false;Completion=$w.Completion;OnSuccess=$onSuccess;Cancelled=$false;CancelWarning=$cancelWarning}
    Set-Busy $true; $status.Text="Running: $label"; $activity.Text="Starting $label..."; $tabs.SelectedTab=$activityTab
}
function Cancel-Task {
    $t=$script:task
    if($null -eq $t -or $t.Elevated){return}
    $msg="Cancel '$($t.Label)'?`r`n`r`nThe worker and any programs it started are stopped immediately."
    if($t.CancelWarning){$msg+="`r`n`r`n$($t.CancelWarning)"}
    if(-not (Ask $msg)){return}
    $t.Cancelled=$true
    try{[IO.File]::WriteAllText((Join-Path $t.Folder 'Cancelled.txt'),(Get-Date).ToString('o'))}catch{}
    Stop-WorkerTree $t.Process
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
[void](Btn $quick 'Quick audit (C: only)' { Run-Audit $true })
[void](Btn $quick 'Open latest report' { Open-Latest } $false)
[void](Btn $quick 'Development folder' { Open-Local 'C:\Development' } $false)
[void](Btn $quick 'Management logs' { Open-Local (Join-Path $root 'Logs') } $false)
$overviewBody.Controls.Add((Text-Label 'No automatic deletion. Audits are read-only apart from their own reports. Keep a separate backup of important files.' 10))
$overviewBar=Panel-Flow
[void](Btn $overviewBar 'Refresh dashboard' { Refresh-All } $false)
[void](Btn $overviewBar 'Import old D: history' { Start-Task 'Import previous history' ('& '+(Quote-PS (Join-Path $PSScriptRoot 'Import-History.ps1'))) })
[void](Btn $overviewBar 'Create desktop shortcut' { New-Shortcut } $false)
[void](Btn $overviewBar 'Register external drive' { Register-ExternalDrive } $false)
[void](Btn $overviewBar 'Help (F1)' { Show-Help 'Overview' } $false)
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
$projectsBar.Controls.Add((Text-Label 'Project Manager | active C: projects, external and archived projects' 15 $true))
$projectRow=Panel-Flow; $projectsBar.Controls.Add($projectRow)
[void](Btn $projectRow 'Scan projects' { Scan-Projects })
[void](Btn $projectRow 'Open folder' { Open-Local (Selected-Project).Path } $false)
[void](Btn $projectRow 'Open in VS Code' { Open-ProjectCode } $false)
[void](Btn $projectRow 'Project details' { Show-ProjectDetails } $false)
[void](Btn $projectRow 'New local folder' { New-ProjectFolder })
[void](Btn $projectRow 'Restore dependencies' { Restore-ProjectDependencies })
$projectRow2=Panel-Flow; $projectsBar.Controls.Add($projectRow2)
[void](Btn $projectRow2 'Archive to external drive...' { Start-ArchivePreflight })
[void](Btn $projectRow2 'Remove local copy...' { Start-RemoveSource })
[void](Btn $projectRow2 'Copy / restore to C:...' { Start-ProjectRestore })
[void](Btn $projectRow2 'Verify archive' { Start-ArchiveVerify })
[void](Btn $projectRow2 'Help' { Show-Help 'Projects' } $false)
$projectRow3=Panel-Flow; $projectsBar.Controls.Add($projectRow3); $projectRow3.Controls.Add((Text-Label 'Show'))
$projectView=New-Object Windows.Forms.ComboBox; $projectView.DropDownStyle='DropDownList'; $projectView.Width=170
[void]$projectView.Items.AddRange([object[]]@('Projects','Archives')); $projectView.SelectedIndex=0; $projectRow3.Controls.Add($projectView)
$projectRow3.Controls.Add((Text-Label 'Filter')); $projectFilter=Box-Input $projectRow3 220
$projectInfo=Text-Label 'Click Scan projects to measure sizes and Git state (read-only).' 9; $projectRow3.Controls.Add($projectInfo)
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
[void](Btn $toolsRow 'Portable apps folder' { Open-Local 'C:\Software\Portable' } $false)
[void](Btn $toolsRow 'Original baseline inventory' { Open-Local (Join-Path $root 'Inventory') } $false)
[void](Btn $toolsRow 'Dashboard files' { Open-Local $PSScriptRoot } $false)
Tab-Layout $systemTab $systemBody $systemBar
# Help & Documentation: the PC Management Handbook (Docs\Handbook.md).
$helpTab=Tab-New 'Help'
$helpSplit=New-Object Windows.Forms.SplitContainer; $helpSplit.Dock='Fill'; $helpSplit.SplitterDistance=330; $helpSplit.FixedPanel='Panel1'
$helpSearchBar=Panel-Flow 'TopDown'; $helpSearchBar.WrapContents=$false; $helpSearchBar.Dock='Top'
$helpSearchBar.Controls.Add((Text-Label 'Search the handbook' 11 $true))
$helpSearch=Box-Input $helpSearchBar 290
$helpCount=Text-Label '' 9; $helpSearchBar.Controls.Add($helpCount)
$helpList=New-Object Windows.Forms.ListBox; $helpList.Dock='Fill'; $helpList.IntegralHeight=$false; $helpList.Font=New-Object Drawing.Font('Segoe UI',10)
$helpSplit.Panel1.Controls.Add($helpList); $helpSplit.Panel1.Controls.Add($helpSearchBar)
$helpView=New-Object Windows.Forms.RichTextBox; $helpView.Dock='Fill'; $helpView.ReadOnly=$true; $helpView.BackColor=[Drawing.Color]::White; $helpView.BorderStyle='None'; $helpView.DetectUrls=$true
$helpView.Add_LinkClicked({param($s,$e) if($e.LinkText -match '^https://'){Start-Process $e.LinkText}})
$helpCmdBar=Panel-Flow; $helpCmdBar.Dock='Bottom'
$helpCmdBar.Controls.Add((Text-Label 'Commands in this section'))
$helpCmds=New-Object Windows.Forms.ComboBox; $helpCmds.DropDownStyle='DropDownList'; $helpCmds.Width=430; $helpCmds.Font=New-Object Drawing.Font('Consolas',9.5); $helpCmdBar.Controls.Add($helpCmds)
[void](Btn $helpCmdBar 'Copy command' { Copy-HelpCommand } $false)
[void](Btn $helpCmdBar 'Copy section text' { if($script:helpCurrent){[Windows.Forms.Clipboard]::SetText($script:helpCurrent.Body);$status.Text='Section copied to the clipboard.'} } $false)
[void](Btn $helpCmdBar 'Open handbook file' { Open-Local (Get-HandbookPath) } $false)
$helpSplit.Panel2.Controls.Add($helpView); $helpSplit.Panel2.Controls.Add($helpCmdBar)
$helpTab.Controls.Add($helpSplit)
$helpTab.Controls.Add((New-Object Windows.Forms.Label -Property @{Text='Press F1 on any tab for the matching handbook section. Commands are copied, never run automatically: read them before pasting into a terminal.';Dock='Top';Height=26;Padding=(New-Object Windows.Forms.Padding(8,6,8,0))}))
# Activity
$activityTab=Tab-New 'Activity'; $activityBar=Panel-Flow
$cancelButton=Btn $activityBar 'Cancel operation' { Cancel-Task } $false
$cancelButton.BackColor=[Drawing.Color]::FromArgb(176,48,48); $cancelButton.Enabled=$false
[void](Btn $activityBar 'Open task logs' { Open-Local (Join-Path $root 'Logs\Dashboard') } $false)
[void](Btn $activityBar 'Back to overview' { $tabs.SelectedTab=$overview } $false)
$activity=New-Object Windows.Forms.TextBox; $activity.Multiline=$true; $activity.ReadOnly=$true; $activity.ScrollBars='Both'; $activity.WordWrap=$false; $activity.Font=New-Object Drawing.Font('Consolas',10); $activity.BackColor=[Drawing.Color]::White; $activity.Text='Ready. Start an operation using the dashboard.'
Tab-Layout $activityTab $activity $activityBar
# Actions and report loading. All long-running operations use the worker above.
function Run-Audit([bool]$localOnly=$false) {
    $cmd='& '+(Quote-PS (Join-Path $engine 'Audit-PC.ps1'))
    if($localOnly){$cmd+=' -LocalOnly'}
    Start-Task $(if($localOnly){'Storage audit (C: only)'}else{'Storage audit'}) $cmd $null 'The cancelled audit is kept as Incomplete and is never used as a baseline or comparison.'
}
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
        # Invariant culture: cell values are invariant strings; sv-SE uses a decimal comma.
        if([double]::TryParse([string]$row.Cells[$column].Value,[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$v)){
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
# ---- Project Manager -------------------------------------------------------
# The grid merges a live, cheap folder listing with the cached scan index
# (Logs\Projects\ProjectIndex.json). Projects on an offline external drive
# stay visible from the cache, marked offline: absent is not deleted.
$script:projectIndex=@{}; $script:projectIndexTime=''
function MB($b){ if($null -eq $b -or $b -eq ''){''}else{[string][math]::Round(([double]$b)/1MB,1)} }
function Load-ProjectIndex {
    $script:projectIndex=@{}; $script:projectIndexTime=''
    $p=Get-ProjectIndexPath
    if(-not (Test-Path -LiteralPath $p)){return}
    try{
        $idx=ConvertFrom-Json -InputObject (Get-Content -LiteralPath $p -Raw)
        $script:projectIndexTime=[string]$idx.ScannedAt
        foreach($r in $idx.Projects){ if($null -ne $r){ $script:projectIndex[([string]$r.Path).ToLowerInvariant()]=$r } }
    }catch{ $status.Text="Project index unreadable: $($_.Exception.Message)" }
}
function Get-Prop($o,[string]$n){ if($null -ne $o -and $o.PSObject.Properties[$n]){$o.$n}else{$null} }
function Refresh-Projects {
    Load-ProjectIndex
    $settings=Get-PccSettings; $online=Test-ExternalDrive
    $term=$projectFilter.Text.Trim()
    if([string]$projectView.SelectedItem -eq 'Archives'){
        $rows=@(foreach($m in @(Get-ArchiveRecords)){
            $state=[string]$m.Status
            if($state -eq 'Verified'){ $state=if($m.SourceRemoved){'Verified; local copy removed'}elseif($m.PSObject.Properties['LeftoverPath']){"Verified; local removal PARTIAL - see $($m.LeftoverPath)"}else{'Verified; local copy still on C:'} }
            elseif($state -eq 'Copying' -and -not ($script:task -and $script:task.Label -like "Archive $($m.ProjectName)*")){ $state='Interrupted (incomplete; not usable)' }
            [pscustomobject]@{Project=$m.ProjectName;Status=$state;Archived=$(try{([datetime]$m.Completed).ToString('yyyy-MM-dd HH:mm')}catch{''});Files=$m.FileCount;SizeMB=(MB $m.TotalBytes);Restores=@($m.Restores).Count;Drive=$(if($online){'Online'}else{'Offline'});ArchivePath=$m.ArchivePath;SourcePath=$m.SourcePath;Id=$m.Id}
        })
        if($term){$rows=@($rows | Where-Object { ($_.Project+' '+$_.ArchivePath+' '+$_.Status).IndexOf($term,[StringComparison]::OrdinalIgnoreCase) -ge 0 })}
        Fill-Grid $projectsGrid $rows @('Project','Status','Archived','Files','SizeMB','Restores','Drive','ArchivePath','SourcePath','Id')
        $projectInfo.Text="$($rows.Count) archive record(s), kept on C: | external drive $(if($online){'online'}else{'offline: archives listed from local records'})"
        return
    }
    $seen=@{}
    $rows=New-Object 'System.Collections.Generic.List[object]'
    foreach($f in @(Get-ProjectFolders $settings)){
        $key=$f.Path.ToLowerInvariant(); $seen[$key]=$true
        $rows.Add((ConvertTo-ProjectRow $f.Path $f.Location $script:projectIndex[$key] ''))
    }
    foreach($key in @($script:projectIndex.Keys)){
        if($seen.ContainsKey($key)){continue}
        $r=$script:projectIndex[$key]
        if(-not $online -and ([string]$r.Location -ne 'Active (C:)')){ $rows.Add((ConvertTo-ProjectRow $r.Path $r.Location $r 'Drive offline (last scan)')) }
        elseif([string]$r.Location -eq 'Active (C:)'){ $rows.Add((ConvertTo-ProjectRow $r.Path $r.Location $r 'Not found now (moved, renamed or removed)')) }
    }
    $list=$rows.ToArray()   # not @(): PS 5.1 binder bug with generic lists
    if($term){$list=@($list | Where-Object { ((@($_.PSObject.Properties | ForEach-Object {[string]$_.Value})) -join ' ').IndexOf($term,[StringComparison]::OrdinalIgnoreCase) -ge 0 })}
    Fill-Grid $projectsGrid $list @('Name','Location','Status','Types','Branch','Git','SizeMB','SourceMB','DependenciesMB','GitMB','LastActivity','Path')
    foreach($row in $projectsGrid.Rows){
        $g=[string]$row.Cells['Git'].Value; $s=[string]$row.Cells['Status'].Value
        if($g -and $g -ne 'Clean' -and $g -ne 'No Git'){$row.Cells['Git'].Style.ForeColor=[Drawing.Color]::DarkOrange}
        if($s -match 'offline|Not found|failed'){$row.DefaultCellStyle.ForeColor=[Drawing.Color]::Gray}
        elseif($s -match 'Inactive'){$row.Cells['Status'].Style.ForeColor=[Drawing.Color]::SteelBlue}
    }
    $when=if($script:projectIndexTime){try{([datetime]$script:projectIndexTime).ToString('yyyy-MM-dd HH:mm')}catch{$script:projectIndexTime}}else{'never'}
    $projectInfo.Text="$($list.Count) project(s) | last scan: $when | external drive $(if($online){'online'}else{'offline: external projects shown from last scan'})"
}
function ConvertTo-ProjectRow([string]$path,[string]$location,$r,[string]$state){
    if(-not $state){
        if($null -eq $r){$state='Not scanned'}
        elseif(Get-Prop $r 'ScanError'){$state='Scan failed'}
        elseif(Get-Prop $r 'Inactive'){$state='Inactive'}
        else{$state='Active'}
    }
    [pscustomobject]@{
        Name=(Split-Path -Leaf $path); Location=$location; Status=$state
        Types=[string](Get-Prop $r 'Types'); Branch=[string](Get-Prop $r 'GitBranch'); Git=[string](Get-Prop $r 'GitState')
        SizeMB=(MB (Get-Prop $r 'TotalBytes')); SourceMB=(MB (Get-Prop $r 'SourceBytes')); DependenciesMB=(MB (Get-Prop $r 'GeneratedBytes')); GitMB=(MB (Get-Prop $r 'GitBytes'))
        LastActivity=[string](Get-Prop $r 'LastActivity'); Path=$path
    }
}
function Selected-Project {
    if([string]$projectView.SelectedItem -ne 'Projects'){throw 'Switch Show to Projects and select a project.'}
    if($projectsGrid.SelectedRows.Count -ne 1){throw 'Select one project first.'}
    $p=[string]$projectsGrid.SelectedRows[0].Cells['Path'].Value
    $loc=[string]$projectsGrid.SelectedRows[0].Cells['Location'].Value
    Assert-ExternalPath $p
    if(-not (Test-Path -LiteralPath $p -PathType Container)){throw 'Project unavailable (offline drive or moved).'}
    [pscustomobject]@{Path=$p;Location=$loc;Name=(Split-Path -Leaf $p)}
}
function Selected-Archive {
    if([string]$projectView.SelectedItem -ne 'Archives'){throw 'Switch Show to Archives and select an archive record.'}
    if($projectsGrid.SelectedRows.Count -ne 1){throw 'Select one archive record first.'}
    Read-ArchiveManifest ([string]$projectsGrid.SelectedRows[0].Cells['Id'].Value)
}
function Open-ProjectCode { $p=(Selected-Project).Path; $exe=(Get-Command code.cmd -ErrorAction Stop).Source; & $exe $p }
function PM-Command([string]$args2){ '& '+(Quote-PS (Join-Path $engine 'Project-Manager.ps1'))+' '+$args2 }
function Scan-Projects { Start-Task 'Scan projects (read-only)' (PM-Command '-Action Scan') { $tabs.SelectedTab=$projectsTab } }
function Show-ProjectDetails {
    $p=Selected-Project
    $r=$script:projectIndex[$p.Path.ToLowerInvariant()]
    if($null -eq $r){throw 'Not scanned yet. Click Scan projects first.'}
    $lines=New-Object 'System.Collections.Generic.List[string]'
    $lines.Add("$($r.Name)  |  $($r.Location)"); $lines.Add($r.Path); $lines.Add('')
    $lines.Add("Type: $($r.Types)   Package manager: $($r.PackageManager)   Lockfiles: $($r.Lockfiles)")
    if(Get-Prop $r 'UnityVersion'){$lines.Add("Unity editor: $($r.UnityVersion)")}
    $lines.Add("Git: $($r.GitState)   Branch: $($r.GitBranch)")
    if(Get-Prop $r 'GitError'){$lines.Add("Git error: $($r.GitError)")}
    $lines.Add(''); $lines.Add("Total $(Format-Bytes $r.TotalBytes) in $($r.FileCount) files")
    $lines.Add("  Source and project files: $(Format-Bytes $r.SourceBytes)")
    $lines.Add("  Dependencies / generated: $(Format-Bytes $r.GeneratedBytes)")
    $lines.Add("  Git history (.git): $(Format-Bytes $r.GitBytes)")
    foreach($g in @($r.GeneratedDirs)){ if($null -ne $g){ $lines.Add("     $($g.Path)  [$($g.Kind)]  $(Format-Bytes $g.Bytes)") } }
    $lines.Add(''); $lines.Add("Last activity: $($r.LastActivity)   Inactive (> $((Get-PccSettings).InactiveDays) days): $($r.Inactive)")
    if(@($r.Sensitive).Count){$lines.Add("Credential/database-like files (kept, never deleted by cleanup): $(@($r.Sensitive) -join ', ')")}
    if(@($r.LinksInSource).Count){$lines.Add("Links inside project files: $(@($r.LinksInSource) -join ', ')")}
    if([int]$r.LongPaths){$lines.Add("Long paths (248+ chars): $($r.LongPaths)")}
    $lines.Add(''); $lines.Add("Scanned: $($r.ScannedAt). Sizes are logical bytes; hard links (pnpm) may be counted more than once.")
    Show-TextDialog "Project details: $($r.Name)" ($lines -join "`r`n") | Out-Null
}
# Scrollable read-only text dialog; optional checkbox and typed confirmation.
function Show-TextDialog([string]$title,[string]$text,[string]$okText='',[string]$checkText='',[string]$typeToConfirm=''){
    $d=New-Object Windows.Forms.Form; $d.Text=$title; $d.Size=New-Object Drawing.Size(900,620); $d.StartPosition='CenterParent'; $d.Font=$font; $d.MinimizeBox=$false
    $box=New-Object Windows.Forms.TextBox; $box.Multiline=$true; $box.ReadOnly=$true; $box.ScrollBars='Both'; $box.WordWrap=$true; $box.Dock='Fill'; $box.Font=New-Object Drawing.Font('Consolas',10); $box.BackColor=[Drawing.Color]::White; $box.Text=$text
    $bar=Panel-Flow; $bar.Dock='Bottom'
    $check=$null; $typed=$null
    if($checkText){$check=New-Object Windows.Forms.CheckBox; $check.Text=$checkText; $check.AutoSize=$true; $check.Margin=New-Object Windows.Forms.Padding(8,12,8,4); $bar.Controls.Add($check)}
    if($typeToConfirm){$bar.Controls.Add((Text-Label "Type $typeToConfirm to confirm")); $typed=Box-Input $bar 220}
    $ok=$null
    if($okText){$ok=New-Object Windows.Forms.Button; $ok.Text=$okText; $ok.AutoSize=$true; $ok.MinimumSize=New-Object Drawing.Size(140,34); $ok.DialogResult='OK'; $bar.Controls.Add($ok)}
    $cancel=New-Object Windows.Forms.Button; $cancel.Text=$(if($okText){'Cancel'}else{'Close'}); $cancel.AutoSize=$true; $cancel.MinimumSize=New-Object Drawing.Size(110,34); $cancel.DialogResult='Cancel'; $bar.Controls.Add($cancel); $d.CancelButton=$cancel
    if($ok -and $typed){ $ok.Enabled=$false; $typed.Tag=@{Ok=$ok;Expected=$typeToConfirm}; $typed.Add_TextChanged({param($s,$e) $s.Tag.Ok.Enabled=($s.Text -ceq $s.Tag.Expected)}) }
    $d.Controls.Add($box); $d.Controls.Add($bar)
    try{
        $res=$d.ShowDialog($form)
        [pscustomobject]@{OK=($res -eq [Windows.Forms.DialogResult]::OK);Checked=$(if($check){$check.Checked}else{$false})}
    }finally{$d.Dispose()}
}
function Format-Preflight($pre){
    $l=New-Object 'System.Collections.Generic.List[string]'
    $l.Add("Project:      $($pre.ProjectPath)"); $l.Add("Archive to:   $($pre.ArchivePath)")
    $l.Add("Size:         $(Format-Bytes $pre.TotalBytes) in $($pre.FileCount) files; $(Format-Bytes $pre.ArchiveBytes) will be copied")
    $l.Add("Free on archive drive: $(Format-Bytes $pre.FreeBytes)")
    $l.Add("Git:          $($pre.Report.GitState)$(if($pre.Report.GitBranch){' on '+$pre.Report.GitBranch})")
    $l.Add('')
    if(@($pre.Blockers).Count){$l.Add('CANNOT ARCHIVE:'); foreach($b in $pre.Blockers){$l.Add("  x $b")}; $l.Add('')}
    if(@($pre.Warnings).Count){$l.Add('Please review:'); foreach($w in $pre.Warnings){$l.Add("  ! $w")}; $l.Add('')}
    $l.Add('What happens: every file is copied to a staging folder on the external drive while computing SHA-256,')
    $l.Add('then re-read and verified, then the staging folder is renamed. The project on C: is NOT modified.')
    $l.Add('Removing the C: copy is a separate step with its own re-verification and confirmation.')
    $l -join "`r`n"
}
function Start-ArchivePreflight {
    $p=Selected-Project
    if($p.Location -ne 'Active (C:)'){throw 'Only active projects on C: can be archived. External projects are already on the external drive.'}
    $exclude=Ask "Leave regeneratable dependency folders (node_modules, .venv, Unity Library) out of the archive?`r`n`r`nYes = smaller, faster archive; only folders with a lockfile are left out, and they must be reinstalled after restore.`r`nNo = archive everything exactly as it is."
    $flag=$(if($exclude){' -ExcludeDependencies'}else{''})
    Start-Task "Archive preflight: $($p.Name) (read-only)" (PM-Command ('-Action Preflight -Path '+(Quote-PS $p.Path)+$flag+' -ResultFolder __TASK_FOLDER__')) {
        param($folder)
        $pre=ConvertFrom-Json -InputObject (Get-Content -LiteralPath (Join-Path $folder 'Preflight.json') -Raw)
        $text=Format-Preflight $pre
        if(@($pre.Blockers).Count){ Show-TextDialog 'Archive not possible' $text | Out-Null; return }
        $answer=Show-TextDialog "Archive $($pre.ProjectName)?" $text 'Archive (copy + verify)' 'I have reviewed the warnings above'
        if(-not $answer.OK){ $status.Text='Archive cancelled. Nothing was changed.'; return }
        if(@($pre.Warnings).Count -and -not $answer.Checked){ Alert 'Tick the review box to confirm you read the warnings. Nothing was changed.'; return }
        $excl=$(if(@($pre.Excluded).Count){' -ExcludeDependencies'}else{''})
        Start-Task "Archive $($pre.ProjectName) to external drive" (PM-Command ('-Action Archive -Path '+(Quote-PS $pre.ProjectPath)+$excl+' -ResultFolder __TASK_FOLDER__')) {
            param($f2)
            $m=ConvertFrom-Json -InputObject (Get-Content -LiteralPath (Join-Path $f2 'Archive.json') -Raw)
            $projectView.SelectedIndex=1; Refresh-Projects; $tabs.SelectedTab=$projectsTab
            Alert "Archive VERIFIED: $($m.FileCount) files at`r`n$($m.ArchivePath)`r`n`r`nThe project is still on C:. To free the space, select it under Show: Archives and click 'Remove local copy...'."
        } 'Cancelling leaves the project on C: untouched. A partial .pcc-staging folder may remain on the external drive and is reported in the archive record.'
    }
}
function Start-RemoveSource {
    $m=Selected-Archive
    if($m.Status -ne 'Verified'){throw "This archive is '$($m.Status)'. Only verified archives allow removing the local copy."}
    if($m.SourceRemoved){throw 'The local copy was already removed.'}
    if(-not (Test-ExternalDrive -NoCache)){throw 'Connect the external drive: the archive must be re-verified before anything is deleted.'}
    $text=@(
        "Project on C::     $($m.SourcePath)"
        "Verified archive:  $($m.ArchivePath)  ($($m.FileCount) files, $(Format-Bytes $m.TotalBytes))"
        "Archived:          $($m.Completed)"
        ''
        'Before deleting, the engine will:'
        '  1. re-read every archived file and compare its SHA-256 with the manifest;'
        '  2. rename the C: folder to .pcc-deleting-... (this fails if any program, terminal or editor'
        '     is using it, so nothing can change it during removal);'
        '  3. re-hash every C: file and require an exact match with the archive (content, names, case),'
        '     and check that excluded dependency folders have not changed since archiving.'
        'If any check fails, the folder is renamed back and NOTHING is deleted.'
        ''
        'Extra safety (recommended): safely eject and reconnect the external drive before this step,'
        'so the verification reads the archive from the disk itself, not from the Windows cache.'
        ''
        'Deletion is PERMANENT (not the Recycle Bin): the verified archive is the backup.'
        $(if(@($m.ExcludedDirectories).Count){"Excluded dependency folders (NOT in the archive, will be deleted): $(@($m.ExcludedDirectories) -join ', '). Reinstall them from lockfiles after restoring."}else{'Nothing was excluded from the archive.'})
        ''
        'Close VS Code, terminals, servers and Unity for this project first.'
    ) -join "`r`n"
    $answer=Show-TextDialog "Remove local copy of $($m.ProjectName)?" $text 'Verify and delete local copy' '' $m.ProjectName
    if(-not $answer.OK){ $status.Text='Removal cancelled. Nothing was changed.'; return }
    Start-Task "Remove local copy: $($m.ProjectName)" (PM-Command ('-Action RemoveSource -ArchiveId '+(Quote-PS $m.Id)+' -ConfirmName '+(Quote-PS $m.ProjectName)+' -ResultFolder __TASK_FOLDER__')) {
        param($f) Alert 'Local copy removed after full verification. The archive remains on the external drive.'
    } 'Cancelling during verification is safe. Cancelling during deletion leaves a partially deleted C: folder; the verified archive is unaffected.'
}
function Start-ProjectRestore {
    $view=[string]$projectView.SelectedItem
    if($view -eq 'Archives'){
        $m=Selected-Archive
        if($m.Status -ne 'Verified'){throw "This archive is '$($m.Status)' and cannot be restored by the application."}
        $target=Join-Path (Get-PccSettings).RestoreRoot $m.ProjectName
        if(-not (Ask "Restore $($m.ProjectName) to`r`n$target ?`r`n`r`nFiles are copied and verified against the archive manifest (SHA-256). Existing folders are never overwritten. The archive stays on the external drive.")){return}
        Start-Task "Restore $($m.ProjectName) to C:" (PM-Command ('-Action Restore -ArchiveId '+(Quote-PS $m.Id)+' -ResultFolder __TASK_FOLDER__')) { param($f) $projectView.SelectedIndex=0; Refresh-Projects; Alert 'Restore verified. Recreate dependencies with the project''s own package manager (Restore dependencies).' } 'Cancelling leaves a partial .pcc-staging folder under the restore root; the archive is unaffected.'
    } else {
        $p=Selected-Project
        if($p.Location -eq 'Active (C:)'){throw 'This project is already on C:. Select an external project, or switch Show to Archives.'}
        $target=Join-Path (Get-PccSettings).RestoreRoot $p.Name
        if(-not (Ask "Copy $($p.Path) to`r`n$target ?`r`n`r`nThe copy is verified with SHA-256. The external folder is kept unchanged. Existing folders are never overwritten.")){return}
        Start-Task "Copy $($p.Name) to C:" (PM-Command ('-Action Restore -Path '+(Quote-PS $p.Path)+' -ResultFolder __TASK_FOLDER__')) { param($f) Refresh-Projects; Alert 'Copy verified. The external folder was kept.' } 'Cancelling leaves a partial .pcc-staging folder under the restore root; the source is unaffected.'
    }
}
function Start-ArchiveVerify {
    $m=Selected-Archive
    Start-Task "Verify archive $($m.ProjectName) (read-only)" (PM-Command ('-Action Verify -ArchiveId '+(Quote-PS $m.Id)))
}
function New-ProjectFolder {
    $d=New-Object Windows.Forms.Form; $d.Text='New local project folder'; $d.Size=New-Object Drawing.Size(460,160); $d.StartPosition='CenterParent'
    $p=Panel-Flow; $p.Dock='Fill'; $d.Controls.Add($p); $p.Controls.Add((Text-Label 'Folder name'))
    $name=Box-Input $p 220; $ok=New-Object Windows.Forms.Button; $ok.Text='Create'; $ok.DialogResult='OK'; $p.Controls.Add($ok); $d.AcceptButton=$ok
    try { if($d.ShowDialog($form) -ne 'OK'){return}; $n=$name.Text.Trim(); if($n -notmatch '^[A-Za-z0-9][A-Za-z0-9_-]{0,79}$'){throw 'Use 1-80 letters, numbers, underscores or hyphens.'}; $target=Join-Path 'C:\Development\ActiveProjects' $n; New-Item -ItemType Directory -Path 'C:\Development\ActiveProjects' -Force | Out-Null; New-Item -ItemType Directory -Path $target -ErrorAction Stop | Out-Null; Refresh-Projects } finally {$d.Dispose()}
}
function Restore-ProjectDependencies {
    $p=(Selected-Project).Path
    $expected=Get-ExpectedPaths
    foreach($k in $expected.Keys){if([Environment]::GetEnvironmentVariable($k,'Process') -ne $expected[$k]){throw 'First use Development > Set offline-safe C: paths and restart other tools.'}}
    if($p -notmatch '^C:\\'){throw 'Restore on an active local copy under C: to avoid disconnecting a running package installation.'}
    # The project's own package manager is always used (never converted).
    $has={param($n) Test-Path -LiteralPath (Join-Path $p $n) -PathType Leaf}
    if((& $has 'uv.lock') -and (& $has 'pyproject.toml')){$cmd='& uv sync --locked';$tool='uv sync --locked'}
    elseif((& $has 'pnpm-lock.yaml') -and (& $has 'package.json')){
        if(-not (Get-Command pnpm.cmd -ErrorAction SilentlyContinue)){throw 'This project uses pnpm, but pnpm.cmd is not on PATH for this dashboard. Restart the dashboard after installing pnpm.'}
        $cmd='& pnpm.cmd install --frozen-lockfile';$tool='pnpm install --frozen-lockfile'}
    elseif((& $has 'package-lock.json') -and (& $has 'package.json')){$cmd='& npm.cmd ci';$tool='npm ci (replaces node_modules)'}
    else{throw 'No supported lockfile at project root. Supported: uv.lock, pnpm-lock.yaml or package-lock.json. Yarn/Bun/other projects: use their documented commands.'}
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
    $ext=(Get-PccSettings).ExternalDrive
    $offline="D: $($ext.Label) | Offline or not recognized"
    if(-not $ext.VolumeGuid){$offline+="`r`nNot registered: Overview > Register external drive"}
    elseif(-not (Test-ExternalDrive)){ $elsewhere=Find-ExternalDrive; if($elsewhere -and $elsewhere.Letter -ne 'D'){$offline="D: $($ext.Label) | connected as $($elsewhere.Letter): instead of D:`r`nAssign D: in Disk Management to use it"} }
    $driveLabels['D'].Text=$offline; $driveBars['D'].Value=0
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
# ---- Help & Documentation ------------------------------------------------
$script:helpSections=@(); $script:helpShown=@(); $script:helpCurrent=$null
function Load-Help {
    try { $script:helpSections=@(Read-Handbook) } catch { $script:helpSections=@(); $helpView.Text="Handbook unavailable: $($_.Exception.Message)" }
    Filter-Help
}
function Filter-Help {
    $script:helpShown=@(Find-HandbookSections $script:helpSections $helpSearch.Text.Trim())
    $helpList.BeginUpdate()
    try { $helpList.Items.Clear(); foreach($s in $script:helpShown){[void]$helpList.Items.Add($s.Display)} } finally { $helpList.EndUpdate() }
    $helpCount.Text=if($helpSearch.Text.Trim()){"$($script:helpShown.Count) matching section(s)"}else{"$($script:helpShown.Count) sections"}
    if($script:helpShown.Count){$helpList.SelectedIndex=0}else{$helpView.Clear();$helpCmds.Items.Clear()}
}
function Add-HelpText([string]$text,[float]$size=10,[Drawing.FontStyle]$style='Regular',[string]$family='Segoe UI',$back=$null){
    $helpView.SelectionStart=$helpView.TextLength; $helpView.SelectionLength=0
    $helpView.SelectionFont=New-Object Drawing.Font($family,$size,$style)
    $helpView.SelectionBackColor=if($back){$back}else{[Drawing.Color]::White}
    $helpView.AppendText($text)
}
function Show-HelpSection($s){
    $script:helpCurrent=$s
    $helpView.SuspendLayout(); $helpView.Clear()
    $codeBack=[Drawing.Color]::FromArgb(236,240,245)
    if($s.Level -eq 3 -and $s.Parent){ Add-HelpText ($s.Parent+"`n") 9 'Regular' }
    Add-HelpText ($s.Title+"`n`n") 16 'Bold'
    $inCode=$false
    foreach($line in $s.Lines){
        if($line -match '^```'){ $inCode=-not $inCode; if(-not $inCode){Add-HelpText "`n"}; continue }
        if($inCode){ Add-HelpText ('  '+$line+"`n") 9.5 'Regular' 'Consolas' $codeBack; continue }
        if($line -match '^\|\s*-'){ continue }   # table separator row
        if($line -match '^\|(.+)\|\s*$'){
            $cells=@($Matches[1] -split '\|' | ForEach-Object { ConvertTo-PlainInline $_.Trim() })
            Add-HelpText ('  - '+$cells[0]) 10 'Bold'
            if($cells.Count -gt 1){ Add-HelpText ('  >  '+(($cells | Select-Object -Skip 1) -join '  |  ')) }
            Add-HelpText "`n"; continue
        }
        Add-HelpText ((ConvertTo-PlainInline $line)+"`n")
    }
    # Highlight search words.
    foreach($w in @($helpSearch.Text.Trim() -split '\s+' | Where-Object { $_.Length -ge 2 })){
        $i=0
        while(($i=$helpView.Find($w,$i,[Windows.Forms.RichTextBoxFinds]::None)) -ge 0){ $helpView.SelectionBackColor=[Drawing.Color]::Gold; $i+=$w.Length }
    }
    $helpView.SelectionStart=0; $helpView.ScrollToCaret(); $helpView.ResumeLayout()
    $helpCmds.Items.Clear()
    foreach($c in $s.Code){ $first=($c -split "`r?`n" | Where-Object { $_ -match '\S' -and $_ -notmatch '^\s*#' } | Select-Object -First 1); if(-not $first){$first=($c -split "`r?`n")[0]}; [void]$helpCmds.Items.Add($first) }
    if($helpCmds.Items.Count){$helpCmds.SelectedIndex=0}
}
function Copy-HelpCommand {
    if(-not $script:helpCurrent -or $helpCmds.SelectedIndex -lt 0){throw 'This section has no commands.'}
    [Windows.Forms.Clipboard]::SetText($script:helpCurrent.Code[$helpCmds.SelectedIndex])
    $status.Text='Command copied. Review it and replace example names before running it in a terminal.'
}
function Show-Help([string]$topic){
    if(-not $script:helpSections.Count){Load-Help}
    if($helpSearch.Text){$helpSearch.Text=''}
    $s=Find-HelpSection $script:helpSections $topic
    $tabs.SelectedTab=$helpTab
    if($s){ for($i=0;$i -lt $script:helpShown.Count;$i++){ if($script:helpShown[$i] -eq $s){$helpList.SelectedIndex=$i;break} } }
}
function Show-ContextHelp { $name=[string]$tabs.SelectedTab.Text; if($name -eq 'Projects' -and [string]$projectView.SelectedItem -eq 'Archives'){$name='Archives'}; Show-Help $name }
$helpList.Add_SelectedIndexChanged({ try{ if($helpList.SelectedIndex -ge 0 -and $helpList.SelectedIndex -lt $script:helpShown.Count){Show-HelpSection $script:helpShown[$helpList.SelectedIndex]} }catch{$status.Text=$_.Exception.Message} })
$helpSearch.Add_TextChanged({ try{ Filter-Help }catch{$status.Text=$_.Exception.Message} })
# ---- External drive registration ------------------------------------------
function Register-ExternalDrive {
    $s=Get-PccSettings; $letter=$s.ExternalDrive.Letter
    $id=Get-VolumeIdentity $letter
    if($null -eq $id){throw "No volume is mounted as ${letter}: right now. Connect the external drive first."}
    $known=if($s.ExternalDrive.VolumeGuid){"Currently registered: volume {$($s.ExternalDrive.VolumeGuid)}, serial $($s.ExternalDrive.SerialNumber)."}else{'No drive is registered yet (the label/size rule is used).'}
    $msg="Register this volume as your external archive drive?`r`n`r`n${letter}:  label '$($id.Label)', $($id.FileSystem), $([math]::Round($id.TotalBytes/1GB)) GiB`r`nVolume {$($id.VolumeGuid)}, serial $($id.SerialNumber)`r`n`r`n$known`r`n`r`nAfter registering, any other device that receives ${letter}: is treated as offline. Only confirm if this is your Seagate drive."
    if(-not (Ask $msg)){return}
    $s.ExternalDrive.VolumeGuid=$id.VolumeGuid; $s.ExternalDrive.SerialNumber=$id.SerialNumber; $s.ExternalDrive.Label=$id.Label
    Save-PccSettings $s
    $script:ExternalCache=$null
    Refresh-All
    Alert 'External drive registered. Settings saved to Configuration\Settings.json.'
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
$projectView.Add_SelectedIndexChanged({try{Refresh-Projects}catch{$status.Text=$_.Exception.Message}})
$projectFilter.Add_TextChanged({try{Refresh-Projects}catch{$status.Text=$_.Exception.Message}})
$viewPick.Add_SelectedIndexChanged({try{Refresh-ReportGrid}catch{$status.Text=$_.Exception.Message}})
$filter.Add_TextChanged({try{Refresh-ReportGrid}catch{$status.Text=$_.Exception.Message}})
$timer=New-Object Windows.Forms.Timer; $timer.Interval=1200
# Read-TaskLog / Read-TaskErrors / Get-WorkerOutcome: Engine\Worker.ps1.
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
            $code=$null; $outcome=$null
            if($t.Elevated){
                $result='Console closed. Review its original output and optimization logs to verify success.'
            }else{
                try { $t.Process.WaitForExit(); $code=$t.Process.ExitCode } catch { }
                # Read final output after the child has exited, not just the last timer tick.
                $message=Read-TaskLog $t.Output; $errors=Read-TaskErrors $t.Error
                if($errors){$message+="`r`n`r`n--- STDERR (review) ---`r`n$errors"}
                $activity.Text=$message
                $outcome=Get-WorkerOutcome $code $t.Completion ([bool]$t.Cancelled)
                $result=switch($outcome.Outcome){
                    'Cancelled' {'CANCELLED by you. The operation was stopped before it finished; review the output for what was completed.'}
                    'Failed'    {"FAILED (process exit: $($outcome.ExitCode); worker result: $($outcome.WorkerResult)). Review the error above."}
                    'Succeeded' {'SUCCEEDED (worker confirmed). Review output for details.' + $(if($errors){' Standard error contains additional diagnostics.'}else{''})}
                    default     {'Operation ended, but completion could not be verified. Review the saved output and logs before retrying.'}
                }
            }
            $activity.AppendText("`r`n`r`n$result`r`nRecords: $($t.Folder)")
            $t.Process.Dispose(); $script:task=$null; Set-Busy $false; $status.Text=$result
            try{Refresh-All}catch{$status.Text="Operation ended; refresh failed: $($_.Exception.Message)"}
            if($null -ne $outcome -and $outcome.Outcome -eq 'Succeeded' -and $t.OnSuccess){
                try{ & $t.OnSuccess $t.Folder }catch{ Alert $_.Exception.Message }
            }
        }
    }catch{$status.Text="Activity monitor: $($_.Exception.Message)"}
})
$form.Add_FormClosing({param($sender,$eventArgs) if($null -ne $script:task){$eventArgs.Cancel=$true;Alert 'An operation is still running. Wait until it finishes, or use Activity > Cancel operation.'}})
$form.Add_KeyDown({param($sender,$e) if($e.KeyCode -eq 'F1'){ $e.Handled=$true; try{ Show-ContextHelp }catch{ $status.Text=$_.Exception.Message } } })
try { Refresh-All } catch { $status.Text="Initial refresh failed: $($_.Exception.Message)"; Alert $status.Text }
try { Load-Help } catch { $status.Text="Help unavailable: $($_.Exception.Message)" }
$timer.Start()
# Automated UI smoke test (Tests\Smoke-Dashboard.ps1): exercises read-only
# views after the form is shown, writes a result file and closes.
if($env:PCC_SMOKE_RESULT){
    $form.Add_Shown({
        $lines=New-Object 'System.Collections.Generic.List[string]'
        foreach($t in $tabs.TabPages){
            try{ $tabs.SelectedTab=$t; [Windows.Forms.Application]::DoEvents(); Show-ContextHelp; $lines.Add("HELP OK $($t.Text) -> $($script:helpCurrent.Title)") }catch{ $lines.Add("HELP FAIL $($t.Text): $($_.Exception.Message)") }
        }
        foreach($v in @('Projects','Archives')){ try{ $projectView.SelectedItem=$v; Refresh-Projects; $lines.Add("VIEW OK $v rows=$($projectsGrid.Rows.Count)") }catch{ $lines.Add("VIEW FAIL $v $($_.Exception.Message)") } }
        foreach($v in @($viewPick.Items)){ try{ $viewPick.SelectedItem=$v; $lines.Add("REPORT OK $v rows=$($reportGrid.Rows.Count)") }catch{ $lines.Add("REPORT FAIL $v $($_.Exception.Message)") } }
        foreach($k in @('Drives','Apps','Folders')){ try{ if($script:reports.Count -ge 2){Compare-Audits $k; $lines.Add("COMPARE OK $k rows=$($historyGrid.Rows.Count)")} }catch{ $lines.Add("COMPARE FAIL $k $($_.Exception.Message)") } }
        try{ $helpSearch.Text='pnpm store'; $lines.Add("SEARCH OK matches=$($script:helpShown.Count) cmds=$($helpCmds.Items.Count)") }catch{ $lines.Add("SEARCH FAIL $($_.Exception.Message)") }
        $lines.Add("STATUS $($status.Text)"); $lines.Add("DRIVE-D $($driveLabels['D'].Text -replace '\r?\n',' / ')")
        [IO.File]::WriteAllLines($env:PCC_SMOKE_RESULT,$lines)
        $timer.Stop(); $form.Close()
    })
}
[void]$form.ShowDialog()
$timer.Stop();$timer.Dispose();$form.Dispose()
