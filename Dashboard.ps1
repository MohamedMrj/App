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
. "$engine\Scheduled.ps1"
. "$engine\Setup.ps1"
. "$engine\Duplicates.ps1"
. "$engine\Packages.ps1"
. "$engine\Dependencies.ps1"
. "$engine\EnvCheck.ps1"
. "$engine\PackagesOnline.ps1"
. "$engine\DevCaches.ps1"
. "$engine\PackageActions.ps1"
. "$engine\Scripts.ps1"
. "$engine\Wifi.ps1"
. "$engine\ResultView.ps1"
. "$engine\Retention.ps1"
. "$engine\SystemHealth.ps1"
$appVersion = $script:PccVersion
# Themed message dialogs (UiKit: Show-Message). Ask defaults to "No".
function Alert([string]$message) { [void](Show-Message $message 'PC Control Center' 'info' $false) }
function Ask([string]$message) { Show-Message $message 'Confirm operation' 'warn' $true }
# Theme a dialog (colours, caption, rounded buttons) and show it over the main window.
function Show-Styled($d) {
    $d.Padding = New-Object Windows.Forms.Padding(0)
    # Default-sized dialog buttons become proper buttons; the Enter button is the primary one.
    $st = New-Object 'System.Collections.Generic.Stack[object]'; $st.Push($d)
    while($st.Count){
        $c=$st.Pop()
        if($c -is [Windows.Forms.Button] -and $c.Height -lt 30){ $c.AutoSize=$true; $c.MinimumSize=New-Object Drawing.Size(100,34); $c.Margin=New-Object Windows.Forms.Padding(6,4,6,4) }
        foreach($k in $c.Controls){ $st.Push($k) }
    }
    if($d.AcceptButton -is [Windows.Forms.Button]){ $d.AcceptButton.Name='primary' }
    Apply-Theme $d; Set-TitleBarTheme $d
    $d.ShowDialog($form)
}
# A fresh install has no data folders yet: create them (empty, user-level) instead of failing.
function Initialize-Workspace {
    foreach($sub in @('','Logs','Logs\Audits','Logs\Dashboard','Archives','Configuration','Inventory')){
        $p=if($sub){ Join-Path $root $sub } else { $root }
        if(-not (Test-Path -LiteralPath $p)){ New-Item -ItemType Directory -Path $p -Force | Out-Null }
    }
}
function Require-Drive {
    Initialize-Workspace
    if(-not (Test-Path -LiteralPath $root)){throw 'Local management workspace unavailable.'}
}
$script:task = $null
$script:selectedAudit = $null
$script:reports = @()
$script:auditNames = @{}
$script:refreshingReports = $false
$script:busyButtons = New-Object 'System.Collections.Generic.List[System.Windows.Forms.Control]'
. "$engine\UiKit.ps1"
Set-UiTheme ([string](Get-PccSettings).Theme)
$bg = $script:T.Bg
$ink = $script:T.Ink
$blue = $script:T.Accent
$font = New-Object Drawing.Font('Segoe UI',10)
# Own taskbar identity + icon, so the window is not shown with the generic PowerShell icon.
try{
    Add-Type -Namespace PCC -Name Shell -MemberDefinition '[System.Runtime.InteropServices.DllImport("shell32.dll")] public static extern int SetCurrentProcessExplicitAppUserModelID([System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.LPWStr)] string id);' -ErrorAction Stop
    [void][PCC.Shell]::SetCurrentProcessExplicitAppUserModelID('PCControlCenter.Dashboard')
}catch{}
$form = New-Object Windows.Forms.Form
try{ $icoPath=Join-Path $PSScriptRoot 'Launcher\app.ico'; if(Test-Path -LiteralPath $icoPath){ $form.Icon=New-Object Drawing.Icon($icoPath) } }catch{}
$form.Text = "PC Control Center $appVersion"
$form.KeyPreview = $true
$form.Size = New-Object Drawing.Size(1380,900)
$form.MinimumSize = New-Object Drawing.Size(1120,720)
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
    $family = if($bold){'Segoe UI Semibold'}else{'Segoe UI'}
    $l.Font = New-Object Drawing.Font($family,$size,[Drawing.FontStyle]::Regular)
    $l.Margin = New-Object Windows.Forms.Padding(8,8,8,6)
    if($size -le 9 -and -not $bold){ $l.Name='muted' }
    $l
}
# Every standard button gets an icon picked from its wording, so no page is a wall of text.
$script:BtnIconRules=@(
    @('current connection',0xE701),@('nearby',0xEC05),@('quality',0xE9D9),@('saved networks',0xE734),@('devices on',0xE7F4),@('location',0xE81D),@('flush dns',0xE72C),@('renew ip',0xE895),@('restart wi-fi',0xE7E8),@('reset network',0xE8EB),@('history report',0xE9F9),@('installed apps',0xE71D),@('windows update',0xE895),@('storage settings',0xEDA2),@('health check',0xE95E)
    @('junk',0xEA99),@('wsl',0xE756),@('npm|uv |vs code',0xE943),
    @('^light$',0xE706),@('^dark$',0xE708),@('register|drive',0xEDA2),@('open .*folder|folder',0xE8B7),@('delete|remove|forget|clear|uninstall|archive|tidy',0xE74D),@('password|key',0xE8D7),@('speed',0xEC4A),@('live signal|signal',0xE701),@('wi-?fi|network|devices|connection|quality',0xE774)
    @('refresh|rescan|scan|reload|check now|run check|self-test|verify|check',0xE72C),@('search|find|leftover|duplicate',0xE721),@('compare|last two|first vs|history|log|all checks',0xE81C)
    @('copy',0xE8C8),@('shortcut',0xE71B),@('import',0xE896),@('export|report|brief',0xE8A5),@('install|restore|update|download',0xE896),@('turn off|turn on|startup|power',0xE7E8)
    @('settings|configuration|setup|set up|register|optimiz|dev caches|clean',0xE713),@('code',0xE943),@('folder|open|browse|files|inventory|apps folder',0xE8B7),@('details|status|environment|info|help|who uses|depend|what projects',0xE946)
    @('preview',0xE7B3),@('apply|run|start|install|create|new|save',0xE768),@('up',0xE74A)
)
function Get-BtnGlyph([string]$text){
    foreach($r in $script:BtnIconRules){ if($text -imatch $r[0]){ return [int]$r[1] } }
    0xE9CE
}
$script:iconButtons=New-Object 'System.Collections.Generic.List[object]'
function Set-BtnIcon($b){
    $ic=$(switch($b.Name){ 'primary'{$script:T.AccentInk} 'danger'{(RGB 255 255 255)} default{$script:T.Accent} })
    $old=$b.Image; $b.Image=New-GlyphBitmap ([int]$b.Tag.Glyph) $ic 18; if($old){$old.Dispose()}
}
function Update-BtnIcons { foreach($b in $script:iconButtons){ try{ Set-BtnIcon $b }catch{} } }
function Btn($parent,[string]$text,[scriptblock]$action,[bool]$lock=$true) {
    $b=New-Object Windows.Forms.Button
    $b.Text=$text; $b.AutoSize=$true; $b.MinimumSize=New-Object Drawing.Size(110,36)
    Set-ButtonRole $b 'secondary'
    $b.Margin=New-Object Windows.Forms.Padding(4); $b.Padding=New-Object Windows.Forms.Padding(10,0,10,0)
    $b.Tag=@{Action=$action;Glyph=(Get-BtnGlyph $text)}
    $b.ImageAlign='MiddleLeft'; $b.TextImageRelation='ImageBeforeText'; $b.TextAlign='MiddleRight'; $b.Padding=New-Object Windows.Forms.Padding(8,0,12,0)
    Set-BtnIcon $b; $script:iconButtons.Add($b)
    $b.Add_Click({param($sender,$eventArgs) try { & $sender.Tag.Action } catch { Alert $_.Exception.Message }})
    $parent.Controls.Add($b)
    if($lock){$script:busyButtons.Add($b)}
    $b
}
# Main action of a toolbar: accent colour.
function Primary($b){ if($b -is [Windows.Forms.Panel]){ $b.Tag.Primary=$true; $b.Invalidate(); return $b }; Set-ButtonRole $b 'primary'; try{ Set-BtnIcon $b }catch{}; $b }
# ---- Tool cards: icon, plain name, one-line explanation and risk chips ----
function Draw-Chip($g,[string]$text,[float]$x,[float]$y,[Drawing.Color]$color){
    $f=New-Object Drawing.Font('Segoe UI Semibold',8)
    $w=[float]($g.MeasureString($text,$f).Width+4)+10
    $p=New-RoundedPath (New-Object Drawing.RectangleF($x,$y,$w,19)) 9.5
    $tb=New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb(46,$color)); $g.FillPath($tb,$p); $tb.Dispose(); $p.Dispose()
    $b=New-Object Drawing.SolidBrush $color; $g.DrawString($text,$f,$b,($x+7),($y+2)); $b.Dispose(); $f.Dispose()
    [int]$w
}
$script:scriptGlyph=@{
    'sfc'=0xE90F;'dism-scan'=0xE721;'dism-restore'=0xE72C;'chkdsk-scan'=0xEDA2;'dism-analyze'=0xE9F9;'dism-cleanup'=0xE74D;'restore-point'=0xE81C
    'flush-dns'=0xE774;'restart-explorer'=0xE8EB;'icon-cache'=0xE91E;'store-reset'=0xEBD3;'defender-scan'=0xE83D
    'optimize-advice'=0xEE92;'power-balanced'=0xE9E9;'power-high'=0xEC4A;'volume-analyze'=0xEDA2;'retrim-ssd'=0xF0B2;'delivery-cache'=0xEBD3;'crash-dumps'=0xE74D;'memory-status'=0xE7F1
    'disk-smart'=0xE95E;'battery-report'=0xE7F8;'energy-report'=0xE7E8;'crash-history'=0xE7BA;'recent-errors'=0xEBE8;'license'=0xE8D7
    'sysinfo'=0xE946;'top-processes'=0xE9D9;'startup-items'=0xE7E8;'scheduled-tasks'=0xE916;'services-stopped'=0xE713;'drivers'=0xEA86;'open-ports'=0xEC05;'hosts-proxy'=0xE72E;'winget-upgrades'=0xE896;'apps-export'=0xE8A7
    'renew-ip'=0xE72C;'restart-wifi'=0xE701;'reset-netstack'=0xE8EB;'wlan-report'=0xE7C3
}
$script:scriptGroupInfo=@{
    'Repair'=@{Title='Repair Windows';Icon=0xE90F;Sub='Fix Windows when it crashes, shows errors or acts strangely. Scan first; repair only if the scan finds a problem. These ask for administrator permission.'}
    'Everyday fixes'=@{Title='Everyday fixes';Icon=0xE73E;Sub='Quick fixes for common annoyances: a site that will not load, blank icons, a stuck taskbar, Store problems.'}
    'Optimize'=@{Title='Make it faster and tidier';Icon=0xEC4A;Sub='Start with the advisor: it checks your PC and tells you which of these are worth doing.'}
    'Health reports'=@{Title='Health reports';Icon=0xE95E;Sub='Find out what is wrong or wearing out: disk, battery, crashes and errors. Reports open right here.'}
    'Inventory'=@{Title='What is on this PC';Icon=0xE8FD;Sub='See what is installed and running: programs, drivers, startup items, open ports. Information only.'}
    'Network'=@{Title='Internet and network fixes';Icon=0xE774;Sub='Fix connection problems. More Wi-Fi tools are on the Wi-Fi page.'}
}
$script:TilePaint={ param($s,$e)
    try{
        $T=$script:T; $tag=$s.Tag; $sc=$tag.Script; $g=$e.Graphics; $g.SmoothingMode='AntiAlias'; $g.TextRenderingHint='ClearTypeGridFit'
        $w=$s.Width; $h=$s.Height; $on=$s.Enabled
        $path=New-RoundedPath (New-Object Drawing.RectangleF(0.5,0.5,($w-1.5),($h-1.5))) 10
        $fill=$(if(-not $on){$T.Bg}elseif($tag.Hover){$T.AccentSoft}else{$T.Surface})
        $b=New-Object Drawing.SolidBrush $fill; $g.FillPath($b,$path); $b.Dispose()
        $pen=New-Object Drawing.Pen $(if(($tag.Hover -or $tag.Primary) -and $on){$T.Accent}else{$T.Border}); $g.DrawPath($pen,$path); $pen.Dispose(); $path.Dispose()
        $col=$(if($sc.Risk -eq 'Danger'){$T.Bad}elseif($sc.Risk -eq 'Changes'){$T.Warn}else{$T.Accent}); $compact=($h -lt 100)
        if($h -lt 60){
            if(-not $tag.Badge -or $tag.BadgeTheme -ne $script:ThemeName){ if($tag.Badge){ $tag.Badge.Dispose() }; $tag.Badge=New-BadgeBitmap $tag.Glyph $col 34; $tag.BadgeTheme=$script:ThemeName }
            $g.DrawImage($tag.Badge,10,[int](($h-34)/2))
            $mf=New-Object Drawing.StringFormat; $mf.Trimming='EllipsisWord'; $mf.LineAlignment='Center'
            $nf=New-Object Drawing.Font('Segoe UI Semibold',9.5); $nb=New-Object Drawing.SolidBrush $(if($on){$T.Ink}else{$T.Muted})
            $g.DrawString($sc.Name,$nf,$nb,(New-Object Drawing.RectangleF(52,2,($w-60),($h-4))),$mf); $nf.Dispose(); $nb.Dispose(); $mf.Dispose()
            return
        }
        if(-not $tag.Badge -or $tag.BadgeTheme -ne $script:ThemeName){ if($tag.Badge){ $tag.Badge.Dispose() }; $tag.Badge=New-BadgeBitmap $tag.Glyph $col 46; $tag.BadgeTheme=$script:ThemeName }
        $g.DrawImage($tag.Badge,14,$(if($compact){16}else{14}))
        $ink=$(if($on){$T.Ink}else{$T.Muted})
        $sf=New-Object Drawing.StringFormat; $sf.Trimming='EllipsisWord'
        $tf=New-Object Drawing.Font('Segoe UI Semibold',10.5); $tb=New-Object Drawing.SolidBrush $ink
        $g.DrawString($sc.Name,$tf,$tb,(New-Object Drawing.RectangleF(70,$(if($compact){10}else{11}),($w-82),$(if($compact){22}else{36}))),$sf); $tf.Dispose(); $tb.Dispose()
        $df=New-Object Drawing.Font('Segoe UI',8.5); $db=New-Object Drawing.SolidBrush $T.Muted
        $g.DrawString($tag.Short,$df,$db,(New-Object Drawing.RectangleF(70,$(if($compact){34}else{46}),($w-82),$(if($compact){40}else{32}))),$sf); $df.Dispose(); $db.Dispose(); $sf.Dispose()
        if($compact){ return }
        $x=14
        if($tag.Chip){ $x+=(Draw-Chip $g $tag.Chip $x ($h-29) $(if($sc.Risk -eq 'Danger'){$T.Bad}elseif($sc.Risk -eq 'Changes'){$T.Warn}else{$T.Good}))+6 }
        elseif($sc.Risk -eq 'Changes'){ $x+=(Draw-Chip $g 'Changes' $x ($h-29) $T.Warn)+6 } else { $x+=(Draw-Chip $g 'Safe' $x ($h-29) $T.Good)+6 }
        if($sc.Admin){ [void](Draw-Chip $g 'Admin' $x ($h-29) $T.Accent) }
        if($tag.Hover -and $on){ $rf=New-Object Drawing.Font('Segoe UI Semibold',9); $rb=New-Object Drawing.SolidBrush $T.Accent; $sfr=New-Object Drawing.StringFormat; $sfr.Alignment='Far'; $g.DrawString('Run  >',$rf,$rb,(New-Object Drawing.RectangleF(($w-90),($h-29),78,20)),$sfr); $rf.Dispose(); $rb.Dispose() }
    }catch{}
}
function New-ScriptTile($s){
    $p=New-Object Windows.Forms.Panel; $p.Size=New-Object Drawing.Size(340,118); $p.Margin=New-Object Windows.Forms.Padding(6); $p.Cursor=[Windows.Forms.Cursors]::Hand; $p.TabStop=$true; $p.Name='scripttile'
    Enable-DoubleBuffer $p
    $short=($s.Description -split '(?<=\.)\s',2)[0]
    $p.Tag=@{Script=$s;Glyph=[int]$script:scriptGlyph[$s.Id];Short=$short;Chip=$null;Primary=$false;Hover=$false;Badge=$null;BadgeTheme=''}
    $p.Add_Paint($script:TilePaint)
    $p.Add_MouseEnter({ param($c,$e) $c.Tag.Hover=$true; $c.Invalidate() })
    $p.Add_MouseLeave({ param($c,$e) $c.Tag.Hover=$false; $c.Invalidate() })
    $p.Add_GotFocus({ param($c,$e) $c.Tag.Hover=$true; $c.Invalidate() })
    $p.Add_LostFocus({ param($c,$e) $c.Tag.Hover=$false; $c.Invalidate() })
    $p.Add_EnabledChanged({ param($c,$e) $c.Invalidate() })
    $p.Add_Click({ param($c,$e) try{ if($c.Enabled){ Start-CatalogScript $c.Tag.Script.Id } }catch{ Alert $_.Exception.Message } })
    $p.Add_KeyDown({ param($c,$e) if($e.KeyCode -in 'Return','Space'){ $e.Handled=$true; try{ if($c.Enabled){ Start-CatalogScript $c.Tag.Script.Id } }catch{ Alert $_.Exception.Message } } })
    $script:busyButtons.Add($p)
    $p
}
$script:scriptTip=New-Object Windows.Forms.ToolTip; $script:scriptTip.AutoPopDelay=20000; $script:scriptTip.InitialDelay=300
# Generic action card (same look as the Scripts cards) for pages that used a row of plain buttons.
$script:CardInfo=@{
    'Current connection'=@{G=0xE701;S='Signal, speed and channel of the Wi-Fi you are on, in plain words.'}
    'Nearby networks'=@{G=0xEC05;S='Other Wi-Fi networks around you and which channel is crowded.'}
    'Connection quality'=@{G=0xE9D9;S='Ping test (about 30 s): is the connection stable or dropping?'}
    'Saved networks'=@{G=0xE734;S='Wi-Fi networks this PC remembers, with a safety hint for each.'}
    'Devices on my network'=@{G=0xE7F4;S='Phones, TVs and PCs on your home network.'}
    'Speed test...'=@{G=0xEC4A;S='Download, upload and delay. Asks first; uses the internet.'}
    'Location settings'=@{G=0xE81D;S='Open the Windows privacy page for Wi-Fi details.'}
    'Refresh tools'=@{G=0xE72C;S='Check which developer tools are installed.'}
    'Clean dev caches'=@{G=0xEA99;S='Preview and remove rebuildable caches. Asks first.';C='Changes'}
    'Measure dev storage'=@{G=0xEDA2;S='How much space tools, caches and SDKs use.'}
    'Check environment'=@{G=0xEE92;S='Verify PATH and tool locations are healthy.'}
    'Project dependencies'=@{G=0xE8FD;S='Find which projects use which packages.'}
    'Who uses what'=@{G=0xE946;S='Which projects depend on the selected item.'}
    'Copy environment brief for AI'=@{G=0xE8C8;S='Copy a summary of this PC setup to paste to an AI.'}
    'uv Python versions'=@{G=0xE943;S='Python versions installed by uv.'}
    'uv tools'=@{G=0xE90F;S='Command-line tools installed with uv.'}
    'npm global packages'=@{G=0xE7B8;S='Packages installed globally with npm.'}
    'npm locations'=@{G=0xE8B7;S='Where npm keeps its cache and global packages.'}
    'VS Code extensions'=@{G=0xEA86;S='Extensions installed in VS Code.'}
    'Check storage now'=@{G=0xE721;S='Quick check of drive C: and what uses the space.'}
    'Full check (all drives)'=@{G=0xEDA2;S='Check every connected drive. Takes longer.'}
    'Open report'=@{G=0xE9F9;S='Open the full report of the selected check.'}
    'Last two checks'=@{G=0xE81C;S='Compare the two newest checks: what grew or shrank.'}
    'First vs latest'=@{G=0xE8EB;S='Compare the very first check with the newest.'}
    'Compare drives'=@{G=0xF0B2;S='How each drive changed between two checks.'}
    'Compare folders'=@{G=0xE8B7;S='Which folders changed between two checks.'}
    'Compare apps'=@{G=0xE71D;S='Which apps changed between two checks.'}
    'List all checks'=@{G=0xE8FD;S='Every storage check this app has recorded.'}
    'Search'=@{G=0xE721;S='Look up an app by name or ID.'}
    'Details'=@{G=0xE946;S='Show what is known about the selected item.'}
    'Install'=@{G=0xE896;S='Install the selected app. Recorded and asks first.';R='Changes'}
    'Update app'=@{G=0xE895;S='Update the app whose ID is in the box to its newest version. Asks first.';R='Changes'}
    'Uninstall'=@{G=0xE74D;S='Remove the selected item. Asks first.';R='Danger'}
    'Install history'=@{G=0xE81C;S='Open the log of what was installed through the app.';C='Opens folder'}
    'Find leftovers'=@{G=0xE721;S='Look for files left behind by removed apps.'}
    'Scan packages'=@{G=0xE72C;S='Find libraries and tools used by your projects.'}
    'Who uses it'=@{G=0xE946;S='Which projects use the selected package.'}
    'Measure size'=@{G=0xEDA2;S='How much space the selected package takes.'}
    'Check online (optional)'=@{G=0xE774;S='Ask the internet if a newer version exists.'}
    'Update'=@{G=0xE895;S='Update the selected package. Asks first.';R='Changes'}
    'Open folder'=@{G=0xE8B7;S='Open the selected item in File Explorer.'}
    'Copy list'=@{G=0xE8C8;S='Copy the package list to the clipboard.'}
    'Find junk files'=@{G=0xEA99;S='Look for temporary files that are safe to remove.'}
    'Find duplicate files'=@{G=0xE8C8;S='Look for identical copies of the same file.'}
    'Refresh list'=@{G=0xE72C;S='Reload the list.'}
    'Preview selected'=@{G=0xE7B3;S='See what removing the selection would do. Nothing is deleted.'}
    'Delete selected'=@{G=0xE74D;S='Delete the selected items. Always asks first.';R='Danger'}
    'Open selected folder'=@{G=0xE8B7;S='Open the selected folder in File Explorer.'}
    'History'=@{G=0xE81C;S='Open the log of earlier cleanups.';C='Opens folder'}
    'Verify paths'=@{G=0xE73E;S='Check that caches and SDKs are where they should be.'}
    'Set offline-safe C: paths'=@{G=0xE90F;S='Point tools to C: so they work without the external drive.';R='Changes'}
    'Open configuration'=@{G=0xE713;S='Open the folder with the app settings.';C='Opens folder'}
    'Open projects'=@{G=0xE8B7;S='Open your projects folder.';C='Opens folder'}
    'Open caches'=@{G=0xE8B7;S='Open the package cache folder.';C='Opens folder'}
    'Open active SSD projects'=@{G=0xE8B7;S='Open the folder with your active projects.';C='Opens folder'}
    'WSL status'=@{G=0xE756;S='Show the Linux subsystem version and distributions.'}
    'Scan projects'=@{G=0xE72C;S='Measure every project: size and Git status.'}
    'New local folder'=@{G=0xE8F4;S='Create a new empty project folder.';R='Changes'}
    'Open in VS Code'=@{G=0xE943;S='Open the selected project in VS Code.'}
    'Restore dependencies'=@{G=0xEBD3;S='Reinstall packages (node_modules, .venv) for the project.';R='Changes'}
    'What projects depend on'=@{G=0xE8FD;S='Which packages the selected project depends on.'}
    'Delete project...'=@{G=0xE74D;S='Delete the whole project folder. Shows a plan first.';R='Danger'}
    'Archive to external drive...'=@{G=0xE8A7;S='Move an old project to the external drive.';R='Changes'}
    'Remove local copy...'=@{G=0xE74D;S='Delete the C: copy of an archived project.';R='Danger'}
    'Copy / restore to C:...'=@{G=0xE896;S='Bring an archived project back to C:.';R='Changes'}
    'Verify archive'=@{G=0xE73E;S='Check the archived copy is complete and intact.'}
    'Register connected drive'=@{G=0xEDA2;S='Tell the app which external drive is your archive drive.';R='Changes'}
    'Open archive folder'=@{G=0xE8B7;S='Open the archive folder on the external drive.';C='Opens folder'}
    'Create desktop shortcut'=@{G=0xE71B;S='Put a start icon for this app on your desktop.';R='Changes'}
    'Import old D: history'=@{G=0xE896;S='Bring in earlier storage checks from the old drive.';R='Changes'}
    'Run self-test'=@{G=0xE73E;S='Test that this app works on this PC.'}
    'Open logs'=@{G=0xE81C;S='Open the folder with the app logs.';C='Opens folder'}
    'Tidy old storage checks'=@{G=0xE74D;S='Remove old storage checks you no longer need. Asks first.';R='Changes'}
    'Run setup again'=@{G=0xE713;S='Open the first-time setup wizard again.'}
    'Copy AI instructions'=@{G=0xE8C8;S='Copy rules to paste into an AI assistant.'}
    'Set up...'=@{G=0xE916;S='Schedule an automatic read-only storage check.';R='Changes'}
    'Turn off'=@{G=0xE7E8;S='Stop the automatic storage check.';R='Changes'}
    'Run check now'=@{G=0xE768;S='Run the scheduled check right now.'}
    'Refresh list '=@{G=0xE72C;S=''}
    'Turn off selected'=@{G=0xE7E8;S='Stop the selected program starting with Windows. Reversible.';R='Changes'}
    'Turn on selected'=@{G=0xE768;S='Let the selected program start with Windows again.';R='Changes'}
    'Windows startup settings'=@{G=0xE713;S='Open the Windows startup apps page.';C='Opens Settings'}
    'Start live signal'=@{G=0xE9D9;S='Graph your signal strength every 2 seconds while you move around.'}
    'Show password...'=@{G=0xE8D7;S='Show the password of the saved network you selected.'}
    'Forget network...'=@{G=0xE74D;S='Remove the selected saved network from this PC.';R='Danger'}
    'Signal history file'=@{G=0xE81C;S='Open the saved log of your signal over time.'}
    'Health check'=@{G=0xE95E;S='Quick overall check of disk, memory and updates.'}
    'Installed apps'=@{G=0xE71D;S='Open Windows list of installed apps.';C='Opens Settings'}
    'Storage settings'=@{G=0xEDA2;S='Open Windows Storage Sense settings.';C='Opens Settings'}
    'Windows Update'=@{G=0xE895;S='Open Windows Update.';C='Opens Settings'}
    'Startup apps'=@{G=0xE7E8;S='Open the Windows list of startup apps.';C='Opens Settings'}
    'Preview optimization'=@{G=0xE7B3;S='See what the optimization would do. Nothing changes.';A=$true}
    'Apply optimization'=@{G=0xE768;S='Run the Windows optimization. Asks for administrator.';R='Changes';A=$true}
    'Optimization logs'=@{G=0xE81C;S='Open the logs of earlier optimization runs.';C='Opens folder'}
    'Portable apps folder'=@{G=0xE8B7;S='Folder for apps that need no installation.';C='Opens folder'}
    'Original baseline inventory'=@{G=0xE8FD;S='The first inventory taken of this PC.';C='Opens folder'}
    'Dashboard files'=@{G=0xE8B7;S='The folder this app runs from.';C='Opens folder'}
}
function Add-ActionCard($parent,[string]$text,[scriptblock]$action,[bool]$lock=$true){
    $i=@{G=0xE9CE;S='';R='ReadOnly';A=$false;C=$null}; if($script:CardInfo.ContainsKey($text)){ foreach($k in $script:CardInfo[$text].Keys){ $i[$k]=$script:CardInfo[$text][$k] } }
    $risk=$i.R
    $compact=($parent.Name -eq 'devrow')
    $pseudo=[pscustomobject]@{Name=($text -replace '\.\.\.$','');Risk=$risk;Admin=[bool]$i.A}
    $p=New-Object Windows.Forms.Panel; $p.Size=$(if($parent.Name -eq 'bigrow'){New-Object Drawing.Size(340,118)}elseif($compact){New-Object Drawing.Size(272,76)}else{New-Object Drawing.Size(200,54)})
    $p.Margin=New-Object Windows.Forms.Padding(6); $p.Cursor=[Windows.Forms.Cursors]::Hand; $p.TabStop=$true; $p.Name='scripttile'
    Enable-DoubleBuffer $p
    $p.Tag=@{Script=$pseudo;Glyph=[int]$i.G;Short=$i.S;Chip=$i.C;Action=$action;Primary=$false;Hover=$false;Badge=$null;BadgeTheme=''}
    $p.Add_Paint($script:TilePaint)
    $p.Add_MouseEnter({ param($c,$e) $c.Tag.Hover=$true; $c.Invalidate() })
    $p.Add_MouseLeave({ param($c,$e) $c.Tag.Hover=$false; $c.Invalidate() })
    $p.Add_GotFocus({ param($c,$e) $c.Tag.Hover=$true; $c.Invalidate() })
    $p.Add_LostFocus({ param($c,$e) $c.Tag.Hover=$false; $c.Invalidate() })
    $p.Add_EnabledChanged({ param($c,$e) $c.Invalidate() })
    $p.Add_Click({ param($c,$e) try{ if($c.Enabled){ & $c.Tag.Action } }catch{ Alert $_.Exception.Message } })
    $p.Add_KeyDown({ param($c,$e) if($e.KeyCode -in 'Return','Space'){ $e.Handled=$true; try{ if($c.Enabled){ & $c.Tag.Action } }catch{ Alert $_.Exception.Message } } })
    $parent.Controls.Add($p)
    if($i.S){ try{ $script:scriptTip.SetToolTip($p,$i.S) }catch{} }
    if($lock){ $script:busyButtons.Add($p) }
    $p
}
function Box-Input($parent,[int]$width,[string]$text='') {
    $b=New-Object PCC.UiTextBox; $b.Width=$width; $b.Text=$text
    $b.Margin=New-Object Windows.Forms.Padding(5,9,5,4); $parent.Controls.Add($b); $b
}
function Grid-New {
    $g=New-Object Windows.Forms.DataGridView
    $g.Dock='Fill'; $g.ReadOnly=$true; $g.AllowUserToAddRows=$false; $g.AllowUserToDeleteRows=$false
    $g.AllowUserToResizeRows=$false; $g.RowHeadersVisible=$false; $g.MultiSelect=$false
    $g.SelectionMode='FullRowSelect'; $g.BackgroundColor=[Drawing.Color]::White
    $g.BorderStyle='None'; $g.AutoSizeColumnsMode='Fill'; $g.AutoSizeRowsMode='None'
    Set-GridTheme $g
    # Numeric columns sort as numbers (cells hold invariant-culture strings, or
    # a numeric Tag behind a friendly label such as "1.2 GB").
    $g.Add_SortCompare({ param($sender,$e) Compare-GridCells $sender $e })
    $g.Add_CellPainting({ param($sender,$e) try{ Paint-GridHeader $sender $e; Paint-ShareCell $sender $e }catch{} })
    Add-GridHover $g
    $g
}
# Column header text for people: "ChangeFromBaselineGiB" -> "Change from baseline (GB)".
# The column Name stays the data key that code reads (Cells['Path']).
$script:headerText=@{ Id='Archive ID'; SizeMB='Size (MB)'; SourceMB='Source (MB)'; DependenciesMB='Dependencies (MB)'; GitMB='Git (MB)'; GiB='Size (GB)'; ScanIssues='Scan issues'; ArchivePath='Archive location'; SourcePath='Original location' }
function Get-HeaderText([string]$c){
    if($script:headerText.ContainsKey($c)){ return $script:headerText[$c] }
    $h=$c -replace 'GiB$',' (GB)' -replace '(?<=[a-z])MB$',' (MB)'
    $h=[regex]::Replace($h,'(?<=[a-z])(?=[A-Z])',' ')
    if($h.Length -gt 1){ $h.Substring(0,1)+$h.Substring(1).ToLowerInvariant() -replace '\(gb\)','(GB)' -replace '\(mb\)','(MB)' }else{$h}
}
$script:columnWeight=@{ Path=230; Location=120; Name=150; Report=230; Project=140; ArchivePath=220; SourcePath=200; Git=150; Issue=400; Snapshot=200; ExpectedPath=200; UserPath=200; Types=110; LastActivity=130; Archived=130; Started=150; Status=170 }
function Fill-Grid($grid,$rows,[string[]]$cols,[int]$limit=1000) {
    $grid.SuspendLayout()
    try {
        $grid.Rows.Clear(); $grid.Columns.Clear()
        foreach($c in $cols){
            [void]$grid.Columns.Add($c,(Get-HeaderText $c))
            $grid.Columns[$c].FillWeight=if($script:columnWeight.ContainsKey($c)){$script:columnWeight[$c]}else{90}
            $grid.Columns[$c].MinimumWidth=60
        }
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
    $canCancel = $busy -and $null -ne $script:task -and -not $script:task.Elevated
    if($cancelButton){$cancelButton.Enabled=$canCancel}
    $busyBar.Visible=$busy; $barCancel.Visible=$canCancel; $barDetails.Visible=$true
    if($busy){$script:status.ForeColor=$script:T.Ink}
}
# Status bar message with a state colour: '' | good | warn | bad.
function Set-Status([string]$text,[string]$state=''){
    $script:status.Text=$text
    $script:status.ForeColor=switch($state){'good'{$script:T.Good}'warn'{$script:T.Warn}'bad'{$script:T.Bad}default{$script:T.Muted}}
}
# Use a child Windows PowerShell 5.1 process to keep the dashboard responsive.
# User strings are quoted as PowerShell literals, never interpreted as commands.
# Worker logic (completion marker, CLIXML filtering) lives in Engine\Worker.ps1.
# $onSuccess runs on the UI thread only when the worker confirms success; it
# receives the task folder, so engines can hand back structured results.
# $stay: keep the user on the current page; progress shows in the status bar.
# Otherwise the Activity page opens (for tasks whose output is the result).
function Start-Task([string]$label,[string]$command,[scriptblock]$onSuccess=$null,[string]$cancelWarning='',[bool]$stay=$false,[bool]$showResult=$false,[scriptblock]$resultActions=$null) {
    Require-Drive
    if($null -ne $script:task){throw 'Another operation is already running.'}
    $dir=New-RunFolder (Join-Path $root 'Logs\Dashboard') 'Task'
    $w=Start-WorkerProcess $command $dir
    $script:task=[pscustomobject]@{Process=$w.Process;Label=$label;Output=$w.Output;Error=$w.Error;Folder=$dir;Elevated=$false;Completion=$w.Completion;OnSuccess=$onSuccess;Cancelled=$false;CancelWarning=$cancelWarning;ShowResult=$showResult;OutFile='';Marker='';ResultActions=$resultActions;OriginTab=(Get-TaskOrigin)}
    Set-ActivityOrigin $script:task.OriginTab; Set-Busy $true; $script:status.Text="Running: $label"; Show-ActivityText; $activity.Text="Starting $label..."
    if(-not $stay){$tabs.SelectedTab=$activityTab}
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
    if($null -ne $script:task){throw 'Another operation is already running.'}
    if($apply -and -not (Ask 'Windows optimization was already performed. Reapply the default changes? The original restore-point safeguard remains enabled. No OneDrive or Xbox removal flags are added.')){return}
    $command='& ' + (Quote-PS (Join-Path $engine 'Optimize-Windows.ps1'))
    if($apply){$command+=' -Apply'}
    [void](Start-ElevatedTask $(if($apply){'Windows optimization (apply)'}else{'Windows optimization (preview)'}) $command)
}
# ---- Application shell: sidebar navigation, page header, status bar ------
# Pages are TabPages with the tab strip hidden; the sidebar selects them.
$tabs=New-Object Windows.Forms.TabControl; $tabs.Dock='Fill'
$tabs.Appearance='FlatButtons'; $tabs.ItemSize=New-Object Drawing.Size(0,1); $tabs.SizeMode='Fixed'
$main=New-Object Windows.Forms.Panel; $main.Dock='Fill'
$pageHeader=New-Object Windows.Forms.Panel; $pageHeader.Dock='Top'; $pageHeader.Height=84
$pageTitle=New-Object Windows.Forms.Label; $pageTitle.AutoSize=$true; $pageTitle.Location=New-Object Drawing.Point(26,14); $pageTitle.Font=New-Object Drawing.Font('Segoe UI Semibold',20)
$pageSub=New-Object Windows.Forms.Label; $pageSub.AutoSize=$true; $pageSub.Location=New-Object Drawing.Point(29,54); $pageSub.Name='muted'; $pageSub.Font=New-Object Drawing.Font('Segoe UI',10)
$headerActions=New-Object Windows.Forms.FlowLayoutPanel; $headerActions.Dock='Right'; $headerActions.FlowDirection='RightToLeft'; $headerActions.AutoSize=$true; $headerActions.Padding=New-Object Windows.Forms.Padding(0,22,22,0); $headerActions.WrapContents=$false
# Back button next to the page title (1.12.0): returns to the previous page. Alt+Left and the mouse back button do the same.
$backButton=New-Object Windows.Forms.Button; $backButton.AutoSize=$true; $backButton.MinimumSize=New-Object Drawing.Size(0,32); $backButton.Height=32; $backButton.Location=New-Object Drawing.Point(22,20)
$backButton.Padding=New-Object Windows.Forms.Padding(6,0,10,0); $backButton.ImageAlign='MiddleLeft'; $backButton.TextImageRelation='ImageBeforeText'; $backButton.Visible=$false; $backButton.TabStop=$true
Set-ButtonRole $backButton 'secondary'
$backButton.Add_Click({ try{ Go-Back }catch{ Set-Status $_.Exception.Message 'warn' } })
$pageHeader.Controls.Add($headerActions); $pageHeader.Controls.Add($pageTitle); $pageHeader.Controls.Add($pageSub); $pageHeader.Controls.Add($backButton)
# The TabControl always draws a border; it is clipped by a host panel so
# only its page area (DisplayRectangle) is visible.
$tabHost=New-Object Windows.Forms.Panel; $tabHost.Dock='Fill'
$tabs.Dock='None'; $tabHost.Controls.Add($tabs)
$tabHost.Add_Resize({ param($s,$e)
    $dr=$tabs.DisplayRectangle
    $extraW=$tabs.Width-$dr.Width; $extraH=$tabs.Height-$dr.Height
    $tabs.SetBounds(-$dr.X,-$dr.Y,($s.ClientSize.Width+$extraW),($s.ClientSize.Height+$extraH))
})
$main.Controls.Add($tabHost); $main.Controls.Add($pageHeader)
$sidebar=New-Object Windows.Forms.Panel; $sidebar.Dock='Left'; $sidebar.Width=236; $sidebar.Name='sidebar'
$brand=New-Object Windows.Forms.Panel; $brand.Dock='Top'; $brand.Height=84; $brand.Name='sidebrand'
$brandIcon=New-Object Windows.Forms.PictureBox; $brandIcon.Location=New-Object Drawing.Point(18,22); $brandIcon.Size=New-Object Drawing.Size(32,32); $brandIcon.Name='sidebrandicon'
$brandTitle=New-Object Windows.Forms.Label; $brandTitle.Text='PC Control Center'; $brandTitle.Name='sidetitle'; $brandTitle.AutoSize=$true; $brandTitle.Location=New-Object Drawing.Point(56,20); $brandTitle.Font=New-Object Drawing.Font('Segoe UI Semibold',12.5)
$brandSub=New-Object Windows.Forms.Label; $brandSub.Text="Version $appVersion"; $brandSub.Name='side'; $brandSub.AutoSize=$true; $brandSub.Location=New-Object Drawing.Point(58,45); $brandSub.Font=New-Object Drawing.Font('Segoe UI',8.5)
$brand.Controls.AddRange(@($brandIcon,$brandTitle,$brandSub))
$navList=New-Object Windows.Forms.FlowLayoutPanel; $navList.Dock='Fill'; $navList.FlowDirection='TopDown'; $navList.WrapContents=$false; $navList.Name='sidenav'; $navList.Padding=New-Object Windows.Forms.Padding(12,4,12,4); $navList.AutoScroll=$true
$sideFoot=New-Object Windows.Forms.Panel; $sideFoot.Dock='Bottom'; $sideFoot.Height=146; $sideFoot.Name='sidefoot'
$sideDrive=New-Object Windows.Forms.Label; $sideDrive.Name='side'; $sideDrive.Location=New-Object Drawing.Point(20,6); $sideDrive.Size=New-Object Drawing.Size(200,36); $sideDrive.Font=New-Object Drawing.Font('Segoe UI',8.5)
$advButton=New-Object Windows.Forms.Button; $advButton.Location=New-Object Drawing.Point(12,46); $advButton.Size=New-Object Drawing.Size(212,38); $advButton.TextAlign='MiddleLeft'; $advButton.ImageAlign='MiddleLeft'; $advButton.TextImageRelation='ImageBeforeText'; $advButton.Padding=New-Object Windows.Forms.Padding(10,0,0,0); Set-ButtonRole $advButton 'nav'
$advButton.Add_Click({ try{ Set-AdvancedMode (-not $script:showAdvanced) }catch{ Alert $_.Exception.Message } })
$themeButton=New-Object Windows.Forms.Button; $themeButton.Location=New-Object Drawing.Point(12,90); $themeButton.Size=New-Object Drawing.Size(212,38); $themeButton.TextAlign='MiddleLeft'; $themeButton.ImageAlign='MiddleLeft'; $themeButton.TextImageRelation='ImageBeforeText'; $themeButton.Padding=New-Object Windows.Forms.Padding(10,0,0,0); Set-ButtonRole $themeButton 'nav'
$themeButton.Add_Click({ try{ Switch-Theme }catch{ Alert $_.Exception.Message } })
$sideFoot.Controls.AddRange(@($sideDrive,$advButton,$themeButton))
$sideFoot.Add_Paint({ param($s,$e) try{ $pn=New-Object Drawing.Pen $script:T.SidebarActive; $e.Graphics.DrawLine($pn,16,0,($s.Width-16),0); $pn.Dispose() }catch{} })
$sidebar.Controls.Add($navList); $sidebar.Controls.Add($sideFoot); $sidebar.Controls.Add($brand)
$bottomBar=New-Object Windows.Forms.Panel; $bottomBar.Dock='Bottom'; $bottomBar.Height=42; $bottomBar.Name='surface'; $bottomBar.Padding=New-Object Windows.Forms.Padding(18,7,12,7)
$busyBar=New-Object Windows.Forms.ProgressBar; $busyBar.Style='Marquee'; $busyBar.MarqueeAnimationSpeed=30; $busyBar.Dock='Left'; $busyBar.Width=120; $busyBar.Visible=$false
$status=New-Object Windows.Forms.Label; $script:status.Dock='Fill'; $script:status.TextAlign='MiddleLeft'; $script:status.AutoEllipsis=$true; $script:status.Text='Ready'; $script:status.Padding=New-Object Windows.Forms.Padding(10,0,0,0)
$barButtons=New-Object Windows.Forms.FlowLayoutPanel; $barButtons.Dock='Right'; $barButtons.AutoSize=$true; $barButtons.FlowDirection='RightToLeft'; $barButtons.WrapContents=$false; $barButtons.Name='surface'
$barCancel=New-Object Windows.Forms.Button; $barCancel.Text='Cancel'; $barCancel.Size=New-Object Drawing.Size(90,28); $barCancel.Margin=New-Object Windows.Forms.Padding(4,0,0,0); $barCancel.Visible=$false; Set-ButtonRole $barCancel 'danger'
$barCancel.Add_Click({ try{ Cancel-Task }catch{ Alert $_.Exception.Message } })
$barDetails=New-Object Windows.Forms.Button; $barDetails.Text='Show details'; $barDetails.Size=New-Object Drawing.Size(116,28); $barDetails.Margin=New-Object Windows.Forms.Padding(4,0,0,0); $barDetails.Visible=$false; Set-ButtonRole $barDetails 'secondary'
$barDetails.Add_Click({ $tabs.SelectedTab=$activityTab })
$barButtons.Controls.AddRange(@($barCancel,$barDetails))
$bottomBar.Controls.Add($status); $bottomBar.Controls.Add($busyBar); $bottomBar.Controls.Add($barButtons)
$form.Controls.Add($main); $form.Controls.Add($bottomBar); $form.Controls.Add($sidebar)
$script:pages=New-Object 'System.Collections.Generic.List[object]'
function Tab-New([string]$name,[string]$title='',[string]$subtitle='',[int]$icon=0xE80F,[string]$nav=''){
    $t=New-Object Windows.Forms.TabPage; $t.Text=$name; $t.Padding=New-Object Windows.Forms.Padding(18,0,18,12); $tabs.TabPages.Add($t)
    $script:pages.Add([pscustomobject]@{Tab=$t;Title=$(if($title){$title}else{$name});Subtitle=$subtitle;Icon=$icon;NavText=$(if($nav){$nav}else{$name});Nav=$null;Advanced=$false})
    $t
}
# Grids and other content sit on a rounded card.
function Align-Toolbar($panel){
    $cardH=0; foreach($c in $panel.Controls){ if($c.Name -eq 'scripttile'){ $cardH=$c.Height; break } }
    $extra=$(if($cardH){[int](($cardH-36)/2)}else{0})
    # Controls in a flow toolbar are top-aligned: give labels, inputs and
    # drop-downs the margins that centre them against the 36 px buttons.
    foreach($c in $panel.Controls){
        if($c -is [Windows.Forms.FlowLayoutPanel]){ Align-Toolbar $c }
        elseif($c -is [Windows.Forms.ComboBox]){ $c.Margin=New-Object Windows.Forms.Padding(4,(6+$extra),10,4) }
        elseif($c -is [Windows.Forms.TextBox]){ $c.Margin=New-Object Windows.Forms.Padding(4,(9+$extra),10,4) }
        elseif($c -is [Windows.Forms.Label] -and $c.Name -ne 'muted' -and $c.Font.Size -ge 10 -and $c.Font.Size -lt 14){ $c.Margin=New-Object Windows.Forms.Padding(8,(12+$extra),2,4) }
    }
}
function Tab-Layout($tab,$content,$toolbar){
    Align-Toolbar $toolbar
    $toolbar.Dock='Top'
    if($content -is [Windows.Forms.DataGridView] -or $content -is [Windows.Forms.TextBox]){
        $card=New-Card; $card.Padding=New-Object Windows.Forms.Padding(2,6,2,6); $card.Margin=New-Object Windows.Forms.Padding(0)
        $content.Dock='Fill'; $card.Tag.Body.Controls.Add($content); $tab.Controls.Add($card)
    } else { $content.Dock='Fill'; $tab.Controls.Add($content) }
    $tab.Controls.Add($toolbar)
}
# Insert a Top-docked panel directly below a page's toolbar.
function Add-BelowToolbar($tab,$panel){ $panel.Dock='Top'; $tab.Controls.Add($panel); $tab.Controls.SetChildIndex($panel,1) }
# Entries are page names, or @{Section='Title'; Advanced=$true} headings.
# Advanced pages (and headings) are hidden until "Show advanced pages" is on.
$script:showAdvanced=$false; $script:advCheck=$null
$script:navSections=New-Object 'System.Collections.Generic.List[object]'
function Build-Nav($order,[string[]]$advancedPages){
    $sectionAdvanced=$false
    foreach($entry in $order){
        if($entry -is [hashtable]){
            $sectionAdvanced=[bool](Opt $entry 'Advanced')
            $l=New-Object Windows.Forms.Label; $l.Text=([string]$entry.Section).ToUpperInvariant(); $l.Name='sidesection'; $l.AutoSize=$false; $l.Size=New-Object Drawing.Size(210,24); $l.TextAlign='BottomLeft'
            $l.Font=New-Object Drawing.Font('Segoe UI Semibold',8); $l.Margin=New-Object Windows.Forms.Padding(0,6,0,0); $l.Padding=New-Object Windows.Forms.Padding(14,0,0,2)
            $navList.Controls.Add($l); $script:navSections.Add(@{Control=$l;Advanced=$sectionAdvanced})
            continue
        }
        $name=[string]$entry
        $p=$script:pages | Where-Object { $_.Tab.Text -eq $name } | Select-Object -First 1
        if(-not $p){continue}
        $b=New-Object Windows.Forms.Button; $b.Text='  '+$p.NavText; $b.TextAlign='MiddleLeft'; $b.ImageAlign='MiddleLeft'; $b.TextImageRelation='ImageBeforeText'
        $b.Size=New-Object Drawing.Size(210,40); $b.Margin=New-Object Windows.Forms.Padding(0,1,0,1); $b.Padding=New-Object Windows.Forms.Padding(12,0,0,0); $b.Font=New-Object Drawing.Font('Segoe UI',10.5)
        $b.Tag=$p.Tab; Set-ButtonRole $b 'nav'
        $b.Add_Click({param($s,$e) $tabs.SelectedTab=$s.Tag})
        $p.Nav=$b; $p.Advanced=$sectionAdvanced; $navList.Controls.Add($b)
    }
}
function Set-AdvancedMode([bool]$on,[bool]$save=$true){
    $script:showAdvanced=$on
    $navList.SuspendLayout()
    try{
        foreach($p in $script:pages){ if($p.Nav -and $p.Advanced){ $p.Nav.Visible=$on } }
        foreach($s in $script:navSections){ if($s.Advanced){ $s.Control.Visible=$on } }
    } finally { $navList.ResumeLayout() }
    $advButton.Text=if($on){'  Hide advanced pages'}else{'  Show advanced pages'}
    $old=$advButton.Image; $advButton.Image=New-GlyphBitmap $(if($on){0xE70D}else{0xE713}) $script:T.SidebarInk 18; if($old){$old.Dispose()}
    # Leave an advanced page that is being hidden (Activity stays reachable from the status bar).
    $cur=$script:pages | Where-Object { $_.Tab -eq $tabs.SelectedTab } | Select-Object -First 1
    if(-not $on -and $cur -and $cur.Advanced -and $cur.Tab -ne $activityTab){ $tabs.SelectedTab=$homeTab }
    try{ Update-BackButton }catch{}
    if($save){ try{ $s=Get-PccSettings; $s.ShowAdvanced=$on; Save-PccSettings $s }catch{ Set-Status "Setting not saved: $($_.Exception.Message)" 'warn' } }
    if($script:advCheck){ $script:advCheck.Checked=$on }
}
function Update-Nav {
    $cur=$tabs.SelectedTab
    foreach($p in $script:pages){
        if($p.Nav){
            $active=($p.Tab -eq $cur)
            Set-ButtonRole $p.Nav $(if($active){'navactive'}else{'nav'})
            $old=$p.Nav.Image; $p.Nav.Image=New-GlyphBitmap $p.Icon $(if($active){$script:T.SidebarAccent}else{$script:T.SidebarInk}) 18; if($old){$old.Dispose()}
        }
        if($p.Tab -eq $cur){ $pageTitle.Text=$p.Title; $pageSub.Text=$p.Subtitle }
    }
}
# ---- Navigation history (1.12.0): a small back stack of visited pages --------
# Pages are only hidden, never rebuilt, so going back keeps scroll position, filters and the selected row.
$script:navHistory=New-Object 'System.Collections.Generic.List[object]'
$script:navCurrent=$null; $script:navGoingBack=$false
function Push-NavHistory($tab){
    if(-not $tab){ return }
    $n=$script:navHistory.Count
    if($n -and $script:navHistory[$n-1] -eq $tab){ return }   # no repeats of the same page
    $script:navHistory.Add($tab)
    while($script:navHistory.Count -gt 20){ $script:navHistory.RemoveAt(0) }
}
# The page Back would open: the newest entry that is reachable (never one hidden by simple mode) and not the current page.
function Get-BackTarget {
    for($i=$script:navHistory.Count-1;$i -ge 0;$i--){
        $t=$script:navHistory[$i]
        if($t -ne $tabs.SelectedTab -and (Test-PageReachable $t)){ return $t }
    }
    $null
}
function Update-BackButton {
    $t=Get-BackTarget
    if($t){
        $p=Get-PageRecord $t
        $backButton.Text=([string][char]0x2190)+' Back to '+$p.NavText
        $backButton.Visible=$true
        $pageTitle.Left=$backButton.Right+12
    } else { $backButton.Visible=$false; $pageTitle.Left=26 }
    $pageSub.Left=$pageTitle.Left+3
}
function Go-Back {
    $t=Get-BackTarget
    if(-not $t){ return }
    # Drop entries newer than the target (and unreachable ones on the way).
    while($script:navHistory.Count -and $script:navHistory[$script:navHistory.Count-1] -ne $t){ $script:navHistory.RemoveAt($script:navHistory.Count-1) }
    if($script:navHistory.Count){ $script:navHistory.RemoveAt($script:navHistory.Count-1) }
    $script:navGoingBack=$true
    try{ $tabs.SelectedTab=$t } finally { $script:navGoingBack=$false }
    Update-BackButton
}
function Clear-NavHistory { $script:navHistory.Clear(); Update-BackButton }
$tabs.Add_SelectedIndexChanged({
    try{
        $cur=$tabs.SelectedTab
        if(-not $script:navGoingBack -and $script:navCurrent -and $script:navCurrent -ne $cur){ Push-NavHistory $script:navCurrent }
        $script:navCurrent=$cur
        Update-BackButton
    }catch{}
})
# Mouse back button (XButton1) anywhere in the main window: a message filter sees it before child controls do.
try{
    Add-Type -ReferencedAssemblies System.Windows.Forms -TypeDefinition @'
namespace PCC {
    public class BackButtonFilter : System.Windows.Forms.IMessageFilter {
        public event System.EventHandler Back;
        public bool PreFilterMessage(ref System.Windows.Forms.Message m) {
            // WM_XBUTTONUP = 0x020C; HIWORD(wParam) 1 = XBUTTON1 (back).
            if (m.Msg == 0x020C && ((m.WParam.ToInt64() >> 16) & 0xFFFF) == 1) {
                if (Back != null) Back(this, System.EventArgs.Empty);
                return false;
            }
            return false;
        }
    }
}
'@ -ErrorAction Stop
}catch{}
try{
    $script:backFilter=New-Object PCC.BackButtonFilter
    $script:backFilter.add_Back({ try{ if([Windows.Forms.Form]::ActiveForm -eq $form){ Go-Back } }catch{} })
    [Windows.Forms.Application]::AddMessageFilter($script:backFilter)
}catch{}
$tabs.Add_SelectedIndexChanged({ try{ Update-Nav;if($tabs.SelectedTab -eq $softwareTab -and $script:appsDirty){ $form.Cursor=[Windows.Forms.Cursors]::WaitCursor; try{ Refresh-Apps } finally { $form.Cursor=[Windows.Forms.Cursors]::Default } }; if($tabs.SelectedTab -eq $projectsTab -or $tabs.SelectedTab -eq $homeTab){ Invalidate-Charts }; if($tabs.SelectedTab -eq $helpTab -and $helpSplit.Width -gt 700 -and $helpSplit.SplitterDistance -lt 300){ $helpSplit.SplitterDistance=320 } }catch{} })
[void](Primary (Btn $headerActions 'Refresh' { Refresh-All } $false))
[void](Btn $headerActions 'Help  (F1)' { Show-ContextHelp } $false)

# ---- Home: the dashboard --------------------------------------------------
$homeTab=Tab-New 'Home' 'Home' 'Your PC at a glance' 0xE80F
$homeScroll=New-Object Windows.Forms.Panel; $homeScroll.Dock='Fill'; $homeScroll.AutoScroll=$true
$homeGrid=New-Object Windows.Forms.TableLayoutPanel; $homeGrid.Dock='Top'; $homeGrid.Height=1000; $homeGrid.ColumnCount=2; $homeGrid.RowCount=5
[void]$homeGrid.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent',50))); [void]$homeGrid.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent',50)))
# Rows: status banner, KPIs, quick actions, charts, space + attention.
foreach($h in @(96,140,138,320,340)){ [void]$homeGrid.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute',$h))) }
$homeGrid.Height=1038
# Status banner: one plain sentence about the PC and the single best next step.
$heroCard=New-Card; $heroCard.Padding=New-Object Windows.Forms.Padding(20,10,20,10)
$heroTable=New-Object Windows.Forms.TableLayoutPanel; $heroTable.Dock='Fill'; $heroTable.ColumnCount=3; $heroTable.RowCount=1; $heroTable.Name='cardbody'
[void]$heroTable.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute',64))); [void]$heroTable.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent',100))); [void]$heroTable.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute',240)))
[void]$heroTable.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent',100)))
$heroIcon=New-Object Windows.Forms.PictureBox; $heroIcon.Dock='Fill'; $heroIcon.SizeMode='CenterImage'
$heroText=New-Object Windows.Forms.Panel; $heroText.Dock='Fill'; $heroText.Name='cardbody'; $heroText.Padding=New-Object Windows.Forms.Padding(0,0,0,0)
$heroTitle=New-Object Windows.Forms.Label; $heroTitle.Dock='Top'; $heroTitle.Height=32; $heroTitle.Font=New-Object Drawing.Font('Segoe UI Semibold',15.5); $heroTitle.TextAlign='BottomLeft'; $heroTitle.AutoEllipsis=$true
$heroSub=New-Object Windows.Forms.Label; $heroSub.Dock='Fill'; $heroSub.Name='muted'; $heroSub.Font=New-Object Drawing.Font('Segoe UI',10); $heroSub.TextAlign='TopLeft'; $heroSub.AutoEllipsis=$true
$heroText.Controls.Add($heroSub); $heroText.Controls.Add($heroTitle)
$heroBtn=New-Object Windows.Forms.Button; $heroBtn.Anchor='Right'; $heroBtn.Size=New-Object Drawing.Size(220,46); $heroBtn.Margin=New-Object Windows.Forms.Padding(0); $heroBtn.Text='Check storage now'; Set-ButtonRole $heroBtn 'primary'; $heroBtn.TextAlign='MiddleCenter'; $heroBtn.Padding=New-Object Windows.Forms.Padding(0)
$heroBtn.Tag={ Run-Audit $true }
$heroBtn.Add_Click({param($s,$e) try{ & $s.Tag }catch{ Alert $_.Exception.Message }})
$script:busyButtons.Add($heroBtn)
$heroTable.Controls.Add($heroIcon,0,0); $heroTable.Controls.Add($heroText,1,0); $heroTable.Controls.Add($heroBtn,2,0)
$heroCard.Tag.Body.Controls.Add($heroTable); $homeGrid.Controls.Add($heroCard,0,0); $homeGrid.SetColumnSpan($heroCard,2)
function Set-Hero([string]$state,[string]$title,[string]$sub,[string]$buttonText,[scriptblock]$action){
    $col=switch($state){'good'{$script:T.Good}'warn'{$script:T.Warn}'bad'{$script:T.Bad}default{$script:T.Accent}}
    $glyph=switch($state){'good'{0xE73E}'warn'{0xE7BA}'bad'{0xE783}default{0xE946}}
    $old=$heroIcon.Image; $heroIcon.Image=New-BadgeBitmap $glyph $col 52 $true; if($old){$old.Dispose()}; $heroCard.Tag.Accent=$col; $heroCard.Invalidate()
    $heroTitle.Text=$title; $heroSub.Text=$sub; $heroBtn.Text=$buttonText; $heroBtn.Tag=$action
}
$kpiRow=New-Object Windows.Forms.TableLayoutPanel; $kpiRow.Dock='Fill'; $kpiRow.ColumnCount=4; $kpiRow.RowCount=1; $kpiRow.Margin=New-Object Windows.Forms.Padding(0)
foreach($i in 1..4){ [void]$kpiRow.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent',25))) }
$kpiFree=New-Kpi 'Free space on C:' 0xEDA2; $kpiExt=New-Kpi 'External drive' 0xE88E; $kpiProj=New-Kpi 'Projects' 0xE8B7; $kpiCheck=New-Kpi 'Last storage check' 0xE81C
$kpiRow.Controls.Add($kpiFree,0,0); $kpiRow.Controls.Add($kpiExt,1,0); $kpiRow.Controls.Add($kpiProj,2,0); $kpiRow.Controls.Add($kpiCheck,3,0)
$homeGrid.Controls.Add($kpiRow,0,1); $homeGrid.SetColumnSpan($kpiRow,2)
$drivesCard=New-Card 'Drives' 'Live usage of your internal SSD and external drive'
$donutChart=New-Chart { param($g,$w,$h,$data)
    if($null -eq $data){return}
    $n=@($data).Count; $colW=$w/[Math]::Max(1,$n)
    $d=[Math]::Max(60,[Math]::Min($h-58,$colW-40)); $i=0
    foreach($dr in $data){
        $x=$colW*$i+($colW-$d)/2
        Draw-Donut $g $x 0 $d $dr
        Draw-Text $g $dr.Title 10.5 $script:T.Ink ($colW*$i+$colW/2) ($d+6) 'Center' $true ($colW-8)
        Draw-Text $g $dr.Detail 9 $script:T.Muted ($colW*$i+$colW/2) ($d+28) 'Center' $false ($colW-8)
        $i++
    }
}
$drivesCard.Tag.Body.Controls.Add($donutChart); $homeGrid.Controls.Add($drivesCard,0,3)
$historyCard=New-Card 'Used space over time' 'From your storage checks (GB used)'
$lineChart=New-Chart { param($g,$w,$h,$data) if($data){ Draw-LineChart $g $w $h $data } }
$historyCard.Tag.Body.Controls.Add($lineChart); $homeGrid.Controls.Add($historyCard,1,3)
$spaceCard=New-Card 'What uses space on C:' 'Largest top-level folders in your latest storage check'
$barsChart=New-Chart { param($g,$w,$h,$data) if($data){ Draw-HBars $g $w $h $data } }
$spaceCard.Tag.Body.Controls.Add($barsChart); $homeGrid.Controls.Add($spaceCard,0,4)
$attentionCard=New-Card 'Needs your attention' 'Things worth a look, with a shortcut to each'
$attention=New-Object Windows.Forms.FlowLayoutPanel; $attention.Dock='Fill'; $attention.FlowDirection='TopDown'; $attention.WrapContents=$false; $attention.AutoScroll=$true
$attentionCard.Tag.Body.Controls.Add($attention); $homeGrid.Controls.Add($attentionCard,1,4)
$actionsCard=New-Card 'What would you like to do?'
$actionTiles=New-Object Windows.Forms.FlowLayoutPanel; $actionTiles.Dock='Fill'; $actionTiles.WrapContents=$true
$actionsCard.Tag.Body.Controls.Add($actionTiles); $homeGrid.Controls.Add($actionsCard,0,2); $homeGrid.SetColumnSpan($actionsCard,2)
function Add-ActionTile([string]$text,[int]$icon,[scriptblock]$action,[string]$role='tile',[bool]$lock=$true){
    $b=New-Object Windows.Forms.Button; $b.Text='  '+$text; $b.Size=New-Object Drawing.Size(226,62); $b.Margin=New-Object Windows.Forms.Padding(0,2,12,0)
    $b.TextAlign='MiddleLeft'; $b.ImageAlign='MiddleLeft'; $b.TextImageRelation='ImageBeforeText'; $b.Padding=New-Object Windows.Forms.Padding(12,0,0,0)
    Set-ButtonRole $b $role; $b.Tag=@{Action=$action;Icon=$icon}
    $b.Add_Click({param($s,$e) try{ & $s.Tag.Action }catch{ Alert $_.Exception.Message }})
    $actionTiles.Controls.Add($b); if($lock){$script:busyButtons.Add($b)}
}
Add-ActionTile 'Check storage now' 0xE721 { Run-Audit $true } 'primary'
Add-ActionTile 'Clean up junk files' 0xEA99 { Start-JunkPreview } 'tile'
Add-ActionTile 'See what uses space' 0xEDA2 { $tabs.SelectedTab=$reportsTab } 'tile' $false
Add-ActionTile 'Manage projects' 0xE8B7 { $tabs.SelectedTab=$projectsTab } 'tile' $false
Add-ActionTile 'Manage apps' 0xE71D { $tabs.SelectedTab=$softwareTab } 'tile' $false
$homeScroll.Controls.Add($homeGrid)
$homeTab.Controls.Add($homeScroll)
$homeScroll.Add_Resize({ param($s,$e) $homeGrid.Width=$s.ClientSize.Width })
# Five action tiles share the row width.
$actionTiles.Add_Resize({ param($s,$e) $w=[Math]::Max(160,[int][Math]::Floor(($s.ClientSize.Width-5*12-6)/5)); foreach($b in $s.Controls){ $b.Width=$w } })
# Storage: browse folders by size, plus the detailed views of any storage check.
$reportsTab=Tab-New 'Storage & reports' 'Storage' 'See which folders use your disk space. Double-click a folder to look inside.' 0xEDA2 'Storage'; $reportsBar=Panel-Flow
[void](Primary (Add-ActionCard $reportsBar 'Check storage now' { Run-Audit $true }))
[void](Add-ActionCard $reportsBar 'Full check (all drives)' { Run-Audit })
$reportsBar.Controls.Add((Text-Label 'Results from'))
$reportPick=New-Object PCC.UiCombo; $reportPick.DropDownStyle='DropDownList'; $reportPick.Width=330; $reportsBar.Controls.Add($reportPick)
$reportGrid=Grid-New
[void](Add-ActionCard $reportsBar 'Open report' { if($script:selectedAudit){Show-HtmlReport 'Storage check report' (Join-Path $script:selectedAudit 'Report.html')}else{throw 'No storage check yet. Click Check storage now.'} } $false)
$viewBar=Panel-Flow; $viewBar.Controls.Add((Text-Label 'Show'))
$viewPick=New-Object PCC.UiCombo; $viewPick.DropDownStyle='DropDownList'; $viewPick.Width=190
[void]$viewPick.Items.AddRange([object[]]@('Browse folders','Largest folders','Largest files','Cache locations','Folder changes','Application changes','Installed applications','Scan issues','Drive history'))
$viewBar.Controls.Add($viewPick)
$browseUp=Btn $viewBar 'Up' { Browse-Up } $false; $browseUp.MinimumSize=New-Object Drawing.Size(70,36)
$browseOpen=Btn $viewBar 'Open in Explorer' { Browse-OpenSelected } $false
$viewBar.Controls.Add((Text-Label 'Filter'))
$filter=Box-Input $viewBar 200
$viewInfo=Text-Label '' 9; $viewBar.Controls.Add($viewInfo)
$browseCrumb=New-Object Windows.Forms.Label; $browseCrumb.Dock='Top'; $browseCrumb.Height=30; $browseCrumb.Font=New-Object Drawing.Font('Segoe UI Semibold',11); $browseCrumb.Padding=New-Object Windows.Forms.Padding(12,4,0,0); $browseCrumb.AutoEllipsis=$true
$reportBars=Panel-Flow 'TopDown'; $reportBars.WrapContents=$false; $reportBars.Controls.Add($reportsBar); $reportBars.Controls.Add($viewBar); $reportBars.Controls.Add($browseCrumb)
Tab-Layout $reportsTab $reportGrid $reportBars
$script:browsePath=''
$script:folderIndexCache=@{}
# Folder index of one storage check (Folders.csv), cached; two checks at most.
function Get-FolderIndexFor([string]$auditFolder){
    if(-not $script:folderIndexCache.ContainsKey($auditFolder)){
        if($script:folderIndexCache.Count -ge 2){ $script:folderIndexCache=@{} }
        $script:folderIndexCache[$auditFolder]=Read-FolderIndex (Join-Path $auditFolder 'Folders.csv')
    }
    $script:folderIndexCache[$auditFolder]
}
function Browse-To([string]$path){ $script:browsePath=$path; Show-Browse }
function Browse-Up {
    if([string]$viewPick.SelectedItem -ne 'Browse folders'){return}
    $cur=$script:browsePath
    if($cur -eq ''){return}
    $parent=Get-ParentPath $cur
    if($parent -eq '' -and $script:selectedAudit -and @((Get-FolderIndexFor $script:selectedAudit).Roots).Count -le 1){ return }
    Browse-To $parent
}
function Browse-OpenSelected {
    $path=$script:browsePath
    if($reportGrid.SelectedRows.Count -eq 1 -and $reportGrid.Columns.Contains('Path')){ $p=[string]$reportGrid.SelectedRows[0].Cells['Path'].Value; if($p){$path=$p} }
    if(-not $path){ throw 'Select a folder first.' }
    Open-Local $path
}
function Show-Browse {
    $columns=@('Name','Size','Share','Path')
    if(-not $script:selectedAudit){ Fill-Grid $reportGrid @() $columns; $browseCrumb.Text='No storage check yet'; $viewInfo.Text='Click Check storage now to see where your space goes.'; return }
    $idx=Get-FolderIndexFor $script:selectedAudit
    $cur=$script:browsePath
    if($cur -ne '' -and -not $idx.Size.ContainsKey($cur.ToLowerInvariant())){ $cur='' }
    if($cur -eq '' -and @($idx.Roots).Count -eq 1){ $cur=@($idx.Roots)[0].Path }
    $script:browsePath=$cur
    $items=New-Object 'System.Collections.Generic.List[object]'
    $own=[long]0
    if($cur -eq ''){
        $total=[long]0; foreach($r in @($idx.Roots)){ $total+=[long]$r.Bytes }
        foreach($r in @($idx.Roots)){ $items.Add([pscustomobject]@{Name=$r.Path;Bytes=[long]$r.Bytes;Path=$r.Path}) }
    } else {
        $key=$cur.ToLowerInvariant(); $total=[long]$idx.Size[$key]
        $kids=@(); if($idx.Children.ContainsKey($key)){ $kids=$idx.Children[$key].ToArray() }
        $sum=[long]0; foreach($k in $kids){ $sum+=[long]$k.Bytes; $items.Add([pscustomobject]@{Name=$k.Name;Bytes=[long]$k.Bytes;Path=$k.Path}) }
        $own=$total-$sum
    }
    $list=@($items.ToArray() | Sort-Object { $_.Bytes } -Descending)
    $term=$filter.Text.Trim()
    if($term){ $list=@($list | Where-Object { $_.Name.IndexOf($term,[StringComparison]::OrdinalIgnoreCase) -ge 0 }) }
    $shown=@($list | Select-Object -First 500)
    $rows=New-Object 'System.Collections.Generic.List[object]'
    $inv=[Globalization.CultureInfo]::InvariantCulture
    foreach($i in $shown){ $pct=if($total -gt 0){100.0*$i.Bytes/$total}else{0.0}; $rows.Add([pscustomobject]@{Name=$i.Name;Size=$(if($i.Bytes -le 0){'0 KB'}else{Format-Size $i.Bytes});Share=([string]::Format($inv,'{0:0.0}',$pct));Path=$i.Path}) }
    $addOwn=($cur -ne '' -and $own -ge 1MB -and -not $term)
    if($addOwn){ $pct=if($total -gt 0){100.0*$own/$total}else{0.0}; $rows.Add([pscustomobject]@{Name='(files directly in this folder)';Size=(Format-Size $own);Share=([string]::Format($inv,'{0:0.0}',$pct));Path=''}) }
    Fill-Grid $reportGrid $rows.ToArray() $columns 600
    for($n=0;$n -lt $shown.Count;$n++){ $reportGrid.Rows[$n].Cells['Size'].Tag=[double]$shown[$n].Bytes }
    if($addOwn){ $last=$reportGrid.Rows[$rows.Count-1]; $last.Cells['Size'].Tag=[double]$own; $last.DefaultCellStyle.ForeColor=$script:T.Muted }
    $reportGrid.Columns['Path'].Visible=$false
    $reportGrid.Columns['Name'].FillWeight=300; $reportGrid.Columns['Size'].FillWeight=90; $reportGrid.Columns['Share'].FillWeight=260
    $browseCrumb.Text=if($cur){"$cur   -   $(Format-Size $total)"}else{'All drives'}
    $viewInfo.Text=if($list.Count){"$($list.Count) item(s), largest first. Double-click a folder to open it."}elseif($cur -ne '' -and -not $term){'No subfolders here. Use Open in Explorer to see the files.'}else{'Nothing matches.'}
}
$reportGrid.Add_CellDoubleClick({ param($s,$e)
    try{
        if($e.RowIndex -lt 0 -or [string]$viewPick.SelectedItem -ne 'Browse folders'){return}
        $p=[string]$reportGrid.Rows[$e.RowIndex].Cells['Path'].Value
        if($p){
            $idx=Get-FolderIndexFor $script:selectedAudit
            if($idx.Children.ContainsKey($p.ToLowerInvariant())){ Browse-To $p } else { Set-Status 'That folder has no subfolders. Use Open in Explorer to see its files.' }
        }
    }catch{ Set-Status $_.Exception.Message 'warn' }
})
# History and arbitrary snapshot comparison (read-only except optional labels).
$historyTab=Tab-New 'Audit history' 'History' 'Compare two storage checks to see what changed in between' 0xE81C 'History'
$historyBar=Panel-Flow 'TopDown'; $historyBar.WrapContents=$false
$compareRow=Panel-Flow; $historyBar.Controls.Add($compareRow)
$compareRow.Controls.Add((Text-Label 'Earlier check'))
$compareFrom=New-Object PCC.UiCombo; $compareFrom.DropDownStyle='DropDownList'; $compareFrom.Width=360; $compareRow.Controls.Add($compareFrom)
$compareRow.Controls.Add((Text-Label 'Later check'))
$compareTo=New-Object PCC.UiCombo; $compareTo.DropDownStyle='DropDownList'; $compareTo.Width=360; $compareRow.Controls.Add($compareTo)
$compareActions=Panel-Flow; $historyBar.Controls.Add($compareActions)
[void](Primary (Add-ActionCard $compareActions 'Last two checks' { Select-Comparison $false; Compare-Audits 'Drives' } $false))
[void](Add-ActionCard $compareActions 'First vs latest' { Select-Comparison $true; Compare-Audits 'Drives' } $false)
[void](Add-ActionCard $compareActions 'Compare drives' { Compare-Audits 'Drives' } $false)
[void](Add-ActionCard $compareActions 'Compare folders' { Compare-Audits 'Folders' } $false)
[void](Add-ActionCard $compareActions 'Compare apps' { Compare-Audits 'Apps' } $false)
[void](Add-ActionCard $compareActions 'List all checks' { Show-AuditRuns } $false)
$nameRow=Panel-Flow; $historyBar.Controls.Add($nameRow)
$nameRow.Controls.Add((Text-Label 'Name for the later check'))
$auditNameInput=Box-Input $nameRow 290
[void](Btn $nameRow 'Save name' { Save-AuditLabel } $false)
[void](Btn $nameRow 'Clear name' { $auditNameInput.Text=''; Save-AuditLabel } $false)
$historyInfo=Text-Label 'Pick two storage checks and click a Compare button.' 10; $historyBar.Controls.Add($historyInfo)
$historyGrid=Grid-New; Tab-Layout $historyTab $historyGrid $historyBar
# Software
$softwareTab=Tab-New 'Software' 'Apps' 'Install or remove programs. Every change is recorded so you can see what it did.' 0xE71D 'Apps'; $softwareBar=Panel-Flow 'TopDown'; $softwareBar.WrapContents=$false
$softwareRow=Panel-Flow; $softwareBar.Controls.Add($softwareRow); $softwareRow.Controls.Add((Text-Label 'App name or ID'))
$package=New-Object PCC.UiCombo; $package.Width=280; $package.DropDownStyle='DropDown'
[void]$package.Items.AddRange([object[]]@('Git.Git','Microsoft.VisualStudioCode','astral-sh.uv','OpenJS.NodeJS.LTS','GitHub.cli','Microsoft.PowerShell','7zip.7zip','Valve.Steam','Unity.UnityHub','Docker.DockerDesktop'))
$softwareRow.Controls.Add($package)
[void](Add-ActionCard $softwareRow 'Search' { Package-Search })
[void](Add-ActionCard $softwareRow 'Details' { Package-Details })
[void](Primary (Add-ActionCard $softwareRow 'Install' { Package-Action 'install' }))
[void](Add-ActionCard $softwareRow 'Update app' { Start-ProgramUpdate @(Get-PackageId) })
[void](Add-ActionCard $softwareRow 'Uninstall' { Package-Action 'uninstall' })
$locRow=Panel-Flow; $softwareBar.Controls.Add($locRow); $locRow.Controls.Add((Text-Label 'Install folder (optional)'))
$location=Box-Input $locRow 300
[void](Btn $locRow 'Browse' { $d=New-Object Windows.Forms.FolderBrowserDialog; if($d.ShowDialog() -eq 'OK'){$location.Text=$d.SelectedPath};$d.Dispose() } $false)
[void](Add-ActionCard $locRow 'Install history' { Open-Local (Join-Path $root 'Logs\Installations') } $false)
$appRow=Panel-Flow; $softwareBar.Controls.Add($appRow)
$appRow.Controls.Add((Text-Label 'Installed on this PC' 11 $true))
[void](Add-ActionCard $appRow 'Find leftovers' { Start-LeftoverScan })
$appRow.Controls.Add((Text-Label 'Filter'))
$appFilter=Box-Input $appRow 220
$appSystem=New-Object Windows.Forms.CheckBox; $appSystem.Text='Include Windows built-in apps'; $appSystem.AutoSize=$true; $appSystem.Margin=New-Object Windows.Forms.Padding(10,12,4,4); $appRow.Controls.Add($appSystem)
$appInfo=Text-Label '' 9; $appRow.Controls.Add($appInfo)
$softwareBar.Controls.Add((Text-Label 'Tip: type part of an app name and click Search to find its ID. Installers may ignore the install folder. Nothing is accepted silently: a window may ask you to agree or confirm.' 9))
$appUses=Text-Label 'Select a program to see which of your projects use it.' 9; $softwareBar.Controls.Add($appUses)
$softwareGrid=Grid-New; Tab-Layout $softwareTab $softwareGrid $softwareBar
$softwareGrid.Add_SelectionChanged({ try{ if($softwareGrid.SelectedRows.Count -eq 1){ $script:uninstallSource='row' }; Update-AppUses }catch{} })
$package.Add_TextChanged({ $script:uninstallSource='id' })
# Packages: everything installed for coding projects (read-only inventory)
$packagesTab=Tab-New 'Packages' 'Packages' 'Libraries and tools used by your projects. Looking is read-only; Update and Uninstall ask first.' 0xE7B8 'Packages'; $pkgBar=Panel-Flow 'TopDown'; $pkgBar.WrapContents=$false
$pkgRow=Panel-Flow; $pkgBar.Controls.Add($pkgRow)
[void](Primary (Add-ActionCard $pkgRow 'Scan packages' { Start-PackageScan }))
$pkgRow.Controls.Add((Text-Label 'Filter'))
$pkgFilter=Box-Input $pkgRow 200
$pkgRow.Controls.Add((Text-Label 'Type'))
$pkgEco=New-Object PCC.UiCombo; $pkgEco.DropDownStyle='DropDownList'; $pkgEco.Width=130; [void]$pkgEco.Items.AddRange(@('All','Python','Node','VS Code','.NET (NuGet)')); $pkgEco.SelectedIndex=0; $pkgRow.Controls.Add($pkgEco)
$pkgScope=New-Object PCC.UiCombo; $pkgScope.DropDownStyle='DropDownList'; $pkgScope.Width=130; [void]$pkgScope.Items.AddRange(@('All places','Project','Global','Tool','User','Environment','Editor','Cache','Interpreter')); $pkgScope.SelectedIndex=0; $pkgRow.Controls.Add($pkgScope)
$pkgShow=New-Object PCC.UiCombo; $pkgShow.DropDownStyle='DropDownList'; $pkgShow.Width=190; [void]$pkgShow.Items.AddRange(@('All packages','Several versions only')); $pkgShow.SelectedIndex=0; $pkgRow.Controls.Add($pkgShow)
$pkgRow2=Panel-Flow; $pkgBar.Controls.Add($pkgRow2)
[void](Add-ActionCard $pkgRow2 'Who uses it' { Show-PackageUsers } $false)
[void](Add-ActionCard $pkgRow2 'Measure size' { Measure-SelectedPackage } $false)
[void](Add-ActionCard $pkgRow2 'Check online (optional)' { Check-PackageOnline } $false)
[void](Add-ActionCard $pkgRow2 'Update' { Start-PackageAction 'Update' } $true)
[void](Add-ActionCard $pkgRow2 'Uninstall' { Start-PackageAction 'Uninstall' } $true)
[void](Add-ActionCard $pkgRow2 'Open folder' { Open-SelectedPackageFolder } $false)
[void](Add-ActionCard $pkgRow2 'Copy list' { Copy-PackageList } $false)
$pkgInfo=Text-Label 'Click Scan packages to read what is installed.' 9; $pkgBar.Controls.Add($pkgInfo)
$pkgBar.Controls.Add((Text-Label 'Project = inside a project (.venv, node_modules). Global = installed for the whole user. Tool = a uv or pipx tool. User = pip --user. Environment = a conda environment. Cache = downloaded copies kept by a package manager (not necessarily in use). Status compares only versions found on this PC; nothing is looked up online unless you click Check online.' 9))
$pkgGrid=Grid-New; Tab-Layout $packagesTab $pkgGrid $pkgBar
# Cleanup
$cleanupTab=Tab-New 'Cleanup' 'Clean up' 'Free up space safely. Nothing is deleted until you confirm.' 0xEA99 'Clean up'; $cleanupBar=Panel-Flow 'TopDown'; $cleanupBar.WrapContents=$false
$junkRow=Panel-Flow; $cleanupBar.Controls.Add($junkRow)
$junkRow.Controls.Add((Text-Label 'Everyday junk' 11 $true))
[void](Primary (Add-ActionCard $junkRow 'Find junk files' { Start-JunkPreview }))
[void](Add-ActionCard $junkRow 'Find duplicate files' { Start-DuplicateScan })
$junkRow.Controls.Add((Text-Label 'Junk: temporary files older than 2 days and the Recycle Bin. Duplicates: identical large files in your personal folders. You always see the result first.' 9))
$cleanRow=Panel-Flow; $cleanupBar.Controls.Add($cleanRow)
$cleanRow.Controls.Add((Text-Label 'Project folders that can be rebuilt' 11 $true))
[void](Add-ActionCard $cleanRow 'Refresh list' { Refresh-Cleanup } $false)
[void](Add-ActionCard $cleanRow 'Preview selected' { Cleanup-Action $false })
$cleanDelete=Add-ActionCard $cleanRow 'Delete selected' { Cleanup-Action $true }
[void](Add-ActionCard $cleanRow 'Open selected folder' { Open-Local (Selected-Candidate) } $false)
[void](Add-ActionCard $cleanRow 'History' { Open-Local (Join-Path $root 'Logs\Cleanup') } $false)
$cleanupBar.Controls.Add((Text-Label 'These are node_modules, .venv and Unity Library folders found by your latest storage check. Select one, click Preview, then Delete. Deleting is permanent: close the related programs first.' 9))
$cleanupGrid=Grid-New; Tab-Layout $cleanupTab $cleanupGrid $cleanupBar
# Summary: how much could be freed, largest candidates as bars.
$cleanSummary=New-Object Windows.Forms.TableLayoutPanel; $cleanSummary.Height=210; $cleanSummary.ColumnCount=2; $cleanSummary.Margin=New-Object Windows.Forms.Padding(0)
[void]$cleanSummary.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute',300))); [void]$cleanSummary.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent',100)))
$kpiClean=New-Kpi 'You could free up to' 0xEA99
$cleanChartCard=New-Card 'Largest rebuildable folders'
$cleanChart=New-Chart { param($g,$w,$h,$data) if($data){ Draw-HBars $g $w $h $data } }
$cleanChartCard.Tag.Body.Controls.Add($cleanChart)
$cleanSummary.Controls.Add($kpiClean,0,0); $cleanSummary.Controls.Add($cleanChartCard,1,0)
Add-BelowToolbar $cleanupTab $cleanSummary
# Development configuration
$configTab=Tab-New 'Development' 'Developer setup' 'Where your package caches, SDKs and WSL live' 0xE943 'Developer'; $configBar=Panel-Flow 'TopDown'; $configBar.WrapContents=$false
$configRow=Panel-Flow; $configBar.Controls.Add($configRow)
[void](Primary (Add-ActionCard $configRow 'Verify paths' { Refresh-Config } $false))
[void](Add-ActionCard $configRow 'Set offline-safe C: paths' { Restore-DevelopmentPaths })
[void](Add-ActionCard $configRow 'Open configuration' { Open-Local (Join-Path $root 'Configuration') } $false)
[void](Add-ActionCard $configRow 'Open projects' { Open-Local ((Get-PccSettings).ExternalProjectRoots | Select-Object -First 1) } $false)
[void](Add-ActionCard $configRow 'Open caches' { Open-Local (Join-Path (Get-PccSettings).DevRoot 'Caches') } $false)
$configRow2=Panel-Flow; $configBar.Controls.Add($configRow2)
[void](Add-ActionCard $configRow2 'Open active SSD projects' { Open-Local (Get-PccSettings).ActiveProjectRoots[0] } $false)
[void](Add-ActionCard $configRow2 'WSL status' { Start-Task 'WSL status' '& wsl.exe --version; & wsl.exe --status; & wsl.exe --list --all --verbose' $null '' $false $true })
$configBar.Controls.Add((Text-Label 'Expected vs persistent user environment variables. Restore configured paths only when needed. It backs up values and does not migrate files.' 9))
$configGrid=Grid-New; Tab-Layout $configTab $configGrid $configBar
# Projects and tool inventory
$projectsTab=Tab-New 'Projects' 'Projects' 'Your code projects: size and Git status. Move old ones to the external drive to free space.' 0xE8B7 'Projects'; $projectsBar=Panel-Flow 'TopDown'; $projectsBar.WrapContents=$false
$projectRow=Panel-Flow; $projectsBar.Controls.Add($projectRow)
[void](Primary (Add-ActionCard $projectRow 'Scan projects' { Scan-Projects }))
[void](Add-ActionCard $projectRow 'New local folder' { New-ProjectFolder })
$projectRow.Controls.Add((Text-Label 'Selected project:' 10 $true))
[void](Add-ActionCard $projectRow 'Open folder' { Open-Local (Selected-Project).Path } $false)
[void](Add-ActionCard $projectRow 'Open in VS Code' { Open-ProjectCode } $false)
[void](Add-ActionCard $projectRow 'Details' { Show-ProjectDetails } $false)
[void](Add-ActionCard $projectRow 'Restore dependencies' { Restore-ProjectDependencies })
[void](Add-ActionCard $projectRow 'What projects depend on' { $tabs.SelectedTab=$devToolsTab; Start-DependencyScan })
$deleteProjectBtn=Add-ActionCard $projectRow 'Delete project...' { Start-DeleteProject }
$projectRow2=Panel-Flow; $projectsBar.Controls.Add($projectRow2)
$projectRow2.Controls.Add((Text-Label 'External drive:' 10 $true))
[void](Add-ActionCard $projectRow2 'Archive to external drive...' { Start-ArchivePreflight })
[void](Add-ActionCard $projectRow2 'Remove local copy...' { Start-RemoveSource })
[void](Add-ActionCard $projectRow2 'Copy / restore to C:...' { Start-ProjectRestore })
[void](Add-ActionCard $projectRow2 'Verify archive' { Start-ArchiveVerify })
$projectRow3=Panel-Flow; $projectsBar.Controls.Add($projectRow3); $projectRow3.Controls.Add((Text-Label 'Show'))
$projectView=New-Object PCC.UiCombo; $projectView.DropDownStyle='DropDownList'; $projectView.Width=170
[void]$projectView.Items.AddRange([object[]]@('Projects','Archives')); $projectView.SelectedIndex=0; $projectRow3.Controls.Add($projectView)
$projectRow3.Controls.Add((Text-Label 'Filter')); $projectFilter=Box-Input $projectRow3 220
$projectInfo=Text-Label 'Click Scan projects to measure sizes and Git state (read-only).' 9; $projectRow3.Controls.Add($projectInfo)
$projectsGrid=Grid-New; Tab-Layout $projectsTab $projectsGrid $projectsBar
# Summary: totals and where each project's space goes.
$projSummary=New-Object Windows.Forms.TableLayoutPanel; $projSummary.Height=230; $projSummary.ColumnCount=2; $projSummary.Margin=New-Object Windows.Forms.Padding(0)
[void]$projSummary.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute',300))); [void]$projSummary.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent',100)))
$projStats=New-Object Windows.Forms.TableLayoutPanel; $projStats.Dock='Fill'; $projStats.RowCount=2; $projStats.Margin=New-Object Windows.Forms.Padding(0)
[void]$projStats.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent',50))); [void]$projStats.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent',50)))
$kpiProjSize=New-Kpi 'Total project size'; $kpiProjDeps=New-Kpi 'Rebuildable dependencies'
foreach($k in @($kpiProjSize,$kpiProjDeps)){ $k.Tag.Value.Font=New-Object Drawing.Font('Segoe UI Semibold',16); $k.Tag.Value.Height=32; $k.Padding=New-Object Windows.Forms.Padding(16,8,16,6) }
$projStats.Controls.Add($kpiProjSize,0,0); $projStats.Controls.Add($kpiProjDeps,0,1)
$projChartCard=New-Card 'Where project space goes' 'Largest projects, split into source, dependencies and Git history'
$projChart=New-Chart { param($g,$w,$h,$data) if($data){ Draw-StackedBars $g $w $h $data } }
$projChartCard.Tag.Body.Controls.Add($projChart)
$projSummary.Controls.Add($projStats,0,0); $projSummary.Controls.Add($projChartCard,1,0)
Add-BelowToolbar $projectsTab $projSummary
$devToolsTab=Tab-New 'Dev tools' 'Developer tools' 'Installed tools, Python versions, global packages and extensions' 0xEC7A 'Dev tools'; $devToolsBar=Panel-Flow 'TopDown'; $devToolsBar.WrapContents=$false
$devToolsRow=Panel-Flow; $devToolsRow.Name='devrow'; $devToolsBar.Controls.Add($devToolsRow)
[void](Primary (Add-ActionCard $devToolsRow 'Refresh tools' { Refresh-DevTools } $false))
[void](Add-ActionCard $devToolsRow 'Clean dev caches' { Start-DevCachePreview })
[void](Add-ActionCard $devToolsRow 'Measure dev storage' { Start-DevStorageReport })
[void](Add-ActionCard $devToolsRow 'Check environment' { Start-EnvCheck })
[void](Add-ActionCard $devToolsRow 'Project dependencies' { Start-DependencyScan })
[void](Add-ActionCard $devToolsRow 'Who uses what' { Show-DependencyUsers } $false)
[void](Add-ActionCard $devToolsRow 'Copy environment brief for AI' { Copy-AiEnvironmentBrief } $false)
[void](Add-ActionCard $devToolsRow 'uv Python versions' { Start-Task 'uv Python versions' '& uv python list --only-installed; if($LASTEXITCODE -ne 0){throw "uv failed: $LASTEXITCODE"}' $null '' $false $true })
[void](Add-ActionCard $devToolsRow 'uv tools' { Start-Task 'uv tools' '& uv tool list; if($LASTEXITCODE -ne 0){throw "uv failed: $LASTEXITCODE"}' $null '' $false $true })
[void](Add-ActionCard $devToolsRow 'npm global packages' { Start-Task 'npm global packages' '& npm.cmd list -g --depth=0; if($LASTEXITCODE -ne 0){throw "npm failed: $LASTEXITCODE"}' $null '' $false $true })
[void](Add-ActionCard $devToolsRow 'npm locations' { Start-Task 'npm locations' '& npm.cmd config get cache; if($LASTEXITCODE -ne 0){throw "npm failed: $LASTEXITCODE"}; & npm.cmd root -g; if($LASTEXITCODE -ne 0){throw "npm failed: $LASTEXITCODE"}' $null '' $false $true })
[void](Add-ActionCard $devToolsRow 'VS Code extensions' { Start-Task 'VS Code extensions' '& code.cmd --list-extensions --show-versions; if($LASTEXITCODE -ne 0){throw "code failed: $LASTEXITCODE"}' $null '' $false $true })
$devToolsBar.Controls.Add((Text-Label 'Tool paths come from this dashboard process. Restart after installs or user environment changes.' 9))
$devToolsGrid=Grid-New; Tab-Layout $devToolsTab $devToolsGrid $devToolsBar
# System utilities
$systemTab=Tab-New 'System' 'System' 'Windows settings, maintenance and optimization' 0xE7F4 'System'; $systemBar=Panel-Flow 'TopDown'; $systemBar.WrapContents=$false
$systemBody=Panel-Flow 'TopDown'; $systemBody.AutoSize=$false; $systemBody.WrapContents=$false; $systemBody.AutoScroll=$true
$systemBody.Controls.Add((Text-Label 'Windows controls' 16 $true))
$sysRow=Panel-Flow; $sysRow.Name='bigrow'; $systemBody.Controls.Add($sysRow)
[void](Primary (Add-ActionCard $sysRow 'Health check' { Start-HealthCheck } $false))
[void](Add-ActionCard $sysRow 'Installed apps' { Start-Process 'ms-settings:appsfeatures' } $false)
[void](Add-ActionCard $sysRow 'Storage settings' { Start-Process 'ms-settings:storagesense' } $false)
[void](Add-ActionCard $sysRow 'Windows Update' { Start-Process 'ms-settings:windowsupdate' } $false)
[void](Add-ActionCard $sysRow 'Startup apps' { Start-Process 'ms-settings:startupapps' } $false)
$systemBody.Controls.Add((Text-Label 'Windows optimization (optional; normally leave alone)' 15 $true))
$optRow=Panel-Flow; $optRow.Name='bigrow'; $systemBody.Controls.Add($optRow)
[void](Add-ActionCard $optRow 'Preview optimization' { Start-Optimize $false })
[void](Add-ActionCard $optRow 'Apply optimization' { Start-Optimize $true })
[void](Add-ActionCard $optRow 'Optimization logs' { Open-Local (Join-Path $env:LOCALAPPDATA 'WindowsOptimization') } $false)
$systemBody.Controls.Add((Text-Label 'The optimization tool runs with administrator rights (one Windows prompt), shows its result in a window when it finishes, and preserves the existing restore-point safeguard.' 9))
$systemBody.Controls.Add((Text-Label 'Portable tools and inventory' 15 $true))
$toolsRow=Panel-Flow; $toolsRow.Name='bigrow'; $systemBody.Controls.Add($toolsRow)
[void](Add-ActionCard $toolsRow 'Portable apps folder' { Open-Local (Join-Path (Split-Path -Parent (Get-PccSettings).DevRoot) 'Software\Portable') } $false)
[void](Add-ActionCard $toolsRow 'Original baseline inventory' { Open-Local (Join-Path $root 'Inventory') } $false)
[void](Add-ActionCard $toolsRow 'Dashboard files' { Open-Local $PSScriptRoot } $false)
Tab-Layout $systemTab $systemBody $systemBar
# ---- Scripts page: one-click tools from the fixed catalog (Engine\Scripts.ps1) ----
# ---- Actions on results (1.12.0) ----------------------------------------------------------
# Harmless "open" actions use a fixed list of Windows tools: no text from a result reaches a command line.
$script:windowsTools=@{
    services=@('services.msc'); taskschd=@('taskschd.msc'); devmgmt=@('devmgmt.msc'); eventvwr=@('eventvwr.msc')
    reliability=@('perfmon.exe','/rel'); security=@('windowsdefender:'); update=@('ms-settings:windowsupdate'); startupapps=@('ms-settings:startupapps')
    storage=@('ms-settings:storagesense'); envvars=@('rundll32.exe','sysdm.cpl,EditEnvironmentVariables')
}
function Open-WindowsTool([string]$key){
    if(-not $script:windowsTools.ContainsKey($key)){ throw "Unknown Windows tool: $key" }
    $t=$script:windowsTools[$key]
    if($t.Count -gt 1){ Start-Process -FilePath $t[0] -ArgumentList $t[1] } else { Start-Process -FilePath $t[0] }
}
function New-OpenAction([string]$text,[string]$key){ @{Text=$text;Kind='open';Needs='none';Run=[scriptblock]::Create("Open-WindowsTool '$key'")} }
function New-PageAction([string]$text,[string]$tabVar){ @{Text=$text;Kind='open';Needs='none';Close=$true;Run=[scriptblock]::Create("`$tabs.SelectedTab=`$$tabVar")} }
# Catalog script id -> builder (param: task folder) returning an action spec, or $null.
$script:resultActionBuilders=@{
    'winget-upgrades'={ param($folder) Get-UpgradeActionSpec $folder }
    'startup-items'={ param($folder) @{Actions=@((New-PageAction 'Open Startup page' 'startupTab'),(New-OpenAction 'Windows startup settings' 'startupapps'))} }
    'services-stopped'={ param($folder) @{Actions=@((New-OpenAction 'Open Services' 'services'))} }
    'scheduled-tasks'={ param($folder) @{Actions=@((New-OpenAction 'Open Task Scheduler' 'taskschd'))} }
    'drivers'={ param($folder) @{Actions=@((New-OpenAction 'Open Device Manager' 'devmgmt'))} }
    'disk-smart'={ param($folder) @{Actions=@((New-OpenAction 'Open Reliability Monitor' 'reliability'),(New-OpenAction 'Open Event Viewer' 'eventvwr'))} }
    'crash-history'={ param($folder) @{Actions=@((New-OpenAction 'Open Reliability Monitor' 'reliability'),(New-OpenAction 'Open Event Viewer' 'eventvwr'))} }
    'recent-errors'={ param($folder) @{Actions=@((New-OpenAction 'Open Event Viewer' 'eventvwr'),(New-OpenAction 'Open Reliability Monitor' 'reliability'))} }
}
function Get-ResultActionBuilder([string]$id){ if($script:resultActionBuilders.ContainsKey($id)){ $script:resultActionBuilders[$id] }else{ $null } }
# Programs with updates: rows come from Upgrades.json (written by the catalog script), keyed by winget Id.
function Get-UpgradeActionSpec([string]$folder){
    $f=Join-Path $folder 'Upgrades.json'
    if(-not (Test-Path -LiteralPath $f)){ return $null }
    $d=ConvertFrom-Json -InputObject (Get-Content -LiteralPath $f -Raw)
    $rows=@(foreach($r in @($d.Rows)){ if($null -ne $r -and (Test-WingetId ([string]$r.Id))){ $r } })
    if(-not $rows.Count){ return $null }
    $script:upgradeKnown=@{}; foreach($r in $rows){ $script:upgradeKnown[[string]$r.Id]=$r }
    @{
        Hint='Tick the programs to update, then click Update selected. Update all skips the ones with a note. Nothing changes until you confirm.'
        Columns=@('Program','Installed','New version','Note')
        Rows=@(foreach($r in $rows){ @{Id=[string]$r.Id;Values=@([string]$r.Name,[string]$r.Version,[string]$r.Available,[string]$r.Note);Checked=[bool]$r.InAll;Selectable=[bool]$r.Selectable;InAll=[bool]$r.InAll} })
        Actions=@(
            @{Text='Update selected';Kind='change';Needs='selection';Run={ param($ids) Start-ProgramUpdate $ids }}
            @{Text='Update all';Kind='change';Needs='all';Run={ param($ids) Start-ProgramUpdate $ids }}
            (New-PageAction 'Open Apps page' 'softwareTab')
        )
    }
}
# Update chosen programs: confirmation with the exact commands, then ONE worker task (Engine\Update-Programs.ps1)
# that re-reads the update list, refuses ids that left it and verifies each program by reading its version back.
$script:upgradeKnown=@{}
function Start-ProgramUpdate([string[]]$ids){
    if($null -ne $script:task){ throw 'Another operation is already running.' }
    $ids=@($ids | Where-Object { Test-WingetId $_ } | Select-Object -Unique)
    if(-not $ids.Count){ throw 'Choose at least one program.' }
    $lines=New-Object 'System.Collections.Generic.List[string]'
    $lines.Add("Update $($ids.Count) program(s), one at a time:"); $lines.Add('')
    foreach($id in $ids){
        $k=$script:upgradeKnown[$id]
        $lines.Add($(if($k){"  $($k.Name)   $($k.Version) -> $($k.Available)"}else{"  $id"}))
        $lines.Add("    winget upgrade --id $id --exact --source winget --accept-package-agreements --accept-source-agreements$(if($k -and $k.Unknown){' --include-unknown'})")
    }
    $lines.Add('')
    $lines.Add('What happens:')
    $lines.Add('  - The update list is read again first. A program that no longer has an update is skipped.')
    $lines.Add('  - Each program is updated on its own, then its installed version is read back to confirm the update.')
    $lines.Add('  - The package agreements of these programs are accepted for you (that is what the command above says).')
    $lines.Add('  - An installer may show its own window or a Windows permission prompt (UAC). Close the programs first if you can.')
    $lines.Add('  - Every update is recorded under Logs\Installations, like installs.')
    $r=Show-TextDialog 'Update programs?' ($lines -join "`r`n") "Update $($ids.Count) program(s)" ''
    if(-not $r.OK){ Set-Status 'Nothing was changed.'; return }
    $cmd='& '+(Quote-PS (Join-Path $engine 'Update-Programs.ps1'))+' -Ids '+((@($ids | ForEach-Object { Quote-PS $_ })) -join ',')+' -ResultFolder __TASK_FOLDER__'
    $script:appsDirty=$true
    Start-Task "Updating $($ids.Count) program(s)" $cmd { param($folder) Show-UpdateSummary $folder } 'Cancelling stops after the program that is being updated now; an installer that already started may still finish.' $false $false
}
function Show-UpdateSummary([string]$folder){
    $d=ConvertFrom-Json -InputObject (Get-Content -LiteralPath (Join-Path $folder 'UpdateResult.json') -Raw)
    $rows=@($d.Rows | Where-Object { $null -ne $_ })
    $ok=@($rows | Where-Object { $_.Result -eq 'Succeeded' }).Count
    $table=($rows | ForEach-Object { [pscustomobject]@{Program=$_.Program;Before=$_.Before;After=$(if($_.After){$_.After}else{'-'});Result=$_.Result;Note=$_.Note} } | Format-Table -AutoSize | Out-String -Width 400).Trim()
    $verdict="Updated $ok of $($rows.Count) program(s)."
    $tone=$(if($ok -eq $rows.Count){'good'}elseif($ok){'warn'}else{'bad'})
    Set-Status $verdict $(if($tone -eq 'good'){'good'}elseif($tone -eq 'warn'){'warn'}else{'bad'})
    $text=$table+"`r`n`r`nEach result was checked by reading the installed version back. Succeeded = the new version is installed. Unchanged = winget finished but the version did not move. Refused = nothing was run."
    Show-ResultViewer 'Program updates' $text '' $verdict $tone
}
function Get-ScriptHistoryPath { Join-Path (Get-ScriptsLogDir) 'History.csv' }
function Get-ScriptLastRuns {
    $h=@{}; $p=Get-ScriptHistoryPath
    if(Test-Path -LiteralPath $p){ foreach($l in @(Get-Content -LiteralPath $p)){ $x=$l -split ','; if($x.Count -ge 2){ $h[$x[0]]=$x[1] } } }
    $h
}
function Add-ScriptHistory([string]$id){ try{ Add-Content -LiteralPath (Get-ScriptHistoryPath) -Value ("{0},{1}" -f $id,(Get-Date).ToString('yyyy-MM-dd HH:mm')) }catch{} }
function Start-CatalogScript([string]$id){
    $s=Get-ScriptById $id
    if(-not $s){ throw "Unknown script: $id" }
    if($null -ne $script:task){ throw 'Another operation is already running.' }
    $lines=@($s.Description,'',"Command: $($s.Command)")
    if($s.Admin){ $lines+=@('','This needs administrator rights. Windows asks for permission (one UAC prompt) and the script runs hidden. Its output appears in Activity while it runs and in a results window when it finishes.') }
    $lines+=$(if($s.Risk -eq 'Changes'){ @('','This changes something on your PC.') }else{ @('','This only reads information (reports open in the results window).') })
    if($s.Risk -eq 'Changes' -or $s.Admin){ if(-not (Ask ($s.Name+"`r`n`r`n"+($lines -join "`r`n")+"`r`n`r`nRun it now?"))){ return } }
    $runner=Quote-PS (Join-Path $engine 'Run-Script.ps1')
    Add-ScriptHistory $s.Id
    if($s.Admin){
        [void](Start-ElevatedTask $s.Name ('& '+$runner+' -Id '+(Quote-PS $s.Id)) (Get-ResultActionBuilder $s.Id))
    } else {
        Start-Task $s.Name ('& '+$runner+' -Id '+(Quote-PS $s.Id)+' -ResultFolder __TASK_FOLDER__') { param($folder) Update-ScriptTips } '' $false $true (Get-ResultActionBuilder $s.Id)
    }
}
$script:scriptItems=New-Object 'System.Collections.Generic.List[object]'
function Update-ScriptTips {
    $last=Get-ScriptLastRuns
    foreach($i in $script:scriptItems){
        $s=$i.Script; $tip=$s.Description+"`r`nCommand: "+$s.Command+"`r`n"+$(if($last.ContainsKey($s.Id)){"Last run: $($last[$s.Id])"}else{'Not run yet'})
        $script:scriptTip.SetToolTip($i.Button,$tip)
    }
}
$scriptsTab=Tab-New 'Scripts' 'Scripts' 'One-click tools: repair, everyday fixes, health reports and analysis' 0xE756 'Scripts'
$scriptsBar=Panel-Flow 'TopDown'; $scriptsBar.WrapContents=$false
$scriptsFilterRow=Panel-Flow; $scriptsBar.Controls.Add($scriptsFilterRow)
$scriptsFilterRow.Controls.Add((Text-Label 'Filter' 11 $true)); $scriptsFilter=Box-Input $scriptsFilterRow 280
$scriptsLegend=New-Object Windows.Forms.Panel; $scriptsLegend.Size=New-Object Drawing.Size(900,30); $scriptsLegend.Margin=New-Object Windows.Forms.Padding(8,4,8,2); Enable-DoubleBuffer $scriptsLegend
$scriptsLegend.Add_Paint({ param($s,$e)
    try{
        $T=$script:T; $g=$e.Graphics; $g.SmoothingMode='AntiAlias'; $g.TextRenderingHint='ClearTypeGridFit'; $x=2
        foreach($c in @(@('Safe',$T.Good,'only reads information'),@('Changes',$T.Warn,'changes something, asks you first'),@('Admin',$T.Accent,'Windows asks for permission once'))){
            $x+=(Draw-Chip $g $c[0] $x 5 $c[1])+6
            $f=New-Object Drawing.Font('Segoe UI',9); $b=New-Object Drawing.SolidBrush $T.Muted; $g.DrawString($c[2],$f,$b,$x,6); $x+=[int]$g.MeasureString($c[2],$f).Width+22; $f.Dispose(); $b.Dispose()
        }
    }catch{}
})
$scriptsBar.Controls.Add($scriptsLegend)
$scriptsBar.Controls.Add((Text-Label 'New here? Try "Optimization advisor", "Disk health and wear" or "Errors from the last 7 days". They only read information and tell you what is worth doing.' 10))
$scriptsBody=Panel-Flow 'TopDown'; $scriptsBody.AutoSize=$false; $scriptsBody.WrapContents=$false; $scriptsBody.AutoScroll=$true
$script:scriptGroups=New-Object 'System.Collections.Generic.List[object]'
foreach($g in @('Repair','Everyday fixes','Optimize','Health reports','Inventory','Network')){
    $items=@(Get-ScriptCatalog | Where-Object { $_.Group -eq $g })
    if(-not $items.Count){ continue }
    $info=$script:scriptGroupInfo[$g]
    $head=Panel-Flow; $head.Margin=New-Object Windows.Forms.Padding(0,10,0,0); $head.WrapContents=$false
    $pic=New-Object Windows.Forms.PictureBox; $pic.Size=New-Object Drawing.Size(34,34); $pic.SizeMode='CenterImage'; $pic.Margin=New-Object Windows.Forms.Padding(4,2,2,0); $pic.Image=New-BadgeBitmap $info.Icon $script:T.Accent 32
    $ttl=Text-Label $info.Title 15 $true; $ttl.Margin=New-Object Windows.Forms.Padding(4,4,8,0)
    $head.Controls.Add($pic); $head.Controls.Add($ttl)
    $sub=Text-Label $info.Sub 9; $sub.Margin=New-Object Windows.Forms.Padding(10,0,8,0)
    $scriptsBody.Controls.Add($head); $scriptsBody.Controls.Add($sub)
    $row=Panel-Flow; $scriptsBody.Controls.Add($row)
    $entry=@{Head=$head;Sub=$sub;Row=$row;Items=@()}
    foreach($s in $items){
        $tile=New-ScriptTile $s; $row.Controls.Add($tile)
        $rec=@{Button=$tile;Script=$s}; $script:scriptItems.Add($rec); $entry.Items+=,$rec
    }
    $script:scriptGroups.Add($entry)
}
$scriptsBody.Add_Resize({ param($s,$e) foreach($g in $script:scriptGroups){ $g.Row.MaximumSize=New-Object Drawing.Size([math]::Max(300,$s.ClientSize.Width-40),0) } })
$scriptsFilter.Add_TextChanged({
    $q=$scriptsFilter.Text.Trim()
    foreach($g in $script:scriptGroups){
        $any=$false
        foreach($i in $g.Items){ $hit=(-not $q) -or ($i.Script.Name.IndexOf($q,[StringComparison]::OrdinalIgnoreCase) -ge 0) -or ($i.Script.Description.IndexOf($q,[StringComparison]::OrdinalIgnoreCase) -ge 0); $i.Button.Visible=$hit; if($hit){$any=$true} }
        $g.Head.Visible=$any; $g.Sub.Visible=$any; $g.Row.Visible=$any
    }
})
Tab-Layout $scriptsTab $scriptsBody $scriptsBar
Update-ScriptTips
# ---- Wi-Fi page: connection, nearby networks, quality, saved networks, devices, fixes ----
function Start-WifiAction([string]$action,[string]$label){
    Start-Task $label ('& '+(Quote-PS (Join-Path $engine 'Wifi-Action.ps1'))+" -Action $action -ResultFolder __TASK_FOLDER__") {
        param($folder)
        $r=ConvertFrom-Json (Get-Content -LiteralPath (Join-Path $folder 'WifiResult.json') -Raw)
        $wifiVerdict.Text=[string]$r.Verdict
        Fill-Grid $wifiGrid @($r.Rows) @($r.Columns)
    } '' $true
}
function Get-WifiProfileNames { @(ConvertFrom-WlanProfileList (Invoke-Netsh @('wlan','show','profiles'))) }
function Get-SelectedWifiProfile {
    if($wifiGrid.SelectedRows.Count -ne 1 -or -not $wifiGrid.Columns.Contains('Network')){ throw 'Click "Saved networks" first, then select one network in the list.' }
    $n=[string]$wifiGrid.SelectedRows[0].Cells['Network'].Value
    if(@(Get-WifiProfileNames) -cnotcontains $n){ throw 'That network is not a saved Wi-Fi network on this PC.' }
    $n
}
function Show-WifiPassword {
    try{
        $n=Get-SelectedWifiProfile
        if(-not (Ask "Show the saved password of '$n' on screen?`r`n`r`nIt is shown only in the next window and is not saved to any log. Make sure nobody is looking at your screen.")){ return }
        $t=Invoke-Netsh @('wlan','show','profile',('name='+$n),'key=clear')
        $pw=''; foreach($l in ($t -split "`r?`n")){ $kv=Split-NetshLine $l; if($kv -and $kv.Key -match '(?i)(key content|nyckelinneh)'){ $pw=$kv.Value } }
        Alert $(if($pw){"Network: $n`r`nPassword: $pw"}else{"No password is stored for '$n' (open network, or a work or school network)."})
    }catch{ Alert $(if($_.Exception.Message -eq 'WLAN_LOCATION'){'Windows blocks Wi-Fi details until Location services are on. Click Location settings first.'}else{$_.Exception.Message}) }
}
function Remove-WifiProfile {
    try{
        $n=Get-SelectedWifiProfile
        $r=Show-TextDialog 'Forget Wi-Fi network' "Forget the saved network '$n'?`r`n`r`nThis PC will no longer connect to it automatically, and you will need the password to join it again. Nothing else changes." 'Forget network' '' $n
        if(-not $r.OK){ return }
        $o=Invoke-Netsh @('wlan','delete','profile',('name='+$n))
        Alert ($o.Trim()); Start-WifiAction 'Profiles' 'Saved Wi-Fi networks (read-only)'
    }catch{ Alert $(if($_.Exception.Message -eq 'WLAN_LOCATION'){'Windows blocks Wi-Fi details until Location services are on. Click Location settings first.'}else{$_.Exception.Message}) }
}
$wifiTab=Tab-New 'Wi-Fi' 'Wi-Fi and network' 'Signal, nearby networks, channel crowding, connection quality, saved networks and fixes' 0xE701 'Wi-Fi'
$wifiBar=Panel-Flow 'TopDown'; $wifiBar.WrapContents=$false
$wifiRow1=Panel-Flow; $wifiRow1.Name='wifirow'; $wifiBar.Controls.Add($wifiRow1)
[void](Primary (Add-ActionCard $wifiRow1 'Current connection' { Start-WifiAction 'Current' 'Current Wi-Fi connection (read-only)' }))
[void](Add-ActionCard $wifiRow1 'Nearby networks' { Start-WifiAction 'Scan' 'Nearby Wi-Fi networks (read-only)' })
[void](Add-ActionCard $wifiRow1 'Connection quality' { Start-WifiAction 'Quality' 'Connection quality test (read-only, about 30 s)' })
[void](Add-ActionCard $wifiRow1 'Saved networks' { Start-WifiAction 'Profiles' 'Saved Wi-Fi networks (read-only)' })
[void](Add-ActionCard $wifiRow1 'Devices on my network' { Start-WifiAction 'Devices' 'Devices on my network (read-only)' })
[void](Add-ActionCard $wifiRow1 'Speed test...' { if(Ask "Run an internet speed test?`r`n`r`nIt downloads about 25 MB and uploads about 8 MB to speed.cloudflare.com (Cloudflare's public speed-test service, no account). Cloudflare will see your IP address, like any website you visit. On a metered or mobile connection this uses data. Takes up to 40 seconds."){ Start-WifiAction 'Speed' 'Internet speed test (uses the internet, about 40 s)' } })
[void](Add-ActionCard $wifiRow1 'Location settings' { Start-Process 'ms-settings:privacy-location' } $false)
$wifiRow2=Panel-Flow; $wifiBar.Controls.Add($wifiRow2)
$wifiRow2.Controls.Add((Text-Label 'Selected saved network' 10 $true))
[void](Btn $wifiRow2 'Show password...' { Show-WifiPassword } $false)
[void](Btn $wifiRow2 'Forget network...' { Remove-WifiProfile } $false)
$wifiRow3=Panel-Flow; $wifiBar.Controls.Add($wifiRow3)
$wifiRow3.Controls.Add((Text-Label 'Fixes' 10 $true))
foreach($fid in @('flush-dns','renew-ip','restart-wifi','reset-netstack','wlan-report')){ $fs=Get-ScriptById $fid; $ft=New-ScriptTile $fs; $ft.Size=New-Object Drawing.Size(200,54); $wifiRow3.Controls.Add($ft) }
[void](Btn $wifiRow2 'Signal history file' { $p=Get-WifiHistoryPath; if(Test-Path -LiteralPath $p){ Show-ResultViewer 'Wi-Fi signal history' (ConvertTo-ViewText (Get-Content -LiteralPath $p -Raw)) '' '' } else { Alert 'No history yet. Run Connection quality while connected to Wi-Fi; each test adds one line.' } } $false)
$wifiVerdict=Text-Label 'Click "Current connection" for a plain-language summary. Everything above the Fixes row only reads; fixes ask first.' 11 $true
$wifiVerdict.MaximumSize=New-Object Drawing.Size(1000,0); $wifiBar.Controls.Add($wifiVerdict)
$wifiGrid=Grid-New; Tab-Layout $wifiTab $wifiGrid $wifiBar
# ---- Live signal graph (polls netsh every 2 s while the Wi-Fi page is open) ----
$script:wifiSamples=New-Object 'System.Collections.Generic.List[object]'
$script:wifiLive=$false; $script:wifiSampling=$false; $script:wifiLiveBtn=$null
$wifiChart=New-Chart { param($g,$w,$h,$data) if($data){ Draw-LineChart $g $w $h $data } }
$wifiChartCard=New-Card 'Live signal'; $wifiChartCard.Height=190
$wifiChartCard.Tag.Body.Controls.Add($wifiChart); $script:wifiChartTitle=@($wifiChartCard.Controls | Where-Object { $_.Name -eq 'cardtitle' })[0]; $script:wifiChartTitle.AutoEllipsis=$true
Set-ChartData $wifiChart @{Series=@();Unit='Signal %';MinY=0;MaxY=100;TimeFormat='HH:mm:ss';Empty='Click "Start live signal" to watch your signal strength change as you move around.'}
Add-BelowToolbar $wifiTab $wifiChartCard
function Set-WifiLive([bool]$on){
    $script:wifiLive=$on
    if($script:wifiLiveBtn){ $script:wifiLiveBtn.Tag.Script.Name=$(if($on){'Stop live signal'}else{'Start live signal'}); $script:wifiLiveBtn.Invalidate() }
    if($on){ $script:wifiTimer.Start(); Sample-WifiSignal } else { $script:wifiTimer.Stop() }
}
function Sample-WifiSignal {
    if($script:wifiSampling){ return }
    $script:wifiSampling=$true
    try{
        $i=Get-WifiBasicInfo
        if($null -eq $i){ throw 'NO_WIFI_ADAPTER' }
        $up=($i.State -eq 'connected')
        $y=$(if($up){[double]$i.Signal}else{0.0})
        Add-SignalSample $script:wifiSamples @{X=(Get-Date);Y=$y} 90
        Set-ChartData $wifiChart @{Series=@(@{Name=$(if($up){"Signal % - $($i.Ssid)"}else{'Signal % (not connected)'});Points=$script:wifiSamples.ToArray()});Unit='Signal %';MinY=0;MaxY=100;TimeFormat='HH:mm:ss'}
        $ys=@($script:wifiSamples.ToArray() | ForEach-Object { [double]$_.Y })
        $avg=($ys | Measure-Object -Average).Average; $min=($ys | Measure-Object -Minimum).Minimum
        $drops=@($ys | Where-Object { $_ -eq 0 }).Count
        $script:wifiChartTitle.Text=$(if($up){"Live signal: $($i.Signal)% ($($i.RssiDbm) dBm) on $($i.Band) channel $($i.Channel), $($i.RxMbps) Mbps   |   last $($ys.Count) samples: average $([math]::Round($avg))%, lowest $([math]::Round($min))%, drops $drops"}else{'Live signal: not connected to Wi-Fi'})
    }catch{
        Set-WifiLive $false
        $m=$(if($_.Exception.Message -eq 'NO_WIFI_ADAPTER'){'No Wi-Fi adapter was found on this PC, so there is no signal to graph.'}else{'The live signal could not be read: '+$_.Exception.Message})
        Alert $m
        $script:wifiChartTitle.Text='Live signal stopped'; Set-Status $m 'warn'
    }finally{ $script:wifiSampling=$false }
}
$script:wifiTimer=New-Object Windows.Forms.Timer; $script:wifiTimer.Interval=2000
# Samples only while the Wi-Fi page is showing; switching away pauses (nothing runs in the background).
$script:wifiTimer.Add_Tick({ try{ if($script:wifiLive -and $tabs.SelectedTab -eq $wifiTab){ Sample-WifiSignal } }catch{} })
$script:wifiLiveBtn=Add-ActionCard $wifiRow1 'Start live signal' { Set-WifiLive (-not $script:wifiLive) } $false
# ---- Startup page: turn programs that start with Windows off or on (reversible, nothing deleted) ----
. "$engine\StartupManager.ps1"
$script:startupRows=@(); $script:startupDirty=$true
$startupTab=Tab-New 'Startup' 'Startup programs' 'Choose which programs start with Windows. Turning one off is reversible; nothing is deleted.' 0xE7E8 'Startup'
$startupBar=Panel-Flow 'TopDown'; $startupBar.WrapContents=$false
$startupRow=Panel-Flow; $startupBar.Controls.Add($startupRow)
[void](Primary (Add-ActionCard $startupRow 'Refresh list' { Show-Startup } $false))
[void](Add-ActionCard $startupRow 'Turn off selected' { Set-SelectedStartup $false })
[void](Add-ActionCard $startupRow 'Turn on selected' { Set-SelectedStartup $true })
[void](Add-ActionCard $startupRow 'Windows startup settings' { Start-Process 'ms-settings:startupapps' } $false)
$startupInfo=Text-Label 'Entries for all users need administrator rights to change (one Windows prompt). Turning an entry off only tells Windows to skip it at sign-in, exactly like Task Manager.' 9
$startupBar.Controls.Add($startupInfo)
$startupGrid=Grid-New; Tab-Layout $startupTab $startupGrid $startupBar
function Show-Startup {
    $script:startupRows=@(Get-StartupEntries)
    $view=@($script:startupRows | Sort-Object { if($_.Enabled){0}else{1} },{ $_.Name } | ForEach-Object { [pscustomobject]@{Status=$_.Status;Name=$_.Name;Where=$_.Where;Publisher=$_.Publisher;Admin=$(if($_.NeedsAdmin){'Needs admin'}else{''});Command=$_.Command} })
    Fill-Grid $startupGrid $view @('Status','Name','Where','Publisher','Admin','Command')
    $on=@($script:startupRows | Where-Object { $_.Enabled }).Count
    $startupInfo.Text="$on of $($script:startupRows.Count) startup entries are on. Entries for all users need administrator rights to change (one Windows prompt). Turning an entry off only tells Windows to skip it at sign-in, exactly like Task Manager."
    $script:startupDirty=$false
}
function Set-SelectedStartup([bool]$enable){
    if($startupGrid.SelectedRows.Count -ne 1){ throw 'Select one startup entry first.' }
    $r=$startupGrid.SelectedRows[0]; $name=[string]$r.Cells['Name'].Value; $where=[string]$r.Cells['Where'].Value
    $e=@($script:startupRows | Where-Object { $_.Name -ceq $name -and $_.Where -ceq $where }) | Select-Object -First 1
    if(-not $e){ throw 'That entry is no longer in the list. Click Refresh list.' }
    if($e.Enabled -eq $enable){ Alert "'$name' is already $(if($enable){'on'}else{'off'})."; return }
    $verb=$(if($enable){'on'}else{'off'})
    $msg="Turn $verb '$name'?`r`n`r`nWhere: $($e.Where)`r`nRuns: $($e.Command)`r`n`r`n"+$(if($enable){'It will start with Windows again.'}else{'It will no longer start with Windows. Nothing is deleted; use Turn on to undo.'})
    if($e.NeedsAdmin){ $msg+="`r`n`r`nThis entry is for all users, so Windows will ask for administrator permission." }
    if(-not (Ask $msg)){ return }
    $cmd='& '+(Quote-PS (Join-Path $engine 'Startup-Action.ps1'))+' -Action '+$(if($enable){'Enable'}else{'Disable'})+' -Scope '+$e.Scope+' -Kind '+$e.Kind+' -Name '+(Quote-PS $e.Name)
    $script:startupDirty=$true
    if($e.NeedsAdmin){ [void](Start-ElevatedTask "Startup: turn $verb $name" $cmd) }
    else { Start-Task "Startup: turn $verb $name" $cmd { param($f) Show-Startup } '' $true $true }
}
$tabs.Add_SelectedIndexChanged({ try{ if($tabs.SelectedTab -eq $startupTab -and $script:startupDirty){ Show-Startup } }catch{ Set-Status "Startup list: $($_.Exception.Message)" 'warn' } })
# Help & Documentation: the PC Management Handbook (Docs\Handbook.md).
$helpTab=Tab-New 'Help' 'Help' 'Your PC Management Handbook: search it, copy commands' 0xE897 'Help'
$helpSplit=New-Object Windows.Forms.SplitContainer; $helpSplit.Dock='Fill'; $helpSplit.FixedPanel='Panel1'; $helpSplit.Panel1MinSize=240
# SplitterDistance only sticks once the control has its real size.
$helpTab.Add_Resize({ param($s,$e) if($helpSplit.Width -gt 700 -and $helpSplit.SplitterDistance -lt 300){ $helpSplit.SplitterDistance=320 } })
$helpSearchBar=Panel-Flow 'TopDown'; $helpSearchBar.WrapContents=$false; $helpSearchBar.Dock='Top'
$helpSearchBar.Controls.Add((Text-Label 'Search the handbook' 11 $true))
$helpSearch=Box-Input $helpSearchBar 290
$helpCount=Text-Label '' 9; $helpSearchBar.Controls.Add($helpCount)
$helpList=New-Object Windows.Forms.ListBox; $helpList.Dock='Fill'; $helpList.IntegralHeight=$false; $helpList.Font=New-Object Drawing.Font('Segoe UI',10)
$helpSplit.Panel1.Controls.Add($helpList); $helpSplit.Panel1.Controls.Add($helpSearchBar)
$helpView=New-Object Windows.Forms.RichTextBox; $helpView.Dock='Fill'; $helpView.ReadOnly=$true; $helpView.BorderStyle='None'; $helpView.DetectUrls=$true
$helpView.Add_LinkClicked({param($s,$e) if($e.LinkText -match '^https://'){Start-Process $e.LinkText}})
$helpCmdBar=Panel-Flow; $helpCmdBar.Dock='Bottom'
$helpCmdBar.Controls.Add((Text-Label 'Commands in this section'))
$helpCmds=New-Object PCC.UiCombo; $helpCmds.DropDownStyle='DropDownList'; $helpCmds.Width=430; $helpCmds.Font=New-Object Drawing.Font('Consolas',9.5); $helpCmdBar.Controls.Add($helpCmds)
[void](Btn $helpCmdBar 'Copy command' { Copy-HelpCommand } $false)
[void](Btn $helpCmdBar 'Copy section text' { if($script:helpCurrent){[Windows.Forms.Clipboard]::SetText($script:helpCurrent.Body);$script:status.Text='Section copied to the clipboard.'} } $false)
[void](Btn $helpCmdBar 'Open handbook file' { Open-Local (Get-HandbookPath) } $false)
$helpSplit.Panel2.Controls.Add($helpView); $helpSplit.Panel2.Controls.Add($helpCmdBar)
$helpTab.Controls.Add($helpSplit)
$helpTab.Controls.Add((New-Object Windows.Forms.Label -Property @{Text='Press F1 on any tab for the matching handbook section. Commands are copied, never run automatically: read them before pasting into a terminal.';Dock='Top';Height=26;Padding=(New-Object Windows.Forms.Padding(8,6,8,0))}))
# Activity
$activityTab=Tab-New 'Activity' 'Activity' 'Live output of the current or last operation' 0xE9D9 'Activity'; $activityBar=Panel-Flow
$cancelButton=Btn $activityBar 'Cancel operation' { Cancel-Task } $false
Set-ButtonRole $cancelButton 'danger'; $cancelButton.Enabled=$false
[void](Btn $activityBar 'Open task logs' { Open-Local (Join-Path $root 'Logs\Dashboard') } $false)
# Back to the page the task was started from (1.12.0); Home stays in the sidebar.
$script:activityOrigin=$null
$script:activityBackBtn=Btn $activityBar 'Back to Home' { Go-ActivityOrigin } $false
$script:activityBackBtn.Tag.Glyph=0xE72B; Set-BtnIcon $script:activityBackBtn
# The last result's actions (for example Update selected) stay one click away after its window was closed.
$script:activityResult=$null
$script:activityActBtn=Btn $activityBar 'Actions for this result...' { Open-ActivityResult } $true
$script:activityActBtn.Visible=$false
$activity=New-Object Windows.Forms.TextBox; $activity.Multiline=$true; $activity.ReadOnly=$true; $activity.ScrollBars='Both'; $activity.WordWrap=$false; $activity.Font=New-Object Drawing.Font('Consolas',10); $activity.Text='Ready. Start an operation using the dashboard.'
$script:activityWeb=$null; $script:activityFriendly=$false
$script:activityToggle=Btn $activityBar 'Show text output' { Toggle-ActivityView } $false
Tab-Layout $activityTab $activity $activityBar
function Show-ActivityText { try{ if($script:activityWeb){ $script:activityWeb.Visible=$false }; $activity.Visible=$true; $script:activityFriendly=$false; $script:activityToggle.Text='Show friendly view' }catch{} }
function Show-ActivityFriendly([string]$title,[string]$text,[string]$tone,[string]$verdict){
    try{
        if(-not $script:activityWeb){ $script:activityWeb=New-ResultBrowser $title $text $tone $verdict; $activity.Parent.Controls.Add($script:activityWeb); $script:activityWeb.BringToFront() }
        else { Set-BrowserHtml $script:activityWeb (Get-ResultHtml $title $text $tone $verdict) }
        $script:activityWeb.Visible=$true; $activity.Visible=$false; $script:activityFriendly=$true; $script:activityToggle.Text='Show text output'
    }catch{ Show-ActivityText }
}
function Set-ActivityResult([string]$title,[string]$text,[string]$htmlPath,[string]$verdict,[string]$tone,$spec){
    $script:activityResult=$(if($spec -and @(Get-SpecValue $spec 'Actions' @()).Count){ @{Title=$title;Text=$text;Html=$htmlPath;Verdict=$verdict;Tone=$tone;Spec=$spec} }else{ $null })
    $script:activityActBtn.Visible=($null -ne $script:activityResult)
}
function Open-ActivityResult {
    $r=$script:activityResult; if(-not $r){ return }
    Show-ResultViewer $r.Title $r.Text $r.Html $r.Verdict $r.Tone $r.Spec
}
function Get-PageRecord($tab){ $script:pages | Where-Object { $_.Tab -eq $tab } | Select-Object -First 1 }
# A page is reachable when its sidebar entry is showing (advanced pages only in advanced mode).
function Test-PageReachable($tab){
    $p=Get-PageRecord $tab
    if(-not $p){ return $false }
    -not ($p.Advanced -and -not $script:showAdvanced)
}
# Where a task was started from: the current page, unless that is Activity itself (then keep the earlier origin).
function Get-TaskOrigin {
    $cur=$tabs.SelectedTab
    if($cur -and $cur -ne $activityTab){ return $cur }
    if($script:activityOrigin){ return $script:activityOrigin }
    $homeTab
}
function Set-ActivityOrigin($tab){
    if(-not $tab -or $tab -eq $activityTab){ $tab=$homeTab }
    $script:activityOrigin=$tab
    $p=Get-PageRecord $tab
    $script:activityBackBtn.Text="Back to $(if($p){$p.NavText}else{'Home'})"
}
function Go-ActivityOrigin {
    $t=$script:activityOrigin
    $tabs.SelectedTab=$(if($t -and (Test-PageReachable $t)){ $t }else{ $homeTab })
}
function Toggle-ActivityView { if($script:activityFriendly){ Show-ActivityText } elseif($script:activityWeb){ $script:activityWeb.Visible=$true; $activity.Visible=$false; $script:activityFriendly=$true; $script:activityToggle.Text='Show text output' } }
# Settings: external drive, appearance, maintenance.
$settingsTab=Tab-New 'Settings' 'Settings' 'External drive, appearance and app maintenance' 0xE713 'Settings'
$settingsFlow=New-Object Windows.Forms.FlowLayoutPanel; $settingsFlow.Dock='Fill'; $settingsFlow.FlowDirection='TopDown'; $settingsFlow.WrapContents=$false; $settingsFlow.AutoScroll=$true; $settingsFlow.Padding=New-Object Windows.Forms.Padding(0,4,0,0)
function New-SettingsCard([string]$title,[string]$sub,[int]$height){ $c=New-Card $title $sub; $c.Dock='None'; $c.Size=New-Object Drawing.Size(820,$height); $c.Margin=New-Object Windows.Forms.Padding(0,0,0,14); $settingsFlow.Controls.Add($c); $c }
$extCard=New-SettingsCard 'External drive' 'Only the registered drive is ever used for archives. Any other device on the same letter is treated as offline.' 215
$extInfo=New-Object Windows.Forms.Label; $extInfo.Dock='Top'; $extInfo.Height=48; $extInfo.Font=New-Object Drawing.Font('Segoe UI',10)
$extButtons=Panel-Flow; $extButtons.Dock='Top'; $extButtons.Padding=New-Object Windows.Forms.Padding(0)
[void](Primary (Add-ActionCard $extButtons 'Register connected drive' { Register-ExternalDrive } $false))
[void](Add-ActionCard $extButtons 'Open archive folder' { Open-Local (Get-PccSettings).ArchiveRoot } $false)
$extCard.Tag.Body.Controls.Add($extButtons); $extCard.Tag.Body.Controls.Add($extInfo)
$advCard=New-SettingsCard 'Advanced pages' 'History, Developer, Dev tools, System and Activity are for power users. They stay hidden until you switch them on.' 130
$script:advCheck=New-Object Windows.Forms.CheckBox; $script:advCheck.Text='Show advanced pages in the sidebar'; $script:advCheck.AutoSize=$true; $script:advCheck.Dock='Top'; $script:advCheck.Padding=New-Object Windows.Forms.Padding(2,6,0,0)
$script:advCheck.Add_Click({ try{ Set-AdvancedMode $script:advCheck.Checked }catch{ Alert $_.Exception.Message } })
$advCard.Tag.Body.Controls.Add($script:advCheck)
$lookCard=New-SettingsCard 'Appearance' 'Choose a light or dark look. Saved for next time.' 130
$lookButtons=Panel-Flow; $lookButtons.Dock='Top'; $lookButtons.Padding=New-Object Windows.Forms.Padding(0)
$lightBtn=Btn $lookButtons 'Light' { Switch-Theme 'Light' } $false; $darkBtn=Btn $lookButtons 'Dark' { Switch-Theme 'Dark' } $false
$lookCard.Tag.Body.Controls.Add($lookButtons)
$maintCard=New-SettingsCard 'Maintenance' 'Shortcuts, old storage checks, history import and a self-test of this application.' 300
$maintButtons=Panel-Flow; $maintButtons.Dock='Top'; $maintButtons.Padding=New-Object Windows.Forms.Padding(0)
[void](Add-ActionCard $maintButtons 'Create desktop shortcut' { New-Shortcut } $false)
[void](Add-ActionCard $maintButtons 'Import old D: history' { Start-Task 'Import previous history' ('& '+(Quote-PS (Join-Path $PSScriptRoot 'Import-History.ps1'))) $null '' $false $true })
[void](Add-ActionCard $maintButtons 'Run self-test' { Start-SelfTest })
[void](Add-ActionCard $maintButtons 'Open logs' { Open-Local (Join-Path $root 'Logs') } $false)
[void](Add-ActionCard $maintButtons 'Open configuration' { Open-Local (Join-Path $root 'Configuration') } $false)
[void](Add-ActionCard $maintButtons 'Tidy old storage checks' { Tidy-OldAudits })
[void](Add-ActionCard $maintButtons 'Run setup again' { Show-SetupWizard $false })
[void](Add-ActionCard $maintButtons 'Copy AI instructions' { Copy-AiInstructions })
[void](Add-ActionCard $maintButtons 'Copy environment brief for AI' { Copy-AiEnvironmentBrief } $false)
$maintCard.Tag.Body.Controls.Add($maintButtons)
$schedCard=New-SettingsCard 'Automatic storage check' 'A read-only storage check on a schedule (quick: C: only, or full: all connected drives), using Windows Task Scheduler. No background service.' 215
$script:scheduleInfo=New-Object Windows.Forms.Label; $script:scheduleInfo.Dock='Top'; $script:scheduleInfo.Height=52; $script:scheduleInfo.Font=New-Object Drawing.Font('Segoe UI',10)
$schedButtons=Panel-Flow; $schedButtons.Dock='Top'; $schedButtons.Padding=New-Object Windows.Forms.Padding(0)
[void](Primary (Add-ActionCard $schedButtons 'Set up...' { Enable-AutoCheck } $false))
$script:scheduleOff=Add-ActionCard $schedButtons 'Turn off' { Disable-AutoCheck } $false
[void](Add-ActionCard $schedButtons 'Run check now' { Start-AutoCheckNow })
$schedCard.Tag.Body.Controls.Add($schedButtons); $schedCard.Tag.Body.Controls.Add($script:scheduleInfo)
$aboutCard=New-SettingsCard 'About' '' 150
$aboutText=New-Object Windows.Forms.Label; $aboutText.Dock='Fill'; $aboutText.Name='muted'
$aboutText.Text="PC Control Center $appVersion. Runs locally: no service, no network listener, and nothing is ever deleted without your confirmation.`r`nApplication: $PSScriptRoot`r`nData: $root (Logs, Archives, Configuration)`r`nThe previous version 1.2.0 remains available in PC-Control-Center-v1.2.0."
$aboutCard.Tag.Body.Controls.Add($aboutText)
$settingsTab.Controls.Add($settingsFlow)
# Keep the newest 10 storage checks, the first (baseline) and any you named; remove the rest after confirmation.
# Automatic retention: only the newest 10 of each kind of log or report are kept (Engine\Retention.ps1).
function Invoke-AutoTidy([bool]$announce=$false){
    try{
        Read-AuditNames
        $r=Invoke-LogRetention $root 10 @($script:auditNames.Keys)
        if($announce -and $r.Removed -gt 0){ Set-Status "Tidied $($r.Removed) old log(s) and report(s). The newest 10 of each kind are kept." }
    }catch{}
}
function Tidy-OldAudits {
    Require-Drive
    $auditRoot=Join-Path $root 'Logs\Audits'
    Read-AuditNames
    $plan=@(Get-AuditPrunePlan $auditRoot 10 @($script:auditNames.Keys))
    if(-not $plan.Count){ Alert "Nothing to tidy.`r`n`r`nYour 10 newest storage checks, the very first one and any you gave a name are always kept."; return }
    $bytes=[long]0; foreach($p in $plan){ $bytes+=[long]$p.Bytes }
    if(-not (Ask "Remove $($plan.Count) old storage check(s) and free about $(Format-Size $bytes)?`r`n`r`nKept: your 10 newest checks, the very first one and any you gave a name. Only the stored scan results are removed; no files on your PC are touched.")){ return }
    $r=Remove-AuditRuns $plan $auditRoot
    Refresh-All
    Alert "Removed $($r.Removed) old storage check(s), freed about $(Format-Size $r.Bytes)."
}
# ---- Automatic storage check (Windows Task Scheduler) -------------------------
function Refresh-ScheduleInfo {
    $i=Get-ScheduleInfo
    $last=Get-LastScheduledResult
    $lines=@()
    if($i.Registered){ $lines+="Automatic $(if($i.Full){'full'}else{'quick'}) check: $($i.Summary).$(if($i.NextRun){' Next run: '+$i.NextRun.ToString('ddd d MMM, HH:mm')+'.'})" } else { $lines+='Automatic check: off. Nothing runs in the background.' }
    if($last){ $lines+="Last automatic check: $(Format-Ago ([datetime]$last.Finished)) - $($last.Outcome). $($last.Message)" }
    $lines+="Warns when a drive has under $((Get-PccSettings).AlertFreePercent)% or $((Get-PccSettings).AlertFreeGB) GB free."
    $script:scheduleInfo.Text=$lines -join "`r`n"
    $script:scheduleOff.Enabled=$i.Registered
}
function Show-ScheduleDialog {
    $d=New-Object Windows.Forms.Form; $d.Text='Automatic storage check'; $d.Size=New-Object Drawing.Size(430,320); $d.StartPosition='CenterParent'; $d.Font=$font; $d.FormBorderStyle='FixedDialog'; $d.MaximizeBox=$false; $d.MinimizeBox=$false
    $l1=New-Object Windows.Forms.Label; $l1.Text='How often'; $l1.Location=New-Object Drawing.Point(20,24); $l1.AutoSize=$true
    $freq=New-Object PCC.UiCombo; $freq.DropDownStyle='DropDownList'; [void]$freq.Items.AddRange(@('Weekly','Daily')); $freq.SelectedIndex=0; $freq.Location=New-Object Drawing.Point(140,20); $freq.Width=240
    $l2=New-Object Windows.Forms.Label; $l2.Text='Day'; $l2.Location=New-Object Drawing.Point(20,64); $l2.AutoSize=$true
    $day=New-Object PCC.UiCombo; $day.DropDownStyle='DropDownList'; [void]$day.Items.AddRange(@('Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday')); $day.SelectedIndex=0; $day.Location=New-Object Drawing.Point(140,60); $day.Width=240
    $l3=New-Object Windows.Forms.Label; $l3.Text='Time (HH:MM)'; $l3.Location=New-Object Drawing.Point(20,104); $l3.AutoSize=$true
    $time=New-Object PCC.UiTextBox; $time.Text='12:30'; $time.Location=New-Object Drawing.Point(140,100); $time.Width=80
    $l4=New-Object Windows.Forms.Label; $l4.Text='How thorough'; $l4.Location=New-Object Drawing.Point(20,144); $l4.AutoSize=$true
    $scope=New-Object PCC.UiCombo; $scope.DropDownStyle='DropDownList'; [void]$scope.Items.AddRange(@('Quick (C: only, about a minute)','Full (all connected drives, slower)')); $scope.SelectedIndex=0; $scope.Location=New-Object Drawing.Point(140,140); $scope.Width=240
    $freq.Add_SelectedIndexChanged({ $day.Enabled=($freq.SelectedItem -eq 'Weekly') })
    $note=New-Object Windows.Forms.Label; $note.Text="Runs only while you are signed in. The check is read-only. It keeps your newest checks and warns you if space is low. A full check also reads the external drive when it is connected, and can take a long time on a slow disk."; $note.Location=New-Object Drawing.Point(20,184); $note.Size=New-Object Drawing.Size(380,40)
    $ok=New-Object Windows.Forms.Button; $ok.Text='Turn on'; $ok.DialogResult='OK'; $ok.Location=New-Object Drawing.Point(200,236); $ok.Size=New-Object Drawing.Size(90,32)
    $cancel=New-Object Windows.Forms.Button; $cancel.Text='Cancel'; $cancel.DialogResult='Cancel'; $cancel.Location=New-Object Drawing.Point(300,236); $cancel.Size=New-Object Drawing.Size(90,32)
    $d.AcceptButton=$ok; $d.CancelButton=$cancel
    $d.Controls.AddRange(@($l1,$freq,$l2,$day,$l3,$time,$l4,$scope,$note,$ok,$cancel))
    try{ if((Show-Styled $d) -ne 'OK'){ return $null }; @{ Frequency=[string]$freq.SelectedItem; Day=[string]$day.SelectedItem; Time=$time.Text.Trim(); Full=($scope.SelectedIndex -eq 1) } } finally { $d.Dispose() }
}
function Enable-AutoCheck {
    $spec=Show-ScheduleDialog
    if(-not $spec){ return }
    $err=Test-ScheduleSpec $spec.Frequency $spec.Day $spec.Time
    if($err){ Alert $err; return }
    Register-StorageSchedule -Frequency $spec.Frequency -Day $spec.Day -Time $spec.Time -ScriptPath (Join-Path $engine 'Run-Scheduled.ps1') -Full:([bool]$spec.Full)
    Refresh-ScheduleInfo
    Alert "Automatic $(if($spec.Full){'full'}else{'quick'}) storage check is on ($($spec.Frequency)$(if($spec.Frequency -eq 'Weekly'){', '+$spec.Day}) at $($spec.Time)). You can turn it off here at any time."
}
function Disable-AutoCheck {
    if(-not (Ask 'Turn off the automatic storage check? This removes its Windows scheduled task. Your stored checks stay.')){ return }
    Unregister-StorageSchedule
    Refresh-ScheduleInfo
    Alert 'Automatic storage check is off.'
}
function Start-AutoCheckNow {
    Start-Task 'Automatic check (test run)' ('& '+(Quote-PS (Join-Path $engine 'Run-Scheduled.ps1'))+' -NoNotify') { param($f) Refresh-ScheduleInfo; Refresh-All } '' $true
}
# ---- First-run setup wizard -----------------------------------------------------
function Show-SetupWizard([bool]$firstRun=$true) {
    $s=Get-PccSettings
    $d=New-Object Windows.Forms.Form; $d.Text='Welcome to PC Control Center'; $d.Size=New-Object Drawing.Size(640,620); $d.StartPosition='CenterParent'; $d.Font=$font; $d.FormBorderStyle='FixedDialog'; $d.MaximizeBox=$false; $d.MinimizeBox=$false
    $y=14
    $addLabel={ param([string]$text,[bool]$bold,[int]$h) $l=New-Object Windows.Forms.Label; $l.Text=$text; $l.Location=New-Object Drawing.Point(20,$script:wy); $l.Size=New-Object Drawing.Size(584,$h); if($bold){ $l.Font=New-Object Drawing.Font('Segoe UI',10,[Drawing.FontStyle]::Bold) }; $d.Controls.Add($l); $script:wy+=$h+4 }
    $script:wy=$y
    & $addLabel 'A few quick choices. You can change all of them later in Settings. Nothing is installed, and nothing runs in the background unless you tick it.' $false 44
    & $addLabel '1. Where do you keep development projects?' $true 22
    $dev=New-Object PCC.UiTextBox; $dev.Text=[string]$s.DevRoot; $dev.Location=New-Object Drawing.Point(20,$script:wy); $dev.Width=440
    $browse=New-Object Windows.Forms.Button; $browse.Text='Browse...'; $browse.Location=New-Object Drawing.Point(470,($script:wy-2)); $browse.Size=New-Object Drawing.Size(90,28)
    $browse.Add_Click({ $fb=New-Object Windows.Forms.FolderBrowserDialog; if($fb.ShowDialog($d) -eq "OK"){ $dev.Text=$fb.SelectedPath } }.GetNewClosure())
    $d.Controls.AddRange(@($dev,$browse)); $script:wy+=34
    & $addLabel 'Not a developer? Leave it as it is: the folder is only used if it exists. Project, cache and package reports are based on it.' $false 40
    & $addLabel '2. Do you use an external drive for archives?' $true 22
    $letters=@(Get-ExternalCandidateLetters)
    $ext=New-Object PCC.UiCombo; $ext.DropDownStyle='DropDownList'; [void]$ext.Items.Add('No external drive (or later)'); foreach($l in $letters){ [void]$ext.Items.Add("${l}:") }; $ext.SelectedIndex=0; $ext.Location=New-Object Drawing.Point(20,$script:wy); $ext.Width=240
    if($letters -contains [string]$s.ExternalDrive.Letter){ $ext.SelectedItem="$($s.ExternalDrive.Letter):" }
    $d.Controls.Add($ext); $script:wy+=34
    & $addLabel 'The drive is used only after you register it (Settings), and only that exact device. Without one, the app works normally.' $false 40
    & $addLabel '3. Look' $true 22
    $theme=New-Object PCC.UiCombo; $theme.DropDownStyle='DropDownList'; [void]$theme.Items.AddRange(@('Light','Dark')); $theme.SelectedItem=$(if([string]$s.Theme -eq 'Dark'){'Dark'}else{'Light'}); $theme.Location=New-Object Drawing.Point(20,$script:wy); $theme.Width=140
    $d.Controls.Add($theme); $script:wy+=36
    $adv=New-Object Windows.Forms.CheckBox; $adv.Text='Show advanced pages (developer tools, history, system). Most people leave this off.'; $adv.Checked=[bool]$s.ShowAdvanced; $adv.Location=New-Object Drawing.Point(20,$script:wy); $adv.Size=New-Object Drawing.Size(584,24)
    $d.Controls.Add($adv); $script:wy+=36
    & $addLabel '4. Optional extras' $true 22
    $first=New-Object Windows.Forms.CheckBox; $first.Text='Run a first storage check now (read-only, about a minute)'; $first.Checked=$true; $first.Location=New-Object Drawing.Point(20,$script:wy); $first.Size=New-Object Drawing.Size(584,24); $d.Controls.Add($first); $script:wy+=28
    $auto=New-Object Windows.Forms.CheckBox; $auto.Text='Check my storage automatically every Monday at 12:30 and warn me when space is low'; $auto.Checked=$false; $auto.Location=New-Object Drawing.Point(20,$script:wy); $auto.Size=New-Object Drawing.Size(584,24); $d.Controls.Add($auto); $script:wy+=40
    $ok=New-Object Windows.Forms.Button; $ok.Text='Finish'; $ok.Location=New-Object Drawing.Point(410,$script:wy); $ok.Size=New-Object Drawing.Size(90,34)
    $skip=New-Object Windows.Forms.Button; $skip.Text=$(if($firstRun){'Skip for now'}else{'Cancel'}); $skip.DialogResult='Cancel'; $skip.Location=New-Object Drawing.Point(510,$script:wy); $skip.Size=New-Object Drawing.Size(100,34)
    $ok.Add_Click({
        $err=Test-DevRootValid $dev.Text.Trim()
        if($err){ Alert $err; return }
        $d.DialogResult='OK'; $d.Close()
    }.GetNewClosure())
    $d.AcceptButton=$ok; $d.CancelButton=$skip; $d.Controls.AddRange(@($ok,$skip))
    $d.ClientSize=New-Object Drawing.Size(624,($script:wy+54))
    $shotTimer=$null
    if($env:PCC_SMOKE_WIZARD_SHOT){
        # Test hook: capture the dialog, then close it (used by Tests\Smoke-Dashboard.ps1).
        $shotTimer=New-Object Windows.Forms.Timer; $shotTimer.Interval=700
        $shotTimer.Add_Tick({ $shotTimer.Stop(); try{ $bmp=New-Object Drawing.Bitmap $d.Width,$d.Height; $d.DrawToBitmap($bmp,(New-Object Drawing.Rectangle(0,0,$d.Width,$d.Height))); $bmp.Save($env:PCC_SMOKE_WIZARD_SHOT,[Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose() }catch{}; $d.DialogResult='Cancel'; $d.Close() }.GetNewClosure())
        $shotTimer.Start()
    }
    try{
        $res=(Show-Styled $d)
        if($res -ne 'OK'){
            if($firstRun){ $s.FirstRunDone=$true; Save-PccSettings $s }   # skipping is a choice: do not ask again
            return
        }
        $letter=if($ext.SelectedIndex -gt 0){ ([string]$ext.SelectedItem).Substring(0,1) } else { '' }
        $new=Get-SetupSettings $s $dev.Text.Trim() $letter ([string]$theme.SelectedItem) $adv.Checked
        Save-PccSettings $new
        New-Item -ItemType Directory -Path $new.ActiveProjectRoots[0] -Force -ErrorAction SilentlyContinue | Out-Null
        if([string]$theme.SelectedItem -ne $script:ThemeName){ Switch-Theme ([string]$theme.SelectedItem) }
        Set-AdvancedMode $adv.Checked
        if($auto.Checked){ try{ Register-StorageSchedule -Frequency 'Weekly' -Day 'Monday' -Time '12:30' -ScriptPath (Join-Path $engine 'Run-Scheduled.ps1') }catch{ Alert "The automatic check could not be set up: $($_.Exception.Message)`r`nYou can try again in Settings." } }
        Refresh-All
        if($letter -and -not $new.ExternalDrive.VolumeGuid){ Alert "To use ${letter}: for archives, open Settings and click 'Register connected drive' while it is plugged in." }
        if($first.Checked){ Run-Audit $true }
    } finally { $d.Dispose() }
}
function Start-SelfTest {
    $runner=Join-Path $PSScriptRoot 'Tests\Run-Tests.ps1'
    if(-not (Test-Path -LiteralPath $runner)){throw 'Tests are not included in this installation.'}
    Start-Task 'Self-test (automated tests, temporary folders only)' ('& '+(Quote-PS $runner)+'; if($LASTEXITCODE -ne 0){throw "Some tests failed."}') $null '' $false $true
}
function Switch-Theme([string]$name=''){
    if(-not $name){ $name=if($script:ThemeName -eq 'Dark'){'Light'}else{'Dark'} }
    Set-UiTheme $name
    $script:bg=$script:T.Bg; $script:ink=$script:T.Ink; $script:blue=$script:T.Accent
    try{ $s=Get-PccSettings; $s.Theme=$name; Save-PccSettings $s }catch{ Set-Status "Theme not saved: $($_.Exception.Message)" 'warn' }
    Apply-AppTheme
    Refresh-Home
    if($script:helpCurrent){ Show-HelpSection $script:helpCurrent }
}
# Theme everything, then restore roles that Apply-Theme cannot infer.
function Apply-AppTheme {
    $form.SuspendLayout()
    try {
        Apply-Theme $form
        try{ foreach($i in $script:scriptItems){ $i.Button.Invalidate() } }catch{}
        Set-TitleBarTheme $form
        foreach($b in $actionTiles.Controls){ $ic=if($b.Name -eq 'primary'){$script:T.AccentInk}else{$script:T.Accent}; $old=$b.Image; $b.Image=New-GlyphBitmap ([int]$b.Tag.Icon) $ic 22; if($old){$old.Dispose()} }
        $old=$brandIcon.Image; $brandIcon.Image=New-GlyphBitmap 0xE7F4 $script:T.SidebarAccent 28; if($old){$old.Dispose()}
        Set-AdvancedMode $script:showAdvanced $false
        $themeButton.Text=if($script:ThemeName -eq 'Dark'){'  Light mode'}else{'  Dark mode'}
        $old=$themeButton.Image; $themeButton.Image=New-GlyphBitmap $(if($script:ThemeName -eq 'Dark'){0xE706}else{0xE708}) $script:T.SidebarInk 18; if($old){$old.Dispose()}
        Set-ButtonRole $lightBtn $(if($script:ThemeName -eq 'Light'){'primary'}else{'secondary'}); Set-ButtonRole $darkBtn $(if($script:ThemeName -eq 'Dark'){'primary'}else{'secondary'})
        $pageHeader.BackColor=$script:T.Bg; $bottomBar.BackColor=$script:T.Surface
        Update-Nav
        Update-BtnIcons
        Invalidate-Charts
    } finally { $form.ResumeLayout() }
}
function Invalidate-Charts { foreach($c in @($donutChart,$lineChart,$barsChart,$projChart,$cleanChart)){ $c.Invalidate() } }
# Actions and report loading. All long-running operations use the worker above.
function Run-Audit([bool]$localOnly=$false) {
    $cmd='& '+(Quote-PS (Join-Path $engine 'Audit-PC.ps1'))
    if($localOnly){$cmd+=' -LocalOnly'}
    Start-Task $(if($localOnly){'Storage audit (C: only)'}else{'Storage audit'}) $cmd { param($f) try{ Open-Latest }catch{} } 'The cancelled audit is kept as Incomplete and is never used as a baseline or comparison.' $true
}
function Get-AuditRuns {
    $path=Join-Path $root 'Logs\Audits'
    if(Test-Path -LiteralPath $path){Get-ChildItem -LiteralPath $path -Directory -Filter 'Audit-*' | Sort-Object Name -Descending}
}
function Test-CompletedAudit($report) { Test-AuditRunComplete $report.FullName }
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
    if(-not $latest){throw 'Run a storage check first (click Check storage now).'}
    Show-HtmlReport 'Storage check report' (Join-Path $latest.FullName 'Report.html')
}
function Select-Comparison([bool]$baseline) {
    if($script:reports.Count -lt 2){throw 'You need at least two storage checks to compare. Run another check first.'}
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
    if($compareTo.SelectedIndex -lt 0){throw 'Pick a storage check under "Later check" first.'}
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
    $script:status.Text='Name saved. The storage check files themselves are unchanged.'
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
    $historyInfo.Text="$($script:reports.Count) finished storage check(s) of $($rows.Count) total. Unfinished checks are left out of comparisons."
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
    if($compareFrom.SelectedIndex -lt 0 -or $compareTo.SelectedIndex -lt 0){throw 'Pick two storage checks to compare.'}
    if($compareFrom.SelectedIndex -eq $compareTo.SelectedIndex){throw 'Pick two different storage checks.'}
    $a=$script:reports[$compareFrom.SelectedIndex]; $b=$script:reports[$compareTo.SelectedIndex]
    if(-not (Test-CompletedAudit $a) -or -not (Test-CompletedAudit $b)){throw 'One of the selected storage checks did not finish.'}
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
    $isBrowse=($view -eq 'Browse folders')
    $browseUp.Visible=$isBrowse; $browseOpen.Visible=$isBrowse; $browseCrumb.Visible=$isBrowse
    if($isBrowse){ Show-Browse; return }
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
# Installed programs. The registry list is what most people mean by "apps"; the
# Windows built-in packages (GUID names, frameworks, system apps) are hidden
# unless asked for. The list is read once and re-filtered from memory.
$script:appCache=$null; $script:appsDirty=$true
function Test-BuiltInApp($a){
    if([string]$a.Type -ne 'Appx-current-user'){ return $false }
    $n=[string]$a.Name; $loc=[string]$a.Location
    ($n -match '^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$') -or ($n -match '^[0-9a-zA-Z]{20,}$') -or ($n -match '^(Microsoft\.(Windows|Win32|UI|NET|VCLibs|Services|WindowsAppRuntime|DesktopAppInstaller|SecHealth|AAD|AccountsControl|AsyncTextService|BioEnrollment|CredDialogHost|ECApp|LockApp|Edge|Paint|MicrosoftEdge|Xbox|GamingApp|People|StorePurchaseApp|WidgetsPlatformRuntime)|Windows\.|MicrosoftWindows\.|NcsiUwp|MicrosoftCorporationII\.Windows|c5e2524a|E2A4F912|F46D4000)') -or ($loc -like 'C:\Windows\*')
}
function Show-Apps {
    if($null -eq $script:appCache){ return }
    $term=$appFilter.Text.Trim(); $all=@($script:appCache)
    $rows=@(foreach($a in $all){
        if(-not $appSystem.Checked -and (Test-BuiltInApp $a)){ continue }
        if($term -and ([string]$a.Name).IndexOf($term,[StringComparison]::OrdinalIgnoreCase) -lt 0){ continue }
        $used=''
        if($script:depRows){ $pn=@(Get-AppUserNames (Get-AppUsers $script:depRows ([string]$a.Name) ([string]$a.Location))); if($pn.Count){ $used="$($pn.Count) project(s)" } }
        [pscustomobject]@{Name=$a.Name;Version=$a.Version;Location=$a.Location;Type=$(if([string]$a.Type -eq 'Registry'){'Program'}else{'Store app'});UsedBy=$used}
    })
    Fill-Grid $softwareGrid $rows @('Name','Version','Location','Type','UsedBy') 1000
    $appInfo.Text="$($rows.Count) shown of $($all.Count) found"
}
function Refresh-Apps {
    $script:appCache=@(Get-AppSnapshot | Sort-Object Name); $script:appsDirty=$false
    try{ Load-DepCache }catch{ }
    Show-Apps
}
function Package-Search {
    $q=$package.Text.Trim()
    if($q -notmatch '^[\w .+-]{2,60}$'){ throw 'Type part of an app name (2 to 60 letters or numbers), for example: firefox' }
    Start-Task "Search apps: $q" ('. '+(Quote-PS (Join-Path $engine 'Winget.ps1'))+'; & winget.exe search '+(Quote-PS $q)+' --source winget --disable-interactivity; if($LASTEXITCODE -ne 0){throw (Get-WingetFailText $LASTEXITCODE "Search")}') $null '' $false $true
}
function Refresh-Cleanup {
    $latest=Get-CompletedAudits | Select-Object -First 1
    $rows=@();if($latest){$rows=@(Read-CsvSafe (Join-Path $latest.FullName 'CleanupCandidates.csv'))}
    if(-not (Test-ExternalDrive)){$rows=@($rows | Where-Object {$_.Path -notmatch ('^'+[regex]::Escape((Get-PccSettings).ExternalDrive.Letter)+':\\')})}
    Fill-Grid $cleanupGrid $rows @('Path','Kind','GiB') 1000
    $total=[long]0; foreach($r in $rows){ $total+=[long]$r.Bytes }
    $script:cleanupBytes=$total; $script:cleanupCount=$rows.Count
    if($rows.Count){ Set-Kpi $kpiClean (Format-Size $total) "$($rows.Count) dependency folder(s) that can be rebuilt" 'good' }
    else{ Set-Kpi $kpiClean '0 GB' $(if($latest){'Nothing to clean in the latest storage check'}else{'Run a storage check first'}) '' }
    $items=@(foreach($r in @($rows | Sort-Object {[long]$_.Bytes} -Descending | Select-Object -First 5)){ @{Label=(Get-ShortPath $r.Path);Value=[double]$r.Bytes;Display=(Format-Size ([long]$r.Bytes))} })
    Set-ChartData $cleanChart @{Items=$items;Empty='No rebuildable dependency folders found in the latest storage check.'}
}
# ---- Formatting helpers for people, not engineers --------------------------
function Format-Size([long]$b){
    if($b -ge 100GB){'{0:N0} GB' -f ($b/1GB)}elseif($b -ge 1GB){'{0:N1} GB' -f ($b/1GB)}elseif($b -ge 1MB){'{0:N0} MB' -f ($b/1MB)}elseif($b -gt 0){'{0:N0} KB' -f [Math]::Max(1,$b/1KB)}else{'0 GB'}
}
function Get-ShortPath([string]$p){ if($p.Length -le 46){$p}else{ $parts=$p.Split('\'); if($parts.Count -gt 3){ $parts[0]+'\...\'+$parts[-2]+'\'+$parts[-1] }else{$p} } }
function Format-Ago([datetime]$t){
    $d=(Get-Date)-$t
    if($d.TotalMinutes -lt 1){'just now'}elseif($d.TotalMinutes -lt 60){"$([int]$d.TotalMinutes) min ago"}elseif($d.TotalHours -lt 24){"$([int]$d.TotalHours) h ago"}elseif($d.TotalDays -lt 2){'yesterday'}else{"$([int]$d.TotalDays) days ago"}
}
function Get-AuditTime($report){
    if($report.Name -match '^Audit-(\d{8}-\d{6})-'){ try{ return [datetime]::ParseExact($Matches[1],'yyyyMMdd-HHmmss',[Globalization.CultureInfo]::InvariantCulture) }catch{} }
    $report.CreationTime
}
# Top-level folders of C: from the latest audit, cached per audit (the CSV is ~8 MB).
$script:topFolderCache=@{Audit='';Items=@();Total=[long]0}
function Get-TopFolders {
    $latest=$script:reports | Select-Object -First 1
    if(-not $latest){ return $script:topFolderCache }
    if($script:topFolderCache.Audit -ne $latest.Name){
        # Same fast index the Storage page browses (parsed once per storage check).
        $idx=Get-FolderIndexFor $latest.FullName
        $rows=New-Object 'System.Collections.Generic.List[object]'; $total=[long]0
        if($idx.Size.ContainsKey('c:\')){ $total=[long]$idx.Size['c:\'] }
        if($idx.Children.ContainsKey('c:\')){ foreach($k in $idx.Children['c:\'].ToArray()){ $rows.Add([pscustomobject]@{Path=$k.Path;Bytes=[long]$k.Bytes}) } }
        $script:topFolderCache=@{Audit=$latest.Name;Items=$rows.ToArray();Total=$total;Time=(Get-AuditTime $latest)}
    }
    $script:topFolderCache
}
$script:attentionItems=New-Object 'System.Collections.Generic.List[object]'
function Add-Attention([string]$state,[string]$text,[string]$action='',[scriptblock]$go=$null){
    $script:attentionItems.Add(@{State=$state;Text=$text;Action=$action;Go=$go})
    $row=New-Object Windows.Forms.TableLayoutPanel; $row.ColumnCount=3; $row.Height=46; $row.Width=[Math]::Max(300,$attention.ClientSize.Width-24); $row.Margin=New-Object Windows.Forms.Padding(0,0,0,4)
    [void]$row.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute',26))); [void]$row.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent',100))); [void]$row.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute',96)))
    $dot=New-Object Windows.Forms.Label; $dot.Text=[string][char]0x25CF; $dot.Font=New-Object Drawing.Font('Segoe UI',12); $dot.Dock='Fill'; $dot.TextAlign='MiddleCenter'
    $dot.ForeColor=switch($state){'good'{$script:T.Good}'warn'{$script:T.Warn}'bad'{$script:T.Bad}default{$script:T.Accent}}
    $lbl=New-Object Windows.Forms.Label; $lbl.Text=$text; $lbl.Dock='Fill'; $lbl.TextAlign='MiddleLeft'; $lbl.ForeColor=$script:T.Ink; $lbl.Font=New-Object Drawing.Font('Segoe UI',9.75)
    $row.Controls.Add($dot,0,0); $row.Controls.Add($lbl,1,0)
    if($go){ $b=New-Object Windows.Forms.Button; $b.Text=$action; $b.Dock='Fill'; $b.Margin=New-Object Windows.Forms.Padding(4,7,0,7); Set-ButtonRole $b 'secondary'; $b.Tag=$go; $b.Add_Click({param($s,$e) try{ & $s.Tag }catch{ Alert $_.Exception.Message }}); $row.Controls.Add($b,2,0) }
    $row.BackColor=$script:T.Surface
    $attention.Controls.Add($row)
}
function Refresh-Home {
    $settings=Get-PccSettings; $ext=$settings.ExternalDrive; $online=Test-ExternalDrive
    $drives=@(Get-DriveSnapshot)
    # Drive donuts and KPIs.
    $donuts=New-Object 'System.Collections.Generic.List[object]'
    $c=$drives | Where-Object Drive -eq 'C' | Select-Object -First 1
    $cState='good'
    if($c){
        $frac=$c.UsedBytes/[double]$c.TotalBytes; $freeFrac=1.0-$frac
        # Low = under 10% or 25 GB free; getting low = under 20% or 60 GB (works for small and large disks).
        $state=if($c.FreeBytes -lt 25GB -or $freeFrac -lt 0.10){'bad'}elseif($c.FreeBytes -lt 60GB -or $freeFrac -lt 0.20){'warn'}else{'good'}
        $cState=$state
        $col=switch($state){'bad'{$script:T.Bad}'warn'{$script:T.Warn}default{$script:T.Accent}}
        $donuts.Add(@{Fraction=$frac;Center=('{0:P0}' -f $frac);Sub='used';Title='C:  Internal SSD';Detail="$(Format-Size $c.FreeBytes) free of $(Format-Size $c.TotalBytes)";Color=$col})
        $msg=switch($state){'bad'{'Very low: free up space before installing anything big'}'warn'{'Getting low: time for a clean-up'}default{"Healthy  -  $('{0:P0}' -f $frac) used"}}
        Set-Kpi $kpiFree (Format-Size $c.FreeBytes) $msg $state
    }
    $d=$drives | Where-Object Drive -eq $ext.Letter | Select-Object -First 1
    if($d){
        $frac=$d.UsedBytes/[double]$d.TotalBytes
        $donuts.Add(@{Fraction=$frac;Center=('{0:P0}' -f $frac);Sub='used';Title="$($ext.Letter):  $($ext.Label) (external)";Detail="$(Format-Size $d.FreeBytes) free of $(Format-Size $d.TotalBytes)";Color=$script:T.Series[1]})
        Set-Kpi $kpiExt 'Connected' "$(Format-Size $d.FreeBytes) free on $($ext.Label)" 'good'
        $sideDrive.Text="External drive: connected`r`n$(Format-Size $d.FreeBytes) free"
    } else {
        $where=''; if($ext.VolumeGuid){ $e2=Find-ExternalDrive; if($e2 -and $e2.Letter -ne $ext.Letter){ $where="Connected as $($e2.Letter): - assign $($ext.Letter): in Disk Management" } }
        $donuts.Add(@{Fraction=$null;Center='Offline';Sub='not connected';Title="$($ext.Letter):  $($ext.Label) (external)";Detail=$(if($where){$where}else{'Optional - everything else works without it'});Color=$null})
        Set-Kpi $kpiExt $(if($ext.VolumeGuid){'Offline'}else{'Not set up'}) $(if($where){$where}elseif($ext.VolumeGuid){'Optional - archives stay listed'}else{'Register it in Settings to archive projects'}) $(if($ext.VolumeGuid){''}else{'warn'})
        $sideDrive.Text="External drive: $(if($ext.VolumeGuid){'offline'}else{'not set up'})`r`nC: works on its own"
    }
    Set-ChartData $donutChart $donuts.ToArray()
    # Used-space history from completed storage checks (oldest -> newest).
    $series=@{}
    foreach($r in @($script:reports | Sort-Object Name)){
        try{ foreach($row in @(Read-SnapshotRows (Join-Path $r.FullName 'Drives.json') 'Drive')){
            if(-not $series.ContainsKey($row.Drive)){ $series[$row.Drive]=New-Object 'System.Collections.Generic.List[object]' }
            $series[$row.Drive].Add(@{X=(Get-AuditTime $r);Y=[double]$row.UsedBytes/1GB}) } }catch{}
    }
    $lines=@(foreach($k in @('C',$ext.Letter)){ if($series.ContainsKey($k)){ @{Name=$(if($k -eq 'C'){'C: internal'}else{"${k}: external"});Points=$series[$k].ToArray();Color=$(if($k -eq 'C'){$script:T.Series[0]}else{$script:T.Series[1]})} } })
    Set-ChartData $lineChart @{Series=$lines;Unit='GB used';Empty='Run a storage check to start tracking.'}
    # Top-level folders.
    $tf=Get-TopFolders
    $top=@($tf.Items | Sort-Object Bytes -Descending | Select-Object -First 7)
    $items=New-Object 'System.Collections.Generic.List[object]'
    foreach($f in $top){ $items.Add(@{Label=$f.Path;Value=[double]$f.Bytes;Display=(Format-Size $f.Bytes)}) }
    $note=''; if($tf.Audit){ $note="From the storage check $(Format-Ago $tf.Time). Sizes are file sizes; Windows hard links can make system folders look larger." }
    Set-ChartData $barsChart @{Items=$items.ToArray();Note=$note;Empty='Run a storage check to see what uses space.'}
    # Projects KPI.
    $proj=@($script:projectIndex.Values)
    $dirty=@($proj | Where-Object { (Get-Prop $_ 'GitChanged') -or (Get-Prop $_ 'GitUntracked') -or (Get-Prop $_ 'GitUnpushed') })
    $projBytes=[long]0; foreach($p in $proj){ $projBytes+=[long](Get-Prop $p 'TotalBytes') }
    if($proj.Count){ Set-Kpi $kpiProj "$($proj.Count)" $(if($dirty.Count){"$($dirty.Count) with unsaved Git work  -  $(Format-Size $projBytes)"}else{"All committed  -  $(Format-Size $projBytes)"}) $(if($dirty.Count){'warn'}else{'good'}) }
    else { Set-Kpi $kpiProj '-' 'Scan projects to see them here' '' }
    # Last check KPI.
    $latest=$script:reports | Select-Object -First 1
    $lastAge=$null
    if($latest){
        $t=Get-AuditTime $latest; $lastAge=(Get-Date)-$t
        $delta=''; $prev=@($script:reports | Select-Object -Skip 1 -First 1)
        if($prev.Count){ try{
            $a=@(Read-SnapshotRows (Join-Path $prev[0].FullName 'Drives.json') 'Drive') | Where-Object Drive -eq 'C'; $b=@(Read-SnapshotRows (Join-Path $latest.FullName 'Drives.json') 'Drive') | Where-Object Drive -eq 'C'
            if($a -and $b){ $diff=([long]$b.UsedBytes-[long]$a.UsedBytes); $delta="C: $(if($diff -ge 0){'+'}else{'-'})$(Format-Size ([Math]::Abs($diff))) since the check before" } }catch{} }
        Set-Kpi $kpiCheck (Format-Ago $t) $(if($delta){$delta}else{'First storage check'}) $(if($lastAge.TotalDays -gt 7){'warn'}else{''})
    } else { Set-Kpi $kpiCheck 'Never' 'Click Check storage now' 'warn' }
    # Needs attention.
    $attention.SuspendLayout()
    try{
        $script:attentionItems.Clear()
        foreach($ctl in @($attention.Controls)){ $ctl.Dispose() }
        $attention.Controls.Clear()
        $n=0
        if($c -and $cState -ne 'good'){ Add-Attention $cState "Only $(Format-Size $c.FreeBytes) free on your main drive (C:)." 'Free up' { $tabs.SelectedTab=$cleanupTab }; $n++ }
        if(-not $latest){ Add-Attention 'warn' 'No storage check yet. Run one to start tracking changes.' 'Check now' { Run-Audit $true }; $n++ }
        elseif($lastAge.TotalDays -gt 7){ Add-Attention 'warn' "Last storage check was $(Format-Ago (Get-AuditTime $latest))." 'Check now' { Run-Audit $true }; $n++ }
        if(-not $ext.VolumeGuid){ Add-Attention 'warn' 'External drive not set up. Register it to archive projects safely.' 'Settings' { $tabs.SelectedTab=$settingsTab }; $n++ }
        $schedLast=Get-LastScheduledResult
        if($schedLast -and ([datetime]$schedLast.Finished) -gt (Get-Date).AddDays(-14)){
            if([string]$schedLast.Outcome -ne 'Succeeded'){ Add-Attention 'warn' 'The last automatic storage check did not finish.' 'Settings' { $tabs.SelectedTab=$settingsTab }; $n++ }
            elseif(@($schedLast.Alerts).Count){ Add-Attention 'warn' ([string]@($schedLast.Alerts)[0]+' (automatic check)') 'Free up' { $tabs.SelectedTab=$cleanupTab }; $n++ }
        }
        try{
            Load-DepCache; Load-EnvCache
            if($script:depRows){
                $badDeps=@($script:depRows | Where-Object { $_.Status -eq 'Broken' -or $_.Status -eq 'Missing' })
                if($badDeps.Count){
                    $ex=@($badDeps | Select-Object -First 2 | ForEach-Object { "$($_.Project): $($_.Needs)" }) -join '; '
                    Add-Attention 'bad' "$($badDeps.Count) project dependency problem(s) ($ex)." 'Review' { $tabs.SelectedTab=$devToolsTab; Set-DependencyGrid $script:depRows }; $n++
                }
                $globalUse=@($script:depRows | Where-Object { [string]$_.Needs -like '*global install*' } | ForEach-Object { $_.Project } | Select-Object -Unique)
                if($globalUse.Count){ Add-Attention 'info' "$($globalUse.Count) project(s) depend on a global Python ($((@($globalUse | Select-Object -First 2)) -join ', '))." 'Review' { $tabs.SelectedTab=$devToolsTab; Set-DependencyGrid $script:depRows }; $n++ }
                if($script:depTime -and ((Get-Date)-$script:depTime).TotalDays -gt 14){ Add-Attention 'info' "Project dependencies were last checked $(Format-Ago $script:depTime)." 'Check now' { $tabs.SelectedTab=$devToolsTab; Start-DependencyScan }; $n++ }
            }
            if($script:envRows){
                $envWarn=@($script:envRows | Where-Object { $_.Status -eq 'Warning' })
                if($envWarn.Count){ Add-Attention 'warn' "Environment check: $($envWarn.Count) thing(s) worth a look ($(@($envWarn | Select-Object -First 1 | ForEach-Object { $_.Item })))." 'Review' { $tabs.SelectedTab=$devToolsTab; Set-EnvCheckGrid $script:envRows }; $n++ }
            }
        }catch{ }
        if($dirty.Count){ Add-Attention 'warn' "$($dirty.Count) project(s) have uncommitted or unpushed Git work." 'Projects' { $projectView.SelectedIndex=0; $tabs.SelectedTab=$projectsTab }; $n++ }
        $inactive=@($proj | Where-Object { (Get-Prop $_ 'Inactive') -and [string](Get-Prop $_ 'Location') -eq 'Active (C:)' })
        if($inactive.Count){ $ib=[long]0; foreach($p in $inactive){$ib+=[long](Get-Prop $p 'TotalBytes')}; Add-Attention 'info' "$($inactive.Count) project(s) on C: unused for $($settings.InactiveDays)+ days ($(Format-Size $ib)). Consider archiving." 'Projects' { $tabs.SelectedTab=$projectsTab }; $n++ }
        if($script:cleanupCount){ Add-Attention 'info' "$(Format-Size $script:cleanupBytes) of rebuildable dependency folders found." 'Review' { $tabs.SelectedTab=$cleanupTab }; $n++ }
        $broken=@(Get-ArchiveRecords | Where-Object { $_.Status -eq 'Failed' -or $_.Status -eq 'Copying' -or $_.PSObject.Properties['LeftoverPath'] })
        if($broken.Count){ Add-Attention 'bad' "$($broken.Count) archive operation(s) did not complete. Check them." 'Archives' { $projectView.SelectedIndex=1; $tabs.SelectedTab=$projectsTab }; $n++ }
        if($latest){ try{ $meta=ConvertFrom-Json -InputObject (Get-Content -LiteralPath (Join-Path $latest.FullName 'Complete.json') -Raw); if([int]$meta.ScanErrors -gt 0){ Add-Attention 'info' "$($meta.ScanErrors) folders could not be read in the last check (normal for protected system folders)." 'Details' { $viewPick.SelectedItem='Scan issues'; $tabs.SelectedTab=$reportsTab }; $n++ } }catch{} }
        if($n -eq 0){ Add-Attention 'good' 'All good. Nothing needs your attention right now.' }
    } finally { $attention.ResumeLayout() }
    # Status banner: the most important thing, in one sentence.
    $urgent=@($script:attentionItems | Where-Object { $_.State -eq 'bad' } | Select-Object -First 1)
    if(-not $urgent.Count){ $urgent=@($script:attentionItems | Where-Object { $_.State -eq 'warn' } | Select-Object -First 1) }
    if(-not $latest){ Set-Hero 'info' 'Let''s take a first look at your PC' 'A quick storage check takes about a minute. It only reads, it never changes anything.' 'Check storage now' { Run-Audit $true } }
    elseif($urgent.Count -and $urgent[0].State -eq 'bad'){ Set-Hero 'bad' 'Something needs your attention' $urgent[0].Text $(if($urgent[0].Action){$urgent[0].Action}else{'Check storage now'}) $(if($urgent[0].Go){$urgent[0].Go}else{{ Run-Audit $true }}) }
    elseif($urgent.Count){ Set-Hero 'warn' 'A few things are worth a look' $urgent[0].Text $(if($urgent[0].Action){$urgent[0].Action}else{'Check storage now'}) $(if($urgent[0].Go){$urgent[0].Go}else{{ Run-Audit $true }}) }
    else { Set-Hero 'good' 'Your PC is in good shape' $(if($c){"$(Format-Size $c.FreeBytes) free on your main drive. Last storage check: $(Format-Ago (Get-AuditTime $latest))."}else{"Last storage check: $(Format-Ago (Get-AuditTime $latest))."}) 'Check storage now' { Run-Audit $true } }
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
    New-Item -ItemType Directory -Path (Get-PccSettings).ActiveProjectRoots[0] -Force | Out-Null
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
    }catch{ $script:status.Text="Project index unreadable: $($_.Exception.Message)" }
}
function Get-Prop($o,[string]$n){ if($null -ne $o -and $o.PSObject.Properties[$n]){$o.$n}else{$null} }
function Refresh-ProjectSummary {
    $proj=@($script:projectIndex.Values | Where-Object { $null -ne (Get-Prop $_ 'TotalBytes') })
    $total=[long]0; $deps=[long]0
    foreach($p in $proj){ $total+=[long]$p.TotalBytes; $deps+=[long]$p.GeneratedBytes }
    if($proj.Count){
        Set-Kpi $kpiProjSize (Format-Size $total) "$($proj.Count) project(s), last scan $(try{Format-Ago ([datetime]$script:projectIndexTime)}catch{'unknown'})" ''
        Set-Kpi $kpiProjDeps (Format-Size $deps) 'node_modules, .venv, build output: reinstallable' $(if($deps -gt 2GB){'warn'}else{''})
    } else { Set-Kpi $kpiProjSize '-' 'Click Scan projects' ''; Set-Kpi $kpiProjDeps '-' '' '' }
    $items=@(foreach($p in @($proj | Sort-Object {[long]$_.TotalBytes} -Descending | Select-Object -First 6)){
        @{Label=[string]$p.Name;Parts=@([double]$p.SourceBytes,[double]$p.GeneratedBytes,[double]$p.GitBytes);Display=(Format-Size ([long]$p.TotalBytes))}
    })
    Set-ChartData $projChart @{Items=$items;Legend=@('Source and files','Dependencies','Git history');Empty='Click Scan projects to measure your projects (read-only).'}
}
function Refresh-Projects {
    Load-ProjectIndex
    Refresh-ProjectSummary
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
function Scan-Projects { Start-Task 'Scan projects (read-only)' (PM-Command '-Action Scan') $null '' $true }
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
    $webDlg=$null; try{ $webDlg=New-ResultBrowser '' $text }catch{ $webDlg=$null }
    if($webDlg){ $d.Controls.Add($webDlg) } else { $d.Controls.Add($box) }
    $d.Controls.Add($bar)
    if($ok){$ok.Name='primary'}
    Apply-Theme $d
    try{
        $res=(Show-Styled $d)
        [pscustomobject]@{OK=($res -eq [Windows.Forms.DialogResult]::OK);Checked=$(if($check){$check.Checked}else{$false})}
    }finally{ if($webDlg){ $webDlg.Dispose() }; $d.Dispose() }
}
# ---- In-app results: every report or result shows here when a run finishes ----
function ConvertTo-ViewText([string]$t){ if(-not $t){ return '' }; (($t -replace '[\x00-\x08\x0B\x0C\x0E-\x1F]','') -replace "`r?`n","`r`n") }
# A script prints "Report: <path>.html" when it wrote an HTML report; the viewer then shows it inside the app.
function Get-ReportPath([string]$text){
    $m=[regex]::Match($text,'(?im)^Report:\s*(.+?\.html?)\s*$')
    if($m.Success -and (Test-Path -LiteralPath $m.Groups[1].Value -PathType Leaf)){ return $m.Groups[1].Value }
    ''
}
function Read-SharedText([string]$path){
    try{
        $fs=New-Object IO.FileStream($path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
        try{ $sr=New-Object IO.StreamReader($fs,[Text.Encoding]::UTF8); $sr.ReadToEnd() } finally { $fs.Dispose() }
    }catch{ '' }
}
# Friendly result pages: tool text becomes tables, cards and chips (Engine\ResultView.ps1), in the app's colours.
function ConvertTo-HtmlColor($c){ '#{0:x2}{1:x2}{2:x2}' -f $c.R,$c.G,$c.B }
function Get-ResultPalette {
    $T=$script:T
    @{Bg=(ConvertTo-HtmlColor $T.Bg);Surface=(ConvertTo-HtmlColor $T.Surface);Ink=(ConvertTo-HtmlColor $T.Ink);Muted=(ConvertTo-HtmlColor $T.Muted);Border=(ConvertTo-HtmlColor $T.Border);Accent=(ConvertTo-HtmlColor $T.Accent);Good=(ConvertTo-HtmlColor $T.Good);Warn=(ConvertTo-HtmlColor $T.Warn);Bad=(ConvertTo-HtmlColor $T.Bad)}
}
function Get-ResultHtml([string]$title,[string]$text,[string]$tone='',[string]$verdict=''){ ConvertTo-ResultHtml $title $text $tone $verdict (Get-ResultPalette) }
function Set-BrowserHtml($web,[string]$html){ $web.DocumentText=$html }
function New-ResultBrowser([string]$title,[string]$text,[string]$tone='',[string]$verdict=''){
    $web=New-Object Windows.Forms.WebBrowser; $web.Dock='Fill'; $web.ScriptErrorsSuppressed=$true; $web.AllowWebBrowserDrop=$false; $web.IsWebBrowserContextMenuEnabled=$false; $web.WebBrowserShortcutsEnabled=$true
    # Links in a result never navigate away from it.
    $web.Add_Navigating({ param($s,$e) if($e.Url.AbsoluteUri -notmatch '^about:'){ $e.Cancel=$true } })
    Set-BrowserHtml $web (Get-ResultHtml $title $text $tone $verdict)
    $web
}
# ---- Result actions (1.12.0): an optional action spec turns a result into something you can act on ----
# Spec: @{ Hint='...'; Columns=@('Program','Installed',...);
#          Rows=@( @{ Id='GitHub.cli'; Values=@(...); Checked=$true; Selectable=$true; InAll=$true } ... );
#          Actions=@( @{ Text='Update selected'; Kind='change'|'danger'|'open'; Needs='selection'|'one'|'all'|'none'; Run={ param($ids) ... }; Close=$true } ) }
# Rules: only ids leave the window (never display text); change/danger actions close the window first and
# then confirm and start ONE worker task, whose engine re-validates every id against fresh data.
# The page above the grid stays inert HTML. Names here avoid the script-level controls the timer uses.
function Get-SpecValue($h,[string]$k,$default){ if($h -is [hashtable] -and $h.ContainsKey($k)){ $h[$k] }else{ $default } }
function Get-ActionIds($grid,$spec,[string]$needs){
    $rows=@(Get-SpecValue $spec 'Rows' @())
    switch($needs){
        'none' { return }
        'all'  { foreach($r in $rows){ if((Get-SpecValue $r 'Selectable' $true) -and (Get-SpecValue $r 'InAll' $true)){ [string]$r.Id } }; return }
    }
    $ids=New-Object 'System.Collections.Generic.List[string]'
    if($grid){ foreach($gr in $grid.Rows){ $r=$rows[$gr.Index]; if([bool]$gr.Cells['Pick'].Value -and (Get-SpecValue $r 'Selectable' $true)){ $ids.Add([string]$r.Id) } } }
    if($needs -eq 'one'){
        if($ids.Count -eq 0 -and $grid -and $grid.CurrentRow){ $r=$rows[$grid.CurrentRow.Index]; if(Get-SpecValue $r 'Selectable' $true){ $ids.Add([string]$r.Id) } }
        if($ids.Count -ne 1){ return }
    }
    $ids.ToArray()
}
function Update-ActionButtons($dialog){
    $st=$dialog.Tag; if(-not $st){ return }
    $running=($null -ne $script:task)
    foreach($b in $st.Buttons){
        $a=$b.Tag.Action; $needs=[string](Get-SpecValue $a 'Needs' 'selection'); $kind=[string](Get-SpecValue $a 'Kind' 'open')
        $n=@(Get-ActionIds $st.Grid $st.Spec $needs).Count
        $b.Enabled=(($needs -eq 'none') -or $n -gt 0) -and -not ($running -and $kind -ne 'open')
        if($needs -in @('selection','all') -and $b.Tag.BaseText){ $b.Text=$(if($n){"$($b.Tag.BaseText) ($n)"}else{$b.Tag.BaseText}) }
    }
    if($st.Count){
        $picked=@(Get-ActionIds $st.Grid $st.Spec 'selection').Count
        $st.Count.Text="$picked of $(@($st.Spec.Rows).Count) ticked"
    }
}
function Invoke-ResultAction($button){
    $t=$button.Tag; $dialog=$t.Dialog; $st=$dialog.Tag; $a=$t.Action
    $ids=@(Get-ActionIds $st.Grid $st.Spec ([string](Get-SpecValue $a 'Needs' 'selection')))
    $kind=[string](Get-SpecValue $a 'Kind' 'open')
    if((Get-SpecValue $a 'Close' ($kind -ne 'open'))){ $st.Chosen=@{Action=$a;Ids=$ids}; $dialog.DialogResult='OK'; $dialog.Close(); return }
    try{ & $a.Run $ids }catch{ Alert $_.Exception.Message }
}
function New-ActionGrid($spec){
    $grid=New-Object Windows.Forms.DataGridView
    $grid.Dock='Fill'; $grid.AllowUserToAddRows=$false; $grid.AllowUserToDeleteRows=$false; $grid.AllowUserToResizeRows=$false; $grid.RowHeadersVisible=$false
    $grid.MultiSelect=$false; $grid.SelectionMode='FullRowSelect'; $grid.AutoSizeColumnsMode='Fill'; $grid.EditMode='EditOnEnter'
    $pick=New-Object Windows.Forms.DataGridViewCheckBoxColumn; $pick.Name='Pick'; $pick.HeaderText=''; $pick.Width=44; $pick.AutoSizeMode='None'; $pick.FillWeight=10
    [void]$grid.Columns.Add($pick)
    $cols=@(Get-SpecValue $spec 'Columns' @('Item'))
    for($i=0;$i -lt $cols.Count;$i++){ $c=New-Object Windows.Forms.DataGridViewTextBoxColumn; $c.Name="C$i"; $c.HeaderText=[string]$cols[$i]; $c.ReadOnly=$true; $c.FillWeight=$(if($i -eq $cols.Count-1 -and $cols.Count -gt 2){220}else{100}); [void]$grid.Columns.Add($c) }
    foreach($r in @(Get-SpecValue $spec 'Rows' @())){
        $vals=@(Get-SpecValue $r 'Values' @([string]$r.Id))
        $sel=[bool](Get-SpecValue $r 'Selectable' $true)
        $cells=New-Object 'System.Collections.Generic.List[object]'; $cells.Add(($sel -and [bool](Get-SpecValue $r 'Checked' $false)))
        for($i=0;$i -lt $cols.Count;$i++){ $cells.Add($(if($i -lt $vals.Count){[string]$vals[$i]}else{''})) }
        $ix=$grid.Rows.Add($cells.ToArray())
        if(-not $sel){ $grid.Rows[$ix].Cells['Pick'].ReadOnly=$true; $grid.Rows[$ix].DefaultCellStyle.ForeColor=$script:T.Muted }
    }
    Set-GridTheme $grid
    $grid.Add_CurrentCellDirtyStateChanged({ param($s,$e) if($s.IsCurrentCellDirty){ [void]$s.CommitEdit('CurrentCellChange') } })
    $grid.Add_CellValueChanged({ param($s,$e) try{ Update-ActionButtons $s.FindForm() }catch{} })
    $grid.Add_CurrentCellChanged({ param($s,$e) try{ Update-ActionButtons $s.FindForm() }catch{} })
    # Space ticks the current row wherever the focus is in it (keyboard use).
    $grid.Add_KeyDown({ param($s,$e)
        if($e.KeyCode -eq 'Space' -and $s.CurrentRow -and -not $s.CurrentRow.Cells['Pick'].ReadOnly -and $s.CurrentCell.ColumnIndex -ne 0){
            $c=$s.CurrentRow.Cells['Pick']; $c.Value=-not [bool]$c.Value; $e.Handled=$true; $e.SuppressKeyPress=$true
        } })
    $grid.Add_CellDoubleClick({ param($s,$e) if($e.RowIndex -ge 0 -and $e.ColumnIndex -gt 0){ $c=$s.Rows[$e.RowIndex].Cells['Pick']; if(-not $c.ReadOnly){ $c.Value=-not [bool]$c.Value } } })
    $grid
}
# Test hook (smoke test): called with the dialog once it is shown.
$script:ViewerShownHook=$null
function Show-ResultViewer([string]$title,[string]$text,[string]$htmlPath='',[string]$verdict='',[string]$tone='',$actions=$null){
    $d=New-Object Windows.Forms.Form; $d.Text=$title; $d.Size=New-Object Drawing.Size(1040,$(if($actions -and @(Get-SpecValue $actions 'Rows' @()).Count){800}else{720})); $d.StartPosition='CenterParent'; $d.Font=$font; $d.MinimizeBox=$false
    $box=New-Object Windows.Forms.TextBox; $box.Multiline=$true; $box.ReadOnly=$true; $box.ScrollBars='Both'; $box.WordWrap=$false; $box.Dock='Fill'; $box.Font=New-Object Drawing.Font('Consolas',10); $box.BackColor=[Drawing.Color]::White
    $box.Text=$(if($text){$text}else{'(The run produced no text output.)'}); $box.SelectionStart=0; $box.SelectionLength=0
    $web=$null
    try{
        if($htmlPath -and (Test-Path -LiteralPath $htmlPath -PathType Leaf)){
            $web=New-Object Windows.Forms.WebBrowser; $web.Dock='Fill'; $web.ScriptErrorsSuppressed=$true
            $web.Navigate((New-Object Uri $htmlPath).AbsoluteUri)
        } else {
            $web=New-ResultBrowser $title $text $tone $verdict
        }
        $box.Visible=$false
    }catch{ $web=$null; $box.Visible=$true }
    $bar=Panel-Flow; $bar.Dock='Bottom'
    $state=@{Spec=$actions;Grid=$null;Buttons=(New-Object 'System.Collections.Generic.List[object]');Chosen=$null;Count=$null}
    $d.Tag=$state
    $pane=$null
    if($actions){
        foreach($a in @(Get-SpecValue $actions 'Actions' @())){
            $kind=[string](Get-SpecValue $a 'Kind' 'open')
            $ab=New-Object Windows.Forms.Button; $ab.Text=[string]$a.Text; $ab.AutoSize=$true; $ab.MinimumSize=New-Object Drawing.Size(150,34)
            $ab.Name=$(switch($kind){'change'{'change'}'danger'{'danger'}default{'secondary'}})
            $ab.Tag=@{Action=$a;Dialog=$d;BaseText=[string]$a.Text}
            $ab.Add_Click({ param($s,$e) Invoke-ResultAction $s })
            $bar.Controls.Add($ab); $state.Buttons.Add($ab)
        }
        if(@(Get-SpecValue $actions 'Rows' @()).Count){
            $grid=New-ActionGrid $actions; $state.Grid=$grid
            $pane=New-Object Windows.Forms.Panel; $pane.Dock='Bottom'; $pane.Name='surface'; $pane.Padding=New-Object Windows.Forms.Padding(10,4,10,4)
            $pane.Height=[math]::Min(300,[math]::Max(150,84+36*@($actions.Rows).Count))
            $head=New-Object Windows.Forms.Panel; $head.Dock='Top'; $head.Height=30
            $hint=New-Object Windows.Forms.Label; $hint.Dock='Fill'; $hint.TextAlign='MiddleLeft'; $hint.AutoEllipsis=$true; $hint.Text=[string](Get-SpecValue $actions 'Hint' 'Tick the rows you want, then click a button below. Nothing changes until you confirm.')
            $cnt=New-Object Windows.Forms.Label; $cnt.Dock='Right'; $cnt.Width=150; $cnt.TextAlign='MiddleRight'; $cnt.Name='muted'; $state.Count=$cnt
            $head.Controls.Add($hint); $head.Controls.Add($cnt)
            $pane.Controls.Add($grid); $pane.Controls.Add($head)
        }
    }
    if($web){
        $tg=New-Object Windows.Forms.Button; $tg.Text='Show text output'; $tg.AutoSize=$true; $tg.MinimumSize=New-Object Drawing.Size(160,34)
        $tg.Add_Click({ if($web.Visible){ $web.Visible=$false; $box.Visible=$true; $tg.Text='Show friendly view' } else { $box.Visible=$false; $web.Visible=$true; $tg.Text='Show text output' } }.GetNewClosure())
        $bar.Controls.Add($tg)
    }
    $cp=New-Object Windows.Forms.Button; $cp.Text='Copy text'; $cp.AutoSize=$true; $cp.MinimumSize=New-Object Drawing.Size(120,34)
    $cp.Add_Click({ try{ [Windows.Forms.Clipboard]::SetText($box.Text) }catch{} }.GetNewClosure()); $bar.Controls.Add($cp)
    $cl=New-Object Windows.Forms.Button; $cl.Text='Close'; $cl.AutoSize=$true; $cl.MinimumSize=New-Object Drawing.Size(110,34); $cl.DialogResult='Cancel'; $bar.Controls.Add($cl); $d.CancelButton=$cl
    $cl.Name=$(if($state.Buttons.Count){'secondary'}else{'primary'})
    if($web){ $d.Controls.Add($web) }
    $d.Controls.Add($box)
    if($verdict -and ($htmlPath -or -not $web)){ $hd=New-Object Windows.Forms.Label; $hd.Text=$verdict; $hd.Dock='Top'; $hd.Height=36; $hd.TextAlign='MiddleLeft'; $hd.Padding=New-Object Windows.Forms.Padding(10,0,0,0); $hd.Font=New-Object Drawing.Font('Segoe UI Semibold',11); $d.Controls.Add($hd) }
    if($pane){ $d.Controls.Add($pane) }
    $d.Controls.Add($bar)
    Apply-Theme $d
    $d.Add_Shown({ param($s,$e) try{ Update-ActionButtons $s; if($s.Tag.Grid){ [void]$s.Tag.Grid.Focus() } }catch{}; if($script:ViewerShownHook){ try{ & $script:ViewerShownHook $s }catch{} } })
    $chosen=$null
    try{ [void](Show-Styled $d); $chosen=$state.Chosen } finally { if($web){ $web.Dispose() }; $d.Dispose() }
    # Change actions run after the window is gone, so their confirmation and task own the screen.
    if($chosen){ try{ & $chosen.Action.Run $chosen.Ids }catch{ Alert $_.Exception.Message } }
}
function Show-HtmlReport([string]$title,[string]$path){
    if(-not (Test-Path -LiteralPath $path -PathType Leaf)){ throw "Report not found: $path" }
    Show-ResultViewer $title "This report is shown above. Saved at:`r`n$path" $path ''
}
# Administrator tasks: a hidden elevated PowerShell writes its output to a file; the app tails it into Activity
# and shows the finished result in the viewer. One UAC prompt, no console window.
function Start-ElevatedTask([string]$label,[string]$innerCommand,[scriptblock]$resultActions=$null){
    Require-Drive
    if($null -ne $script:task){ throw 'Another operation is already running.' }
    $dir=New-RunFolder (Join-Path $root 'Logs\Dashboard') 'Task'
    $out=Join-Path $dir 'Output.txt'; $mk=Join-Path $dir 'ElevatedResult.txt'
    # -Width 512: like the background worker, so long lines and tables are not cut into pieces (see Engine\Worker.ps1).
    $command='$ErrorActionPreference=''Stop''; try { '+$innerCommand+' *>&1 | Out-File -LiteralPath '+(Quote-PS $out)+' -Encoding UTF8 -Width 512; Set-Content -LiteralPath '+(Quote-PS $mk)+' -Value OK } catch { ($_ | Out-String -Width 512) | Out-File -LiteralPath '+(Quote-PS $out)+' -Append -Encoding UTF8 -Width 512; Set-Content -LiteralPath '+(Quote-PS $mk)+' -Value FAIL }'
    $encoded=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
    try{ $proc=Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList @('-NoLogo','-NoProfile','-ExecutionPolicy','Bypass','-WindowStyle','Hidden','-EncodedCommand',$encoded) -Verb RunAs -PassThru }
    catch{ Alert 'Windows did not grant administrator rights, so nothing was run.'; return $false }
    $script:task=[pscustomobject]@{Process=$proc;Label=$label;Output='';Error='';Folder=$dir;Elevated=$true;Completion=$null;OnSuccess=$null;Cancelled=$false;CancelWarning='';ShowResult=$true;OutFile=$out;Marker=$mk;ResultActions=$resultActions;OriginTab=(Get-TaskOrigin)}
    Set-ActivityOrigin $script:task.OriginTab; Set-Busy $true; $script:status.Text="Running: $label (administrator)"; $tabs.SelectedTab=$activityTab; Show-ActivityText; $activity.Text="Running $label with administrator rights. The result appears here and in a results window when it finishes."
    $true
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
        if(-not $answer.OK){ $script:status.Text='Archive cancelled. Nothing was changed.'; return }
        if(@($pre.Warnings).Count -and -not $answer.Checked){ Alert 'Tick the review box to confirm you read the warnings. Nothing was changed.'; return }
        $excl=$(if(@($pre.Excluded).Count){' -ExcludeDependencies'}else{''})
        Start-Task "Archive $($pre.ProjectName) to external drive" (PM-Command ('-Action Archive -Path '+(Quote-PS $pre.ProjectPath)+$excl+' -ResultFolder __TASK_FOLDER__')) {
            param($f2)
            $m=ConvertFrom-Json -InputObject (Get-Content -LiteralPath (Join-Path $f2 'Archive.json') -Raw)
            $projectView.SelectedIndex=1; Refresh-Projects; $tabs.SelectedTab=$projectsTab
            Alert "Archive VERIFIED: $($m.FileCount) files at`r`n$($m.ArchivePath)`r`n`r`nThe project is still on C:. To free the space, select it under Show: Archives and click 'Remove local copy...'."
        } 'Cancelling leaves the project on C: untouched. A partial .pcc-staging folder may remain on the external drive and is reported in the archive record.' $true
    } '' $true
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
    if(-not $answer.OK){ $script:status.Text='Removal cancelled. Nothing was changed.'; return }
    Start-Task "Remove local copy: $($m.ProjectName)" (PM-Command ('-Action RemoveSource -ArchiveId '+(Quote-PS $m.Id)+' -ConfirmName '+(Quote-PS $m.ProjectName)+' -ResultFolder __TASK_FOLDER__')) {
        param($f) Alert 'Local copy removed after full verification. The archive remains on the external drive.'
    } 'Cancelling during verification is safe. Cancelling during deletion leaves a partially deleted C: folder; the verified archive is unaffected.' $true
}
# ---- Delete a whole project from this PC (preview, typed name, Recycle Bin by default) ----
function Format-DeletePlan($plan){
    $l=New-Object 'System.Collections.Generic.List[string]'
    $l.Add("Project:  $($plan.Path)")
    $l.Add("Size:     $(Format-Bytes ([long]$plan.TotalBytes)) in $($plan.FileCount) files")
    $l.Add("          Source and project files: $(Format-Bytes ([long]$plan.SourceBytes))")
    $l.Add("          Dependencies / generated (.venv, node_modules ...): $(Format-Bytes ([long]$plan.GeneratedBytes))")
    $l.Add("          Git history (.git): $(Format-Bytes ([long]$plan.GitBytes))")
    $l.Add("Git:      $($plan.GitState)")
    $l.Add("Backup:   $($plan.ArchiveInfo)")
    $l.Add('')
    $l.Add('THIS WILL BE DELETED: the whole project folder above, including its own .venv, node_modules and Git history.')
    $l.Add('NOT touched: anything outside that folder.')
    if(@($plan.Keeps).Count){ $l.Add(''); $l.Add('Shared tools that stay on this PC:'); foreach($k in @($plan.Keeps)){ $l.Add("  - $k") } }
    if(@($plan.Warnings).Count){ $l.Add(''); $l.Add('Please review:'); foreach($w in @($plan.Warnings)){ $l.Add("  ! $w") } }
    if(@($plan.Blockers).Count){ $l.Add(''); $l.Add('CANNOT DELETE:'); foreach($b in @($plan.Blockers)){ $l.Add("  x $b") } }
    $l.Add('')
    $l.Add('Recycle Bin (default): you can restore it from there. If Windows says it is too large for the Recycle Bin, it asks whether to delete permanently; answer No to keep it.')
    $l.Add('Permanent (tick the box): gone for good. Links inside the project are removed as links, never followed.')
    $l.Add('Close VS Code, terminals, servers and Unity for this project first: the delete is refused while anything uses the folder.')
    $l -join "`r`n"
}
function Start-DeleteProject {
    $p=Selected-Project
    if($p.Location -ne 'Active (C:)'){ throw 'Only projects on C: can be deleted here. External projects are not touched by this button.' }
    $name=Split-Path -Leaf $p.Path
    Start-Task "Checking what deleting $name removes (read-only)" (PM-Command ('-Action DeletePlan -Path '+(Quote-PS $p.Path)+' -ResultFolder __TASK_FOLDER__')) {
        param($f)
        $plan=ConvertFrom-Json -InputObject (Get-Content -LiteralPath (Join-Path $f 'DeletePlan.json') -Raw)
        $text=Format-DeletePlan $plan
        if(@($plan.Blockers).Count){ [void](Show-TextDialog "Cannot delete $($plan.Name)" $text); return }
        $ack=$false
        if($plan.GitRisk){
            if(-not (Ask "$($plan.Name) has Git work that exists only on this PC:`r`n`r`n$($plan.GitState)`r`n`r`nDeleting the folder deletes that work for good. Continue to the final confirmation?")){ Set-Status 'Delete cancelled. Nothing was changed.'; return }
            $ack=$true
        }
        $answer=Show-TextDialog "Delete $($plan.Name) entirely?" $text 'Delete project' 'Delete permanently (skip the Recycle Bin)' $plan.Name
        if(-not $answer.OK){ Set-Status 'Delete cancelled. Nothing was changed.'; return }
        $mode=if($answer.Checked){'Permanent'}else{'RecycleBin'}
        $cmd='-Action DeleteProject -Path '+(Quote-PS $plan.Path)+' -ConfirmName '+(Quote-PS $plan.Name)+' -Mode '+$mode+$(if($ack){' -AcknowledgeGit'}else{''})+' -ResultFolder __TASK_FOLDER__'
        Start-Task "Delete project $($plan.Name) ($mode)" (PM-Command $cmd) {
            param($f2)
            $r=ConvertFrom-Json -InputObject (Get-Content -LiteralPath (Join-Path $f2 'DeleteProject.json') -Raw)
            Refresh-Projects; Update-CheckCaches; Refresh-Home
            Alert "$($r.Name) was removed from this PC.`r`n`r`n$($r.Note)`r`n`r`nShared tools (Python, Node, uv, caches) were not touched. Check Dev tools, Who uses what, to see which ones nothing uses any more."
        } 'Cancelling during deletion can leave a partly deleted folder (named .pcc-deleting-...).' $true
    } '' $true
}
function Start-ProjectRestore {
    $view=[string]$projectView.SelectedItem
    if($view -eq 'Archives'){
        $m=Selected-Archive
        if($m.Status -ne 'Verified'){throw "This archive is '$($m.Status)' and cannot be restored by the application."}
        $target=Join-Path (Get-PccSettings).RestoreRoot $m.ProjectName
        if(-not (Ask "Restore $($m.ProjectName) to`r`n$target ?`r`n`r`nFiles are copied and verified against the archive manifest (SHA-256). Existing folders are never overwritten. The archive stays on the external drive.")){return}
        Start-Task "Restore $($m.ProjectName) to C:" (PM-Command ('-Action Restore -ArchiveId '+(Quote-PS $m.Id)+' -ResultFolder __TASK_FOLDER__')) { param($f) $projectView.SelectedIndex=0; Refresh-Projects; Alert 'Restore verified. Recreate dependencies with the project''s own package manager (Restore dependencies).' } 'Cancelling leaves a partial .pcc-staging folder under the restore root; the archive is unaffected.' $true
    } else {
        $p=Selected-Project
        if($p.Location -eq 'Active (C:)'){throw 'This project is already on C:. Select an external project, or switch Show to Archives.'}
        $target=Join-Path (Get-PccSettings).RestoreRoot $p.Name
        if(-not (Ask "Copy $($p.Path) to`r`n$target ?`r`n`r`nThe copy is verified with SHA-256. The external folder is kept unchanged. Existing folders are never overwritten.")){return}
        Start-Task "Copy $($p.Name) to C:" (PM-Command ('-Action Restore -Path '+(Quote-PS $p.Path)+' -ResultFolder __TASK_FOLDER__')) { param($f) Refresh-Projects; Alert 'Copy verified. The external folder was kept.' } 'Cancelling leaves a partial .pcc-staging folder under the restore root; the source is unaffected.' $true
    }
}
function Start-ArchiveVerify {
    $m=Selected-Archive
    Start-Task "Verify archive $($m.ProjectName) (read-only)" (PM-Command ('-Action Verify -ArchiveId '+(Quote-PS $m.Id))) $null '' $true $true
}
function New-ProjectFolder {
    $d=New-Object Windows.Forms.Form; $d.Text='New local project folder'; $d.Size=New-Object Drawing.Size(580,160); $d.StartPosition='CenterParent'
    $p=Panel-Flow; $p.Dock='Fill'; $d.Controls.Add($p); $p.Controls.Add((Text-Label 'Folder name'))
    $name=Box-Input $p 220; $ok=New-Object Windows.Forms.Button; $ok.Text='Create'; $ok.DialogResult='OK'; $p.Controls.Add($ok); $d.AcceptButton=$ok
    try { if((Show-Styled $d) -ne 'OK'){return}; $n=$name.Text.Trim(); if($n -notmatch '^[A-Za-z0-9][A-Za-z0-9_-]{0,79}$'){throw 'Use 1-80 letters, numbers, underscores or hyphens.'}; $target=Join-Path 'C:\Development\ActiveProjects' $n; New-Item -ItemType Directory -Path 'C:\Development\ActiveProjects' -Force | Out-Null; New-Item -ItemType Directory -Path $target -ErrorAction Stop | Out-Null; Refresh-Projects } finally {$d.Dispose()}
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
    Start-Task "Restore dependencies: $p" ('Set-Location -LiteralPath '+(Quote-PS $p)+'; '+$cmd+'; if($LASTEXITCODE -ne 0){throw "Dependency restore failed: $LASTEXITCODE"}') $null '' $false $true
}
function Refresh-DevTools {
    $rows=@(foreach($n in @('git.exe','code.cmd','uv.exe','python.exe','node.exe','npm.cmd','pnpm.cmd','gh.exe','pwsh.exe','wsl.exe','docker.exe')){
        $c=Get-Command $n -ErrorAction SilentlyContinue | Select-Object -First 1
        $toolState=if($c){'Found on PATH'}else{'Not found on PATH'}; $path=if($c){$c.Source}else{''}
        if(-not $c -and $n -eq 'python.exe'){
            # uv keeps Python outside PATH on purpose; say so instead of implying it is missing.
            $sdk=Join-Path (Get-PccSettings).DevRoot 'SDKs\Python'
            $found=@(Get-ChildItem -LiteralPath $sdk -Filter python.exe -Recurse -Depth 2 -File -ErrorAction SilentlyContinue | Select-Object -First 1)
            if($found.Count){ $toolState='Installed by uv (not on PATH on purpose: use uv run / uv python find)'; $path=$found[0].FullName }
        }
        [pscustomobject]@{Tool=$n;Status=$toolState;Path=$path}
    })
    Fill-Grid $devToolsGrid $rows @('Tool','Status','Path')
}
function Refresh-All {
    Require-Drive
    $form.Cursor=[Windows.Forms.Cursors]::WaitCursor
    try{
        Refresh-Reports; Refresh-Cleanup; Refresh-Config; Refresh-Projects; Refresh-DevTools
        $script:appsDirty=$true; if($tabs.SelectedTab -eq $softwareTab){ Refresh-Apps }
        Refresh-ExternalInfo
        Update-CheckCaches
        Refresh-Home
    } finally { $form.Cursor=[Windows.Forms.Cursors]::Default }
}
# Refresh re-reads the environment check and dependency map too (about 0.3 s, read-only), so Home never shows an old warning.
function Update-CheckCaches {
    try{ $rows=@(Get-EnvCheck); Write-CheckCache 'Environment' $rows; $script:envRows=$rows; $script:envTime=Get-Date }catch{ }
    try{ $s=Get-PccSettings; $scan=Get-DependencyScanRoots $s $true; $rows=@(Get-ProjectDependencies -ProjectRoots $scan.Roots -DevRoot $s.DevRoot); Write-CheckCache 'Dependencies' $rows @{ ExternalIncluded=$scan.ExternalIncluded }; $script:depRows=$rows; $script:depTime=Get-Date; $script:depExternal=$scan.ExternalIncluded }catch{ }
}
function Refresh-ExternalInfo {
    try{ Refresh-ScheduleInfo }catch{ }
    $ext=(Get-PccSettings).ExternalDrive
    $extInfo.Text=if($ext.VolumeGuid){"Registered: $($ext.Letter):  '$($ext.Label)'  (volume {$($ext.VolumeGuid)}, serial $($ext.SerialNumber)).  Status: $(if(Test-ExternalDrive){'connected'}else{'offline'})."}else{'No drive registered yet. Connect your external drive and click Register connected drive.'}
}
function Get-PackageId {
    $id=$package.Text.Trim()
    if($id -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]+$'){throw 'Enter a valid Winget package ID (for example Git.Git).'}
    $id
}
function Package-Details {
    $id=Get-PackageId
    Start-Task "Package details: $id" ('. '+(Quote-PS (Join-Path $engine 'Winget.ps1'))+'; & winget.exe show --id '+(Quote-PS $id)+' --exact --source winget --disable-interactivity; if($LASTEXITCODE -ne 0){throw (Get-WingetFailText $LASTEXITCODE "Package details")}') $null '' $false $true
}
# Uninstall the program selected in the "Installed on this PC" list (no need to know its winget ID).
$script:uninstallSource='id'
function Uninstall-SelectedApp {
    $c=$softwareGrid.SelectedRows[0].Cells
    $name=[string]$c['Name'].Value; $ver=[string]$c['Version'].Value; $type=[string]$c['Type'].Value
    if($type -ne 'Program'){ throw 'Store apps cannot be uninstalled here. Use Windows Settings, Apps.' }
    if($name -match '^Python \d+\.\d+\.\d+ .+ \(\d+-bit\)$' -and $name -notmatch '^Python \d+\.\d+\.\d+ \(\d+-bit\)$'){ throw "This is only one part of a Python installation. Select the main entry (like 'Python 3.12.10 (64-bit)') to uninstall all of it at once." }
    if($name -notmatch '^[^\x00-\x1f"''`$;|&<>]{2,150}$'){ throw 'This program name has characters that cannot be passed safely. Uninstall it from Windows Settings, Apps.' }
    $app=@($script:appCache | Where-Object { [string]$_.Name -eq $name -and [string]$_.Version -eq $ver } | Select-Object -First 1)
    $depWarn=Get-UninstallDependencyWarning '' $(if($app.Count){$app[0]}else{[pscustomobject]@{Name=$name;Location=[string]$c['Location'].Value}})
    if(-not (Ask "Uninstall $name $ver ?`r`n`r`n${depWarn}The operation will be tracked. The program's own uninstaller runs through winget; a window or UAC prompt may need your attention. Uninstalling may leave user data behind.")){return}
    $cmd='& '+(Quote-PS (Join-Path $engine 'Install-Tracked.ps1'))+' -Name '+(Quote-PS $name)+' -Action uninstall -Apply -DashboardConfirmed'
    Start-Task "uninstall $name" $cmd $null '' $false $true
}
function Package-Action([string]$action) {
    if($action -eq 'uninstall' -and $script:uninstallSource -eq 'row' -and $softwareGrid.SelectedRows.Count -eq 1){ Uninstall-SelectedApp; return }
    $id=Get-PackageId; $loc=$location.Text.Trim()
    if($action -eq 'uninstall' -and $loc){throw 'Clear the optional installation folder before uninstalling.'}
    if($loc){Assert-ExternalPath $loc}
    if($loc -and ($loc -notmatch '^[A-Za-z]:\\' -or -not (Test-Path -LiteralPath $loc -PathType Container))){throw 'Choose an existing folder on a local drive.'}
    $depWarn=''
    if($action -eq 'uninstall'){ $depWarn=Get-UninstallDependencyWarning $id }
    $autoRoot=Join-Path (Split-Path -Parent (Get-PccSettings).DevRoot) 'Software\Apps'
    $locNote=$(if($action -eq 'install' -and -not $loc){"Some apps (for example Battle.net) insist on an install folder. If this one does, it is installed to $autoRoot\<package name> instead of failing; choose your own folder in 'Install folder (optional)' to override.`r`n`r`n"}else{''})
    if(-not (Ask "${action} package ${id}?`r`n`r`n${depWarn}${locNote}The operation will be tracked. Installer agreements and UAC prompts may require your attention. Uninstalling may leave user data behind.")){return}
    $cmd='& '+(Quote-PS (Join-Path $engine 'Install-Tracked.ps1'))+' -Id '+(Quote-PS $id)+' -Action '+(Quote-PS $action)+' -Apply -DashboardConfirmed'
    if($loc){$cmd+=' -Location '+(Quote-PS $loc)}elseif($action -eq 'install'){$cmd+=' -AutoLocationRoot '+(Quote-PS $autoRoot)}
    Start-Task "$action $id" $cmd $null '' $false $true
}
function Selected-Candidate {
    if($cleanupGrid.SelectedRows.Count -ne 1){throw 'Select one candidate row first.'}
    [string]$cleanupGrid.SelectedRows[0].Cells['Path'].Value
}
# ---- Junk files (temporary files + Recycle Bin) ----------------------------
function JunkCommand([string]$args2){ '& '+(Quote-PS (Join-Path $engine 'Clean-Junk.ps1'))+' '+$args2 }
function Start-JunkPreview {
    Start-Task 'Looking for junk files (read-only)' (JunkCommand '-Action Preview -ResultFolder __TASK_FOLDER__') {
        param($folder)
        $j=ConvertFrom-Json -InputObject (Get-Content -LiteralPath (Join-Path $folder 'Junk.json') -Raw)
        $tempBytes=[long]$j.TempBytes; $binBytes=[long]$j.BinBytes
        if($tempBytes -lt 1MB -and $binBytes -lt 1MB){ Alert "Nothing worth cleaning right now.`r`n`r`nTemporary files: $(Format-Size $tempBytes)`r`nRecycle Bin: $(Format-Size $binBytes)"; return }
        $text=@(
            "Temporary files:  $(Format-Size $tempBytes)   ($([long]$j.TempFiles) files older than $($j.MinAgeDays) days)"
            "Recycle Bin:      $(Format-Size $binBytes)   ($([long]$j.BinItems) items)"
            ''
            'What happens when you click Clean up:'
            "  - Only temporary files older than $($j.MinAgeDays) days are removed, from your own Temp folder:"
            "    $($j.TempRoot)"
            '  - Files that a program is still using are skipped, never forced.'
            '  - Your documents, pictures, downloads and desktop are never touched.'
            '  - Temporary files do not go to the Recycle Bin. They are removed for good, which is safe: programs recreate what they need.'
            ''
            'The Recycle Bin is only emptied if you tick the box below. That cannot be undone.'
        ) -join "`r`n"
        $answer=Show-TextDialog 'Clean up junk files?' $text 'Clean up' $(if([long]$j.BinItems -gt 0){'Also empty the Recycle Bin (permanent)'}else{''})
        if(-not $answer.OK){ Set-Status 'Nothing was changed.'; return }
        $flags=''
        if([long]$j.TempFiles -eq 0){ $flags+=' -SkipTemp' }
        if($answer.Checked){ $flags+=' -IncludeRecycleBin' }
        if($flags -match 'SkipTemp' -and $flags -notmatch 'IncludeRecycleBin'){ Alert 'Nothing to clean: there are no old temporary files, and you did not choose the Recycle Bin.'; return }
        Start-Task 'Cleaning up junk files' (JunkCommand ('-Action Clean -MinAgeDays '+[int]$j.MinAgeDays+' -ResultFolder __TASK_FOLDER__'+$flags)) {
            param($f2)
            $r=ConvertFrom-Json -InputObject (Get-Content -LiteralPath (Join-Path $f2 'JunkResult.json') -Raw)
            Alert "Done. You freed about $(Format-Size ([long]$r.TempBytes+[long]$r.BinBytes)).`r`n`r`nTemporary files removed: $([long]$r.TempDeleted) ($([long]$r.TempSkipped) skipped because they were in use).`r`nRecycle Bin items removed: $([long]$r.BinItems)."
        } 'Cancelling is safe. Files already removed stay removed; nothing else is touched.' $true
    } '' $true
}
# ---- Developer caches (official clean commands of each tool) -----------------
function Start-DevCachePreview {
    $cmd='& '+(Quote-PS (Join-Path $engine 'Dev-Caches.ps1'))
    Start-Task 'Checking developer caches (read-only)' ($cmd+' -Action Preview -ResultFolder __TASK_FOLDER__') {
        param($folder)
        $plan=@(ConvertFrom-JsonArray (Get-Content -LiteralPath (Join-Path $folder 'DevCaches.json') -Raw))
        $ready=@($plan | Where-Object { $_.Status -eq 'Ready' -and [long]$_.Bytes -ge 1MB })
        if(-not $ready.Count){ Alert 'No developer cache is large enough to be worth cleaning (or the tools are not installed).'; return }
        $lines=@(foreach($p in $ready){ "{0}:  {1}`r`n    runs:  {2}`r`n    {3}" -f $p.Name,(Format-Size ([long]$p.Bytes)),$p.Command,$p.Note })
        $text=(@('These caches can be cleaned with each tool''s own official command:','')+$lines+@('','Nothing is deleted by this app itself. Your projects and source code are never touched.','Caches are rebuilt by the tools when needed; the cost is a re-download.')) -join "`r`n"
        $answer=Show-TextDialog 'Clean developer caches?' $text 'Clean caches' ''
        if(-not $answer.OK){ Set-Status 'Nothing was changed.'; return }
        $ids=(@($ready | ForEach-Object { $_.Id }) -join ',')
        Start-Task 'Cleaning developer caches' ($cmd+' -Action Clean -Ids '+$ids+' -ResultFolder __TASK_FOLDER__') {
            param($f2)
            $r=@(ConvertFrom-JsonArray (Get-Content -LiteralPath (Join-Path $f2 'DevCachesResult.json') -Raw))
            $freed=[long]0; foreach($x in $r){ $freed+=[long]$x.FreedBytes }
            Alert "Done. You freed about $(Format-Size $freed)."
        } 'Cancelling is safe. Each tool finishes or stops on its own.' $true
    } '' $true
}
# ---- System health check (read-only) -----------------------------------------
function Start-HealthCheck {
    Start-Task 'Checking system health (read-only)' ('& '+(Quote-PS (Join-Path $engine 'Check-System.ps1'))+' -ResultFolder __TASK_FOLDER__') {
        param($folder)
        $rows=@(ConvertFrom-JsonArray (Get-Content -LiteralPath (Join-Path $folder 'SystemHealth.json') -Raw))
        $main=@($rows | Where-Object { $_.Status -ne 'Info' })
        $bad=@($main | Where-Object { $_.Status -eq 'Attention' }).Count; $warn=@($main | Where-Object { $_.Status -eq 'Warning' }).Count
        $head=if($bad){"$bad thing(s) need attention."}elseif($warn){"$warn thing(s) are worth a look."}else{'Everything that could be checked looks fine.'}
        $lines=@(foreach($r in $main){ "[{0}]  {1}: {2}`r`n        {3}" -f $r.Status,$r.Area,$r.Item,$r.Detail })
        $text=(($head,'')+$lines) -join "`r`n"
        $fixes=@($main | ForEach-Object { Get-HealthFixId $_ } | Where-Object { $_ } | Select-Object -Unique)
        $acts=New-Object 'System.Collections.Generic.List[object]'
        if($fixes -contains 'update'){ $acts.Add((New-OpenAction 'Open Windows Update' 'update')) }
        if($fixes -contains 'security'){ $acts.Add((New-OpenAction 'Open Windows Security' 'security')) }
        if($fixes -contains 'disk-scan'){ $acts.Add(@{Text='Scan disk C:...';Kind='open';Needs='none';Close=$true;Run={ param($ids) Start-CatalogScript 'chkdsk-scan' }}) }
        if($fixes -contains 'startup'){ $acts.Add((New-PageAction 'Open Startup page' 'startupTab')) }
        $tone=$(if($bad){'bad'}elseif($warn){'warn'}else{'good'})
        Show-ResultViewer 'System health' $text '' $head $tone $(if($acts.Count){ @{Actions=$acts.ToArray()} }else{ $null })
    } '' $true
}
# ---- Duplicate files ----------------------------------------------------------
function Show-DuplicateOptions {
    $d=New-Object Windows.Forms.Form; $d.Text='Find duplicate files'; $d.Size=New-Object Drawing.Size(560,470); $d.StartPosition='CenterParent'; $d.Font=$font; $d.FormBorderStyle='FixedDialog'; $d.MaximizeBox=$false; $d.MinimizeBox=$false
    $l=New-Object Windows.Forms.Label; $l.Text='Which folders should be searched? Only files inside these folders are compared. Nothing is changed by the search.'; $l.Location=New-Object Drawing.Point(20,14); $l.Size=New-Object Drawing.Size(510,40)
    $list=New-Object Windows.Forms.CheckedListBox; $list.Location=New-Object Drawing.Point(20,58); $list.Size=New-Object Drawing.Size(510,200); $list.CheckOnClick=$true
    foreach($r in @(Get-DefaultDuplicateRoots)){ [void]$list.Items.Add($r,$true) }
    $add=New-Object Windows.Forms.Button; $add.Text='Add folder...'; $add.Location=New-Object Drawing.Point(20,266); $add.Size=New-Object Drawing.Size(120,30)
    $add.Add_Click({
        $fb=New-Object Windows.Forms.FolderBrowserDialog; $fb.Description='Choose a folder to search'
        if($fb.ShowDialog($d) -eq 'OK'){
            if(-not (Test-DuplicateRootAllowed $fb.SelectedPath)){ Alert 'That folder cannot be searched (a whole drive, Windows, Program Files and similar system locations are never searched).'; return }
            if($list.Items.Contains($fb.SelectedPath)){ return }
            [void]$list.Items.Add($fb.SelectedPath,$true)
        }
    }.GetNewClosure())
    $l2=New-Object Windows.Forms.Label; $l2.Text='Ignore files smaller than'; $l2.Location=New-Object Drawing.Point(20,314); $l2.AutoSize=$true
    $size=New-Object PCC.UiCombo; $size.DropDownStyle='DropDownList'; [void]$size.Items.AddRange(@('1 MB','10 MB','100 MB')); $size.SelectedIndex=0; $size.Location=New-Object Drawing.Point(190,310); $size.Width=100
    $note=New-Object Windows.Forms.Label; $note.Text='Bigger limits are faster and show only the biggest wins.'; $note.Location=New-Object Drawing.Point(20,346); $note.Size=New-Object Drawing.Size(510,24)
    $ok=New-Object Windows.Forms.Button; $ok.Text='Search'; $ok.DialogResult='OK'; $ok.Location=New-Object Drawing.Point(330,386); $ok.Size=New-Object Drawing.Size(90,34)
    $cancel=New-Object Windows.Forms.Button; $cancel.Text='Cancel'; $cancel.DialogResult='Cancel'; $cancel.Location=New-Object Drawing.Point(430,386); $cancel.Size=New-Object Drawing.Size(90,34)
    $d.AcceptButton=$ok; $d.CancelButton=$cancel; $d.Controls.AddRange(@($l,$list,$add,$l2,$size,$note,$ok,$cancel))
    try{
        if((Show-Styled $d) -ne 'OK'){ return $null }
        $roots=@(foreach($i in $list.CheckedItems){ [string]$i })
        if(-not $roots.Count){ Alert 'Tick at least one folder.'; return $null }
        @{ Roots=$roots; MinKB=([int]($size.SelectedItem -replace ' MB','')*1024) }
    } finally { $d.Dispose() }
}
function Show-KeepRuleDialog([string[]]$roots) {
    $d=New-Object Windows.Forms.Form; $d.Text='Which copy should stay?'; $d.Size=New-Object Drawing.Size(560,400); $d.StartPosition='CenterParent'; $d.Font=$font; $d.FormBorderStyle='FixedDialog'; $d.MaximizeBox=$false; $d.MinimizeBox=$false
    $l=New-Object Windows.Forms.Label; $l.Text='In every group of identical files, one copy stays. The others go to the Recycle Bin, where you can restore them.'; $l.Location=New-Object Drawing.Point(20,14); $l.Size=New-Object Drawing.Size(510,40)
    $mk={ param([string]$t,[int]$y,[bool]$chk) $r=New-Object Windows.Forms.RadioButton; $r.Text=$t; $r.Location=New-Object Drawing.Point(24,$y); $r.Size=New-Object Drawing.Size(500,24); $r.Checked=$chk; $r }
    $rOld=& $mk 'Keep the OLDEST copy (usually the original)' 62 $true
    $rNew=& $mk 'Keep the NEWEST copy' 90 $false
    $rShort=& $mk 'Keep the copy with the SHORTEST path' 118 $false
    $rFolder=& $mk 'Keep the copy in this folder when there is one (otherwise the oldest):' 146 $false
    $pick=New-Object PCC.UiCombo; $pick.DropDownStyle='DropDownList'; foreach($r in $roots){ [void]$pick.Items.Add($r) }; if($pick.Items.Count){ $pick.SelectedIndex=0 }; $pick.Location=New-Object Drawing.Point(44,174); $pick.Width=470; $pick.Enabled=$false
    $rFolder.Add_CheckedChanged({ $pick.Enabled=$rFolder.Checked }.GetNewClosure())
    $note=New-Object Windows.Forms.Label; $note.Text='Each file is compared again right before it is moved. Anything that changed since the search is left alone.'; $note.Location=New-Object Drawing.Point(20,224); $note.Size=New-Object Drawing.Size(510,40)
    $ok=New-Object Windows.Forms.Button; $ok.Text='Move extra copies'; $ok.DialogResult='OK'; $ok.Location=New-Object Drawing.Point(300,300); $ok.Size=New-Object Drawing.Size(130,34)
    $cancel=New-Object Windows.Forms.Button; $cancel.Text='Cancel'; $cancel.DialogResult='Cancel'; $cancel.Location=New-Object Drawing.Point(440,300); $cancel.Size=New-Object Drawing.Size(90,34)
    $d.AcceptButton=$ok; $d.CancelButton=$cancel; $d.Controls.AddRange(@($l,$rOld,$rNew,$rShort,$rFolder,$pick,$note,$ok,$cancel))
    try{
        if((Show-Styled $d) -ne 'OK'){ return $null }
        $rule=if($rNew.Checked){'Newest'}elseif($rShort.Checked){'ShortestPath'}elseif($rFolder.Checked -and $pick.SelectedItem){'PreferFolder'}else{'Oldest'}
        @{ Rule=$rule; Folder=$(if($rule -eq 'PreferFolder'){ [string]$pick.SelectedItem }else{ '' }) }
    } finally { $d.Dispose() }
}
function Start-DuplicateScan {
    $opt=Show-DuplicateOptions
    if(-not $opt){ return }
    $cmd='& '+(Quote-PS (Join-Path $engine 'Find-Duplicates.ps1'))
    $rootArg=(@($opt.Roots | ForEach-Object { Quote-PS $_ }) -join ',')
    $minKB=[int]$opt.MinKB
    Start-Task 'Looking for duplicate files (read-only)' ($cmd+' -Action Scan -Roots '+$rootArg+' -MinKB '+$minKB+' -ResultFolder __TASK_FOLDER__') {
        param($folder)
        $file=Join-Path $folder 'Duplicates.json'
        $d=ConvertFrom-Json -InputObject (Get-Content -LiteralPath $file -Raw)
        $groups=@($d.Groups)
        $scanned=@($d.Roots)
        if(-not $groups.Count){ Alert "No duplicate files found.`r`n`r`nChecked $([long]$d.FilesSeen) files in:`r`n$($scanned -join "`r`n")"; return }
        $top=@($groups | Sort-Object { [long]$_.Size * (@($_.Files).Count-1) } -Descending | Select-Object -First 15)
        $lines=@(foreach($g in $top){ $fs=@($g.Files); "{0} each, {1} copies:`r`n{2}" -f (Format-Size ([long]$g.Size)),$fs.Count,((@($fs | ForEach-Object { '    '+$_.Path })) -join "`r`n") })
        $text=(@("$($groups.Count) group(s) of identical files. You could free about $(Format-Size ([long]$d.WasteBytes)).",'','Largest groups:','')+$lines+@('','Next you choose which copy stays in each group. Nothing is moved until you confirm.','Hard links and files in use are never touched.')) -join "`r`n"
        $answer=Show-TextDialog 'Duplicate files' $text 'Choose which copy stays...' ''
        if(-not $answer.OK){ Set-Status 'Nothing was changed.'; return }
        $keep=Show-KeepRuleDialog $scanned
        if(-not $keep){ Set-Status 'Nothing was changed.'; return }
        $args2=' -Action Remove -GroupsFile '+(Quote-PS $file)+' -KeepRule '+$keep.Rule+' -ResultFolder __TASK_FOLDER__'
        if($keep.Folder){ $args2+=' -PreferFolder '+(Quote-PS $keep.Folder) }
        Start-Task 'Moving extra copies to the Recycle Bin' ($cmd+$args2) {
            param($f2)
            $r=ConvertFrom-Json -InputObject (Get-Content -LiteralPath (Join-Path $f2 'DuplicatesResult.json') -Raw)
            Alert "Done. $([long]$r.Moved) file(s) moved to the Recycle Bin (about $(Format-Size ([long]$r.FreedBytes))).`r`n`r`nLeft alone because they changed or were unsafe: $([long]$r.Refused).`r`nSpace is freed when you empty the Recycle Bin."
        } 'Cancelling is safe. Files already moved can be restored from the Recycle Bin.' $true
    } '' $true
}
# ---- Leftovers (report only) ---------------------------------------------------
$script:leftoverPaths=@()
# Opens only a folder that the last leftover scan listed, and only if it still exists and is not a link.
function Open-LeftoverFolder([string]$path){
    if($script:leftoverPaths -cnotcontains $path){ throw 'That folder is not in the last leftover result.' }
    $i=Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    if(-not $i -or -not $i.PSIsContainer){ throw "The folder no longer exists: $path" }
    if(Test-Link $i){ throw 'That folder is a link; open it yourself if you want to follow it.' }
    Start-Process -FilePath 'explorer.exe' -ArgumentList ('"'+$i.FullName+'"')
}
function Start-LeftoverScan {
    Start-Task 'Looking for leftover folders (report only)' ('& '+(Quote-PS (Join-Path $engine 'Find-Leftovers.ps1'))+' -ResultFolder __TASK_FOLDER__') {
        param($folder)
        $d=ConvertFrom-Json -InputObject (Get-Content -LiteralPath (Join-Path $folder 'Leftovers.json') -Raw)
        $rows=@($d.Rows)
        if(-not $rows.Count){ Alert "No leftover folders found.`r`n`r`nEvery folder in Program Files, AppData and ProgramData is either used by an installed program, belongs to Windows or a hardware vendor, or is small or recently used."; return }
        $total=[long]0; foreach($r in $rows){ $total+=[long]$r.Bytes }
        $lines=@(foreach($r in $rows){ "[{0}]  {1}   {2}`r`n    {3}`r`n    {4}" -f $r.Confidence,(Format-Size ([long]$r.Bytes)),$r.Path,$r.Where,$r.Reason })
        $text=(@("$($rows.Count) folder(s), about $(Format-Size $total) in total, that no installed program accounts for.",'','These are QUESTIONS, not verdicts. This tool never deletes anything here.','High = an earlier inventory listed a program with this name that is no longer installed.','Medium = no match, 5 MB or more, untouched for 180+ days.','','Before removing anything yourself: open the folder, look at what is inside, and make sure it is not data you still need (saved games, settings, licences).','',($lines -join "`r`n`r`n"))) -join "`r`n"
        # Report only (SAFETY.md): the result offers Open folder and Copy path, never delete.
        $spec=@{
            Hint='Select a folder to open it in File Explorer and look inside. This tool never deletes anything.'
            Columns=@('Confidence','Size','Folder','Why it is listed')
            Rows=@(foreach($r in $rows){ @{Id=[string]$r.Path;Values=@([string]$r.Confidence,(Format-Size ([long]$r.Bytes)),[string]$r.Path,[string]$r.Reason);Checked=$false;InAll=$false} })
            Actions=@(
                @{Text='Open folder';Kind='open';Needs='one';Run={ param($ids) Open-LeftoverFolder $ids[0] }}
                @{Text='Copy path';Kind='open';Needs='one';Run={ param($ids) [Windows.Forms.Clipboard]::SetText([string]$ids[0]); Set-Status 'Path copied to the clipboard.' }}
            )
        }
        $script:leftoverPaths=@($rows | ForEach-Object { [string]$_.Path })
        Show-ResultViewer 'Possible leftover folders' $text '' "$($rows.Count) possible leftover folder(s). Report only: nothing is deleted." 'warn' $spec
    } '' $true
}
# ---- Dev storage report shown as a table (read-only) ---------------------------
function Set-DevStorageGrid($data) {
    $data=@($data)
    $rows=@($data | Sort-Object { [long]$_.Bytes } -Descending | ForEach-Object {
        [pscustomobject]@{ Name=$_.Name; Kind=$_.Kind; Size=$(if($_.Exists){ Format-Size ([long]$_.Bytes) }else{ '-' }); Files=$(if($_.Exists){ [string]$_.Files }else{ '' }); Status=$_.Status; Path=$_.Path }
    })
    Fill-Grid $devToolsGrid $rows @('Name','Kind','Size','Files','Status','Path')
    $tot=[long]0; foreach($r in $data){ $tot+=[long]$r.Bytes }
    Set-Status "Development storage: $(Format-Size $tot) measured across $(@($data | Where-Object { $_.Exists }).Count) location(s). Click Refresh tools to see installed tools again."
}
function Start-DevStorageReport {
    Start-Task 'Measuring development storage (read-only)' ('& '+(Quote-PS (Join-Path $engine 'Dev-Storage.ps1'))+' -ResultFolder __TASK_FOLDER__') {
        param($folder)
        Set-DevStorageGrid (ConvertFrom-JsonArray (Get-Content -LiteralPath (Join-Path $folder 'DevStorage.json') -Raw))
    } '' $true
}
# ---- Environment check: tool installed but not visible, second copies, PATH and variable drift (read-only) ----
function Start-EnvCheck {
    Start-Task 'Checking development environment (read-only)' ('& '+(Quote-PS (Join-Path $engine 'Check-Environment.ps1'))+' -ResultFolder __TASK_FOLDER__') {
        param($folder)
        $rows=@(ConvertFrom-JsonArray (Get-Content -LiteralPath (Join-Path $folder 'EnvCheck.json') -Raw))
        Set-EnvCheckGrid $rows
        $c=Read-CheckCache 'Environment'; if($c){ $script:envRows=@($c.Rows); $script:envTime=$c.Time }
        Refresh-Home
    } '' $true
}
function Set-EnvCheckGrid($rows) {
    $rows=@($rows)
    Fill-Grid $devToolsGrid @($rows | ForEach-Object { [pscustomobject]@{Status=$_.Status;Item=$_.Item;Detail=$_.Detail;'What to do'=$_.Fix} }) @('Status','Item','Detail','What to do')
    $w=@($rows | Where-Object { $_.Status -eq 'Warning' }).Count
    Set-Status $(if($w){"Environment check: $w thing(s) worth a look. Click Refresh tools to see installed tools again."}else{'Environment check: nothing wrong found.'})
}
# ---- What each project depends on: runtimes, package managers, tools (read-only) ----
$script:depRows=$null; $script:depTime=$null; $script:depExternal=$false; $script:envRows=$null; $script:envTime=$null
# The last results are kept on disk (Logs\Checks) so they survive a restart and feed Home and Apps.
function Load-DepCache {
    if($script:depRows){ return }
    $c=Read-CheckCache 'Dependencies'
    if($c){ $script:depRows=@($c.Rows); $script:depTime=$c.Time; $script:depExternal=[bool]$c.ExternalIncluded }
}
function Load-EnvCache {
    if($script:envRows){ return }
    $c=Read-CheckCache 'Environment'
    if($c){ $script:envRows=@($c.Rows); $script:envTime=$c.Time }
}
function Start-DependencyScan {
    Start-Task 'Reading what projects depend on (read-only)' ('& '+(Quote-PS (Join-Path $engine 'List-Dependencies.ps1'))+' -ResultFolder __TASK_FOLDER__') {
        param($folder)
        Set-DependencyGrid (ConvertFrom-JsonArray (Get-Content -LiteralPath (Join-Path $folder 'Dependencies.json') -Raw))
        $c=Read-CheckCache 'Dependencies'; if($c){ $script:depTime=$c.Time; $script:depExternal=[bool]$c.ExternalIncluded }
        Show-Apps; Refresh-Home
    } '' $true
}
# Apps page: which projects use the selected program.
function Update-AppUses {
    if($softwareGrid.SelectedRows.Count -ne 1){ $appUses.Text='Select a program to see which of your projects use it.'; return }
    Load-DepCache
    if(-not $script:depRows){ $appUses.Text='Run Projects, What projects depend on, once to see which projects use each program.'; return }
    $c=$softwareGrid.SelectedRows[0].Cells
    $name=[string]$c['Name'].Value
    $users=@(Get-AppUsers $script:depRows $name ([string]$c['Location'].Value))
    $age=if($script:depTime){ " (checked $(Format-Ago $script:depTime))" }else{''}
    if($users.Count){ $appUses.Text="$name is used by: "+((@($users | ForEach-Object { "$($_.Project) [$($_.Needs)]" }) | Select-Object -Unique) -join ';  ')+$age+'.  Click Uninstall to remove the selected program.' }
    else{ $appUses.Text="No project uses $name as far as the last scan can tell$age.  Click Uninstall to remove the selected program." }
}
# Text for the uninstall confirmation: which projects would be affected.
function Get-UninstallDependencyWarning([string]$id,$app=$null) {
    try{
        $form.Cursor=[Windows.Forms.Cursors]::WaitCursor
        if($null -eq $script:appCache){ $script:appCache=@(Get-AppSnapshot | Sort-Object Name) }
        Load-DepCache
        if(-not $script:depRows -or -not $script:depTime -or ((Get-Date)-$script:depTime).TotalHours -gt 24){
            $s=Get-PccSettings; $scan=Get-DependencyScanRoots $s $false
            $rows=@(Get-ProjectDependencies -ProjectRoots $scan.Roots -DevRoot $s.DevRoot)
            Write-CheckCache 'Dependencies' $rows @{ ExternalIncluded=$false }
            $script:depRows=$rows; $script:depTime=Get-Date; $script:depExternal=$false
        }
        $apps=@(if($app){ $app }else{ Find-AppsForPackageId $script:appCache $id })
        if(-not $apps.Count){ return "(This ID could not be matched to an installed program, so project use was not checked.)`r`n`r`n" }
        $users=@(foreach($a in $apps){ Get-AppUsers $script:depRows ([string]$a.Name) ([string]$a.Location) })
        if($users.Count){
            $lines=@($users | ForEach-Object { "  - $($_.Project): $($_.Needs)" } | Select-Object -Unique)
            return "WARNING - these projects use it:`r`n$($lines -join "`r`n")`r`nRemoving it can break them. Open Dev tools, Who uses what, first if unsure.`r`n`r`n"
        }
        $extra=if($script:depExternal){''}else{' (Projects on the external drive were not checked.)'}
        "No project uses it, as far as the last scan can tell.$extra`r`n`r`n"
    }catch{ "(Project use could not be checked: $($_.Exception.Message))`r`n`r`n" }
    finally{ $form.Cursor=[Windows.Forms.Cursors]::Default }
}
# Facts about this PC plus the standing rules, for pasting into an AI assistant.
function Copy-AiEnvironmentBrief {
    Load-DepCache
    $facts=Get-AiEnvironmentFacts -DepRows @($script:depRows)
    $text=$facts+"`n`nRULES`n"+(Get-AiInstructions (Get-PccSettings).DevRoot)
    [Windows.Forms.Clipboard]::SetText($text)
    $note=if($script:depRows){''}else{"`r`n`r`nTip: run Projects, What projects depend on, first so the brief also lists what each project uses."}
    Alert "Copied. It lists where Python, uv, Node and your other tools really are on this PC, what each project uses, and your rules. Paste it at the start of a new AI session.$note"
}
function Set-DependencyGrid($rows) {
    $script:depRows=@($rows)
    $order=@{Broken=0;Missing=1;Note=2;OK=3}
    $view=@($script:depRows | Sort-Object { if($order.ContainsKey([string]$_.Status)){$order[[string]$_.Status]}else{9} },{ $_.Project },{ $_.Needs } | ForEach-Object {
        [pscustomobject]@{Project=$_.Project;Needs=$_.Needs;Detail=$_.Detail;'Provided by'=$_.ProvidedBy;Status=$_.Status} })
    Fill-Grid $devToolsGrid $view @('Project','Needs','Detail','Provided by','Status')
    $bad=@($script:depRows | Where-Object { $_.Status -eq 'Broken' -or $_.Status -eq 'Missing' }).Count
    $note=@($script:depRows | Where-Object { $_.Status -eq 'Note' }).Count
    Set-Status "Dependencies: $($script:depRows.Count) found in $(@($script:depRows | ForEach-Object { $_.Project } | Select-Object -Unique).Count) project(s); $bad broken or missing, $note worth knowing. Click Who uses what to see it the other way round."
}
function Show-DependencyUsers {
    Load-DepCache
    if(-not $script:depRows){ throw 'Click Project dependencies first.' }
    $users=@(Get-DependencyUsers $script:depRows)
    $lines=@(foreach($u in $users){
        $flag=if([int]$u.BrokenOrMissing){"   ** $($u.BrokenOrMissing) broken or missing **"}elseif([int]$u.Notes){"   ($($u.Notes) worth knowing)"}else{''}
        "$($u.Needs)  -  $($u.Projects) project(s)$flag`r`n    $($u.UsedBy)"
    })
    $text=("Each line is something your projects need, with the projects that need it. Check this before removing or changing a program.`r`n`r`n"+($lines -join "`r`n`r`n"))
    [void](Show-TextDialog 'Who uses what' $text 'Close' '')
}
# Standing instructions for AI coding agents, with this PC's development folder filled in.
function Copy-AiInstructions {
    $text=Get-AiInstructions (Get-PccSettings).DevRoot
    [Windows.Forms.Clipboard]::SetText($text)
    Alert "Copied. Paste it into your AI assistant's project rules, global instructions or the start of a new project.`r`n`r`nIt tells the assistant to keep projects under your development folder, use uv and pnpm, install nothing globally, and hand app installs to you (Apps page) so everything stays visible here."
}
# ---- Packages page ----------------------------------------------------------------
$script:pkgCache=$null
function Get-PackageCachePath { Join-Path $root 'Logs\Packages\Packages.json' }
function Load-PackageCache {
    $p=Get-PackageCachePath
    if(Test-Path -LiteralPath $p){ try{ $script:pkgCache=@(ConvertFrom-JsonArray (Get-Content -LiteralPath $p -Raw)); Show-Packages }catch{ } }
}
$script:pkgSizes=@{}
function Show-Packages {
    if($null -eq $script:pkgCache){ return }
    $term=$pkgFilter.Text.Trim(); $eco=[string]$pkgEco.SelectedItem; $scope=[string]$pkgScope.SelectedItem
    $severalOnly=([string]$pkgShow.SelectedItem -eq 'Several versions only')
    $all=@(Add-PackageStatus $script:pkgCache)
    $rows=@(foreach($r in $all){
        if($eco -ne 'All' -and [string]$r.Ecosystem -ne $eco){ continue }
        if($scope -ne 'All places' -and [string]$r.Scope -ne $scope){ continue }
        if($severalOnly -and -not [string]$r.Status){ continue }
        if($term -and ([string]$r.Name).IndexOf($term,[StringComparison]::OrdinalIgnoreCase) -lt 0 -and ([string]$r.Owner).IndexOf($term,[StringComparison]::OrdinalIgnoreCase) -lt 0){ continue }
        $f=if($r.PSObject.Properties['Folder']){[string]$r.Folder}else{''}
        $sz=if($f -and $script:pkgSizes.ContainsKey($f)){$script:pkgSizes[$f]}else{''}
        $r | Add-Member -NotePropertyName Size -NotePropertyValue $sz -PassThru
    })
    $rows=@($rows | Sort-Object { [string]$_.Ecosystem },{ [string]$_.Name },{ [string]$_.Owner })
    Fill-Grid $pkgGrid $rows @('Name','Version','Status','Size','Ecosystem','Scope','Owner','Location','Folder') 3000
    if($pkgGrid.Columns.Contains('Folder')){ $pkgGrid.Columns['Folder'].Visible=$false }
    $by=@($script:pkgCache | Group-Object { [string]$_.Ecosystem } | Sort-Object Count -Descending | ForEach-Object { "$($_.Name) $($_.Count)" })
    $several=@($all | Where-Object { [string]$_.Status } | ForEach-Object { Get-PackageKey $_ } | Sort-Object -Unique).Count
    $pkgInfo.Text="$($rows.Count) shown of $(@($script:pkgCache).Count) found  |  $($by -join ',  ')  |  $several package(s) installed at several versions"
}
function Start-PackageScan {
    Start-Task 'Reading installed packages (read-only)' ('& '+(Quote-PS (Join-Path $engine 'List-Packages.ps1'))+' -ResultFolder __TASK_FOLDER__') {
        param($folder)
        $dir=Split-Path -Parent (Get-PackageCachePath); New-Item -ItemType Directory -Path $dir -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $folder 'Packages.json') -Destination (Get-PackageCachePath) -Force
        $script:pkgCache=@(ConvertFrom-JsonArray (Get-Content -LiteralPath (Get-PackageCachePath) -Raw))
        Show-Packages
    } '' $true
}
function Open-SelectedPackageFolder {
    if($pkgGrid.SelectedRows.Count -ne 1){ throw 'Select one package first.' }
    Open-Local ([string]$pkgGrid.SelectedRows[0].Cells['Location'].Value)
}
# The package under the selected row (name + type), as a row object for the engine helpers.
function Get-SelectedPackageRow {
    if($pkgGrid.SelectedRows.Count -ne 1){ throw 'Select one package first.' }
    $c=$pkgGrid.SelectedRows[0].Cells
    [pscustomobject]@{ Ecosystem=[string]$c['Ecosystem'].Value; Name=[string]$c['Name'].Value; Version=[string]$c['Version'].Value; Scope=[string]$c['Scope'].Value; Owner=[string]$c['Owner'].Value; Location=[string]$c['Location'].Value; Folder=[string]$c['Folder'].Value }
}
function Show-PackageUsers {
    $sel=Get-SelectedPackageRow
    Show-TextDialog 'Which projects use this package' (Get-PackageUsageText $script:pkgCache $sel) | Out-Null
}
function Measure-SelectedPackage {
    $sel=Get-SelectedPackageRow
    $users=@(Get-PackageUsers $script:pkgCache $sel | Where-Object { $_.PSObject.Properties['Folder'] -and [string]$_.Folder } | Select-Object -First 60)
    if(-not $users.Count){ throw 'This list was made by an older version. Click Scan packages first.' }
    $old=$form.Cursor; $form.Cursor=[Windows.Forms.Cursors]::WaitCursor
    $total=[long]0; $partial=$false; $notes=@()
    try {
        foreach($u in $users){
            $r=Get-PackageSize $u
            $script:pkgSizes[[string]$u.Folder]=$r.Text
            $total+=$r.Bytes; if($r.Partial){ $partial=$true; if($r.Note -and $notes -notcontains $r.Note){ $notes+=$r.Note } }
        }
    } finally { $form.Cursor=$old }
    Show-Packages
    for($i=0;$i -lt $pkgGrid.Rows.Count;$i++){ if([string]$pkgGrid.Rows[$i].Cells['Name'].Value -eq $sel.Name -and [string]$pkgGrid.Rows[$i].Cells['Ecosystem'].Value -eq $sel.Ecosystem){ $pkgGrid.Rows[$i].Selected=$true; break } }
    $msg="$($sel.Name): $(Format-Size $total) in $($users.Count) place(s)"+$(if($partial){' (a lower bound: '+($notes -join ' ')+')'}else{''})+'. Shared Python/Node files may be counted once per place.'
    Set-Status $msg $(if($partial){'warn'}else{'good'})
}
function Check-PackageOnline {
    $sel=Get-SelectedPackageRow
    if(@('Python','Node') -notcontains $sel.Ecosystem){ throw "Online check works for Python and Node packages only, not $($sel.Ecosystem)." }
    $host2=if($sel.Ecosystem -eq 'Python'){'pypi.org'}else{'registry.npmjs.org'}
    if(-not (Ask "Look up the newest version of '$($sel.Name)' online?`r`n`r`nThis connects to $host2 and sends only the package name. Nothing is installed or changed.`r`n`r`nThe rest of this page never uses the network.")){ return }
    $old=$form.Cursor; $form.Cursor=[Windows.Forms.Cursors]::WaitCursor
    try { $latest=Get-LatestPackageVersion $sel.Ecosystem $sel.Name } finally { $form.Cursor=$old }
    $local=@(Get-PackageUsers $script:pkgCache $sel | Where-Object { Test-PackageInVersionScope $_ } | ForEach-Object { [string]$_.Version } | Sort-Object -Unique)
    $lines=@("Newest published version of $($sel.Name): $latest","On this PC: $(if($local.Count){$local -join ', '}else{'(no version known)'})")
    $behind=@($local | Where-Object { (Compare-PackageVersion $_ $latest) -lt 0 })
    $lines+=if($behind.Count){"Older than the newest: $($behind -join ', '). This app does not update anything; update from the project that uses it."}else{'Everything on this PC is at the newest version (or newer).'}
    Alert ($lines -join "`r`n")
}
# Update or uninstall the selected package through its own tool: preview, explicit confirmation, then verify.
function Start-PackageAction([string]$action){
    $sel=Get-SelectedPackageRow
    $plan=Get-PackageActionPlan -Row $sel -Action $action
    if(-not $plan.Supported){ Alert ("Cannot $($action.ToLower()) this package here.`r`n`r`n"+$plan.Reason); return }
    $lines=@($plan.Summary,'','The command that will run:','    '+$plan.Command)
    if($plan.WorkDir){ $lines+=@('    in folder: '+$plan.WorkDir) }
    $lines+=@('','Please note:')+@($plan.Warnings | ForEach-Object { '  - '+$_ })
    $lines+=@('','This app does not change package files itself: the tool above does the work, and the result is checked afterwards.')
    $isUn=($action -eq 'Uninstall')
    $answer=if($isUn){ Show-TextDialog 'Uninstall this package?' ($lines -join "`r`n") 'Uninstall' '' $sel.Name } else { Show-TextDialog 'Update this package?' ($lines -join "`r`n") 'Update' '' }
    if(-not $answer.OK){ Set-Status 'Nothing was changed.'; return }
    $c=$pkgGrid.SelectedRows[0].Cells
    $cmd='& '+(Quote-PS (Join-Path $engine 'Package-Action.ps1'))+' -Action '+$action+' -Ecosystem '+(Quote-PS $sel.Ecosystem)+' -Name '+(Quote-PS $sel.Name)+' -Version '+(Quote-PS $sel.Version)+' -Scope '+(Quote-PS $sel.Scope)+' -Owner '+(Quote-PS $sel.Owner)+' -Location '+(Quote-PS ([string]$c['Location'].Value))+' -Folder '+(Quote-PS $sel.Folder)+' -ResultFolder __TASK_FOLDER__'
    Start-Task "$action package $($sel.Name)" $cmd {
        param($folder)
        $r=@(ConvertFrom-JsonArray (Get-Content -LiteralPath (Join-Path $folder 'PackageAction.json') -Raw))[0]
        Alert "$($r.Outcome): $($r.Name)`r`n`r`n$($r.Detail)"
        Start-PackageScan
    } 'Cancelling is safe: the tool finishes or stops on its own. Scan again afterwards to see the real state.' $true
}
function Copy-PackageList {
    if($pkgGrid.Rows.Count -eq 0){ throw 'Nothing to copy yet. Click Scan packages first.' }
    $lines=@('Name'+"`t"+'Version'+"`t"+'Ecosystem'+"`t"+'Scope'+"`t"+'Owner')
    foreach($row in $pkgGrid.Rows){ $lines+=((@('Name','Version','Ecosystem','Scope','Owner') | ForEach-Object { [string]$row.Cells[$_].Value }) -join "`t") }
    [Windows.Forms.Clipboard]::SetText($lines -join "`r`n")
    Set-Status "Copied $($pkgGrid.Rows.Count) package(s) to the clipboard (tab-separated; paste into Excel or a chat)."
}
function Cleanup-Action([bool]$apply){
    $path=Selected-Candidate
    Assert-ExternalPath $path
    if($apply -and -not (Ask "Permanently delete this project dependency directory?`r`n`r`n$path`r`n`r`nThis bypasses the Recycle Bin. Close related apps and ensure your dependencies can be rebuilt and any unique files are backed up. The engine will revalidate the path.")){return}
    $cmd='& '+(Quote-PS (Join-Path $engine 'Cleanup-PC.ps1'))+' -Path '+(Quote-PS $path)
    if($apply){$cmd+=' -Apply -Confirm:$false -DashboardConfirmed'}
    Start-Task $(if($apply){'Cleanup deletion'}else{'Cleanup preview'}) $cmd $null '' $false $true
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
    $helpView.SelectionBackColor=if($back){$back}else{$script:T.Surface}
    $helpView.SelectionColor=$script:T.Ink
    $helpView.AppendText($text)
}
function Show-HelpSection($s){
    $script:helpCurrent=$s
    $helpView.SuspendLayout(); $helpView.Clear()
    $helpView.BackColor=$script:T.Surface
    $codeBack=$script:T.Surface2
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
    $script:status.Text='Command copied. Review it and replace example names before running it in a terminal.'
}
function Show-Help([string]$topic){
    if(-not $script:helpSections.Count){Load-Help}
    if($helpSearch.Text){$helpSearch.Text=''}
    $s=Find-HelpSection $script:helpSections $topic
    $tabs.SelectedTab=$helpTab
    if($s){ for($i=0;$i -lt $script:helpShown.Count;$i++){ if($script:helpShown[$i] -eq $s){$helpList.SelectedIndex=$i;break} } }
}
function Show-ContextHelp { $name=[string]$tabs.SelectedTab.Text; if($name -eq 'Projects' -and [string]$projectView.SelectedItem -eq 'Archives'){$name='Archives'}; Show-Help $name }
$helpList.Add_SelectedIndexChanged({ try{ if($helpList.SelectedIndex -ge 0 -and $helpList.SelectedIndex -lt $script:helpShown.Count){Show-HelpSection $script:helpShown[$helpList.SelectedIndex]} }catch{$script:status.Text=$_.Exception.Message} })
$helpSearch.Add_TextChanged({ try{ Filter-Help }catch{$script:status.Text=$_.Exception.Message} })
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
# Desktop shortcut to the windowless launcher (no console window). An existing
# PC Control Center shortcut (any name, any version) is updated in place.
function New-Shortcut {
    $desktop=[Environment]::GetFolderPath('DesktopDirectory')
    $shell=New-Object -ComObject WScript.Shell
    $launcher=Join-Path $PSScriptRoot 'PC Control Center.exe'
    $existing=@(Get-ChildItem -LiteralPath $desktop -Filter '*.lnk' -ErrorAction SilentlyContinue | Where-Object {
        $l=$shell.CreateShortcut($_.FullName); ($l.TargetPath -like '*PC Control Center.exe') -or ($l.Arguments -match 'SystemManagement\\.*Dashboard\.ps1')
    })
    $path=if($existing.Count){$existing[0].FullName}else{Join-Path $desktop 'PC Control Center.lnk'}
    if(-not (Ask "$(if($existing.Count){'Update'}else{'Create'}) the desktop shortcut so it opens this version ($appVersion)?`r`n`r`n$path")){return}
    $shortcut=$shell.CreateShortcut($path)
    if(Test-Path -LiteralPath $launcher){
        $shortcut.TargetPath=$launcher; $shortcut.Arguments=''; $shortcut.IconLocation="$launcher,0"
    } else {
        # Fallback when the launcher has not been built (Launcher\Build-Launcher.ps1): a console may flash briefly.
        $shortcut.TargetPath=Join-Path $PSHOME 'powershell.exe'
        $shortcut.Arguments='-NoLogo -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "'+(Join-Path $PSScriptRoot 'Dashboard.ps1')+'"'
    }
    $shortcut.WorkingDirectory=$PSScriptRoot; $shortcut.Description='PC Control Center - storage, projects and software management'; $shortcut.Save()
    Alert "Desktop shortcut ready: $(Split-Path -Leaf $path). The external drive is optional."
}
# Wire events only after controls and functions exist.
$pkgFilter.Add_TextChanged({ try{ Show-Packages }catch{ Set-Status $_.Exception.Message 'warn' } })
$pkgEco.Add_SelectedIndexChanged({ try{ Show-Packages }catch{ Set-Status $_.Exception.Message 'warn' } })
$pkgScope.Add_SelectedIndexChanged({ try{ Show-Packages }catch{ Set-Status $_.Exception.Message 'warn' } })
$pkgShow.Add_SelectedIndexChanged({ try{ Show-Packages }catch{ Set-Status $_.Exception.Message 'warn' } })
$tabs.Add_SelectedIndexChanged({ try{ if($tabs.SelectedTab -eq $packagesTab -and $null -eq $script:pkgCache){ Load-PackageCache; if($null -eq $script:pkgCache -and -not $env:PCC_SMOKE_RESULT){ Start-PackageScan } } }catch{ } })
$appFilter.Add_TextChanged({ try{ Show-Apps }catch{ Set-Status $_.Exception.Message 'warn' } })
$appSystem.Add_CheckedChanged({ try{ Show-Apps }catch{ Set-Status $_.Exception.Message 'warn' } })
$reportPick.Add_SelectedIndexChanged({
    try { if($script:refreshingReports){return}; if($reportPick.SelectedIndex -ge 0 -and $reportPick.SelectedIndex -lt $script:reports.Count){$script:selectedAudit=$script:reports[$reportPick.SelectedIndex].FullName;Refresh-ReportGrid} }catch{$script:status.Text=$_.Exception.Message}
})
$compareTo.Add_SelectedIndexChanged({if(-not $script:refreshingReports){Update-AuditNameInput}})
$projectView.Add_SelectedIndexChanged({try{Refresh-Projects}catch{$script:status.Text=$_.Exception.Message}})
$projectFilter.Add_TextChanged({try{Refresh-Projects}catch{$script:status.Text=$_.Exception.Message}})
$viewPick.Add_SelectedIndexChanged({try{Refresh-ReportGrid}catch{$script:status.Text=$_.Exception.Message}})
$filter.Add_TextChanged({try{Refresh-ReportGrid}catch{$script:status.Text=$_.Exception.Message}})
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
            # Live progress in the status bar: the latest line of output.
            $last=@(($message -split "`r?`n") | Where-Object { $_ -match '\S' } | Select-Object -Last 1)
            $tail=if($last.Count){ ' -  '+(($last[0] -replace '^\d\d:\d\d:\d\d\s+','').Trim()) }else{''}
            if(-not $t.Process.HasExited){ $script:status.Text="Running: $($t.Label)$tail" }
        } elseif($t.OutFile){
            $live=ConvertTo-ViewText (Read-SharedText $t.OutFile)
            if($live -and $activity.Text -ne $live){ $activity.Text=$live; $activity.SelectionStart=$activity.TextLength; $activity.ScrollToCaret() }
        }
        if($t.Process.HasExited){
            $code=$null; $outcome=$null
            if($t.Elevated){
                $message=ConvertTo-ViewText (Read-SharedText $t.OutFile)
                $mark=if(Test-Path -LiteralPath $t.Marker){ (Get-Content -LiteralPath $t.Marker -Raw).Trim() }else{ '' }
                $outcome=[pscustomobject]@{Outcome=$(switch($mark){'OK'{'Succeeded'}'FAIL'{'Failed'}default{'Unverified'}})}
                $activity.Text=$message
                $result=switch($outcome.Outcome){'Succeeded'{'SUCCEEDED (the administrator run finished without errors).'}'Failed'{'FAILED. Review the output above.'}default{'The administrator run ended without a result marker (it may have been closed). Review the output above before retrying.'}}
            }else{
                try { $t.Process.WaitForExit(); $code=$t.Process.ExitCode } catch { }
                # Read final output after the child has exited, not just the last timer tick. All of it (-Tail 0):
                # the live view shows the last 220 lines, but a result page needs the table headers at the top.
                $message=Read-TaskLog $t.Output 0; $errors=Read-TaskErrors $t.Error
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
            $t.Process.Dispose(); $script:task=$null; Set-Busy $false
            Invoke-AutoTidy
            try{Refresh-All}catch{Set-Status "Operation ended; refresh failed: $($_.Exception.Message)" 'warn'}
            $kind=if($null -eq $outcome){''}else{$outcome.Outcome}
            $short=switch($kind){'Succeeded'{"Done: $($t.Label)"}'Failed'{"Failed: $($t.Label)"}'Cancelled'{"Cancelled: $($t.Label)"}'Unverified'{"Could not verify: $($t.Label)"}default{$result}}
            Set-Status $short $(switch($kind){'Succeeded'{'good'}'Failed'{'bad'}'Unverified'{'warn'}'Cancelled'{'warn'}default{''}})
            $spec=$null; if($kind -eq 'Succeeded' -and $t.ResultActions){ try{ $spec=& $t.ResultActions $t.Folder }catch{ $spec=$null } }
            Show-ActivityFriendly $t.Label $message $(switch($kind){'Succeeded'{'good'}'Failed'{'bad'}'Cancelled'{'warn'}'Unverified'{'warn'}default{''}}) $short
            Set-ActivityResult $t.Label (ConvertTo-ViewText $message) (Get-ReportPath $message) $short $(switch($kind){'Succeeded'{'good'}'Failed'{'bad'}default{'warn'}}) $spec
            # Problems must never go unnoticed while the user is on another page.
            if($kind -in @('Failed','Unverified') -and $tabs.SelectedTab -ne $activityTab -and -not $t.ShowResult){
                if(Ask "$short`r`n`r`n$result`r`n`r`nShow the details now?"){ $tabs.SelectedTab=$activityTab }
            }
            if($kind -eq 'Succeeded' -and $t.OnSuccess){
                try{ & $t.OnSuccess $t.Folder }catch{ Alert $_.Exception.Message }
            }
            if($t.ShowResult -and $kind -ne 'Cancelled'){
                try{ Show-ResultViewer $t.Label (ConvertTo-ViewText $message) (Get-ReportPath $message) $short $(switch($kind){'Succeeded'{'good'}'Failed'{'bad'}default{'warn'}}) $spec }catch{ Alert $_.Exception.Message }
            }
        }
    }catch{$script:status.Text="Activity monitor: $($_.Exception.Message)"}
})
$form.Add_FormClosing({param($sender,$eventArgs) if($null -ne $script:task -and -not $script:task.Elevated){$eventArgs.Cancel=$true;Alert 'Something is still running. Wait until it finishes, or click Cancel in the bar at the bottom.'}})
$form.Add_KeyDown({param($sender,$e) if($e.KeyCode -eq 'F1'){ $e.Handled=$true; try{ Show-ContextHelp }catch{ $script:status.Text=$_.Exception.Message } } elseif($e.Alt -and $e.KeyCode -eq 'Left'){ $e.Handled=$true; $e.SuppressKeyPress=$true; try{ Go-Back }catch{} } })
Build-Nav @(@{Section='Overview'},'Home',@{Section='Your PC'},'Storage & reports','Cleanup','Projects','Software','Packages',@{Section='Tools'},'Scripts','Wi-Fi','Startup',@{Section='Help and settings'},'Help','Settings',@{Section='Advanced';Advanced=$true},'Audit history','Development','Dev tools','System','Activity')
Apply-AppTheme
Set-AdvancedMode ([bool]((Get-PccSettings).ShowAdvanced)) $false
$tabs.SelectedTab=$homeTab; Update-Nav
$script:navCurrent=$homeTab; Clear-NavHistory; Set-ActivityOrigin $homeTab
try { Refresh-All } catch { Set-Status "Initial refresh failed: $($_.Exception.Message)" 'bad'; Alert $script:status.Text }
try { Load-Help } catch { Set-Status "Help unavailable: $($_.Exception.Message)" 'warn' }
if($script:status.Text -eq 'Ready'){ Set-Status "Ready. Everything here is read-only until you confirm an action." }
Invoke-AutoTidy $true
$timer.Start()
# Automated UI smoke test (Tests\Smoke-Dashboard.ps1): exercises read-only
# views after the form is shown, writes a result file and closes.
$script:startTheme=$script:ThemeName
if($env:PCC_SMOKE_RESULT){
    $form.WindowState='Normal'; $form.Size=New-Object Drawing.Size(1440,920)
    $form.Add_Shown({
        $lines=New-Object 'System.Collections.Generic.List[string]'
        foreach($t in $tabs.TabPages){
            try{ $tabs.SelectedTab=$t; [Windows.Forms.Application]::DoEvents(); Show-ContextHelp; $lines.Add("HELP OK $($t.Text) -> $($script:helpCurrent.Title)") }catch{ $lines.Add("HELP FAIL $($t.Text): $($_.Exception.Message)") }
        }
        foreach($v in @('Projects','Archives')){ try{ $projectView.SelectedItem=$v; Refresh-Projects; $lines.Add("VIEW OK $v rows=$($projectsGrid.Rows.Count)") }catch{ $lines.Add("VIEW FAIL $v $($_.Exception.Message)") } }
        foreach($v in @($viewPick.Items)){ try{ $viewPick.SelectedItem=$v; $lines.Add("REPORT OK $v rows=$($reportGrid.Rows.Count)") }catch{ $lines.Add("REPORT FAIL $v $($_.Exception.Message)") } }
        try{
            $viewPick.SelectedItem='Browse folders'; Browse-To 'C:\'
            if($reportGrid.Rows.Count -eq 0){ throw [InvalidOperationException]'BROWSE-SKIP' }
            $top=[string]$reportGrid.Rows[0].Cells['Path'].Value; $topRows=$reportGrid.Rows.Count
            Browse-To $top; $inner=$reportGrid.Rows.Count; Browse-Up
            $sortKey=[double]$reportGrid.Rows[0].Cells['Size'].Tag
            $lines.Add("BROWSE OK root=$topRows rows, '$top' has $inner rows, back at '$($script:browsePath)', first size tag=$sortKey")
            if($script:browsePath -ne 'C:\'){ $lines.Add('BROWSE FAIL Up did not return to C:\') }
        }catch{ if($_.Exception.Message -eq 'BROWSE-SKIP'){ $lines.Add('BROWSE SKIP no storage check yet (fresh install)') } else { $lines.Add("BROWSE FAIL $($_.Exception.Message)") } }
        $viewPick.SelectedIndex=0
        foreach($k in @('Drives','Apps','Folders')){ try{ if($script:reports.Count -ge 2){Compare-Audits $k; $lines.Add("COMPARE OK $k rows=$($historyGrid.Rows.Count)")} }catch{ $lines.Add("COMPARE FAIL $k $($_.Exception.Message)") } }
        try{ $helpSearch.Text='pnpm store'; $lines.Add("SEARCH OK matches=$($script:helpShown.Count) cmds=$($helpCmds.Items.Count)"); $helpSearch.Text='' }catch{ $lines.Add("SEARCH FAIL $($_.Exception.Message)") }
        try{
            $lines.Add("HERO $($heroTitle.Text) | $($heroSub.Text) | button=$($heroBtn.Text)")
            Set-AdvancedMode $true $false; $advOn=@($script:pages | Where-Object { $_.Nav -and $_.Nav.Visible }).Count
            Set-AdvancedMode $false $false; $advOff=@($script:pages | Where-Object { $_.Nav -and $_.Nav.Visible }).Count
            $lines.Add("NAV simple=$advOff advanced=$advOn")
            if($advOff -ge $advOn){ $lines.Add('NAV FAIL advanced mode shows no extra pages') }
        }catch{ $lines.Add("NAV FAIL $($_.Exception.Message)") }
        try{ $tabs.SelectedTab=$softwareTab; [Windows.Forms.Application]::DoEvents(); $lines.Add("APPS OK $($appInfo.Text)"); $appFilter.Text='7-Zip'; $lines.Add("APPS FILTER rows=$($softwareGrid.Rows.Count)"); $appFilter.Text=''; $tabs.SelectedTab=$homeTab }catch{ $lines.Add("APPS FAIL $($_.Exception.Message)") }
        foreach($k in @($kpiFree,$kpiExt,$kpiProj,$kpiCheck,$kpiClean,$kpiProjSize,$kpiProjDeps)){ $lines.Add("KPI $($k.Tag.Caption.Text) = $($k.Tag.Value.Text) | $($k.Tag.Sub.Text)") }
        foreach($row in $attention.Controls){ $lines.Add("ATTENTION $(@($row.Controls | Where-Object { $_ -is [Windows.Forms.Label] })[-1].Text)") }
        foreach($ch in @(@{N='donut';C=$donutChart},@{N='line';C=$lineChart},@{N='bars';C=$barsChart},@{N='projects';C=$projChart},@{N='cleanup';C=$cleanChart})){
            $dt=$ch.C.Tag.Data; $cnt=if($null -eq $dt){'null'}elseif($dt -is [hashtable] -and $dt.ContainsKey('Items')){@($dt.Items).Count}elseif($dt -is [hashtable] -and $dt.ContainsKey('Series')){@($dt.Series).Count}else{@($dt).Count}
            $lines.Add("CHART $($ch.N) items=$cnt")
        }
        # Screenshots of every page in both themes (Tests\Smoke-Dashboard.ps1 -Screenshots).
        if($env:PCC_SMOKE_SHOTS){
            foreach($theme in @('Light','Dark')){
                try{ Switch-Theme $theme }catch{ $lines.Add("THEME FAIL $theme $($_.Exception.Message)") }
                $projectView.SelectedIndex=0
                foreach($t in $tabs.TabPages){
                    try{
                        $tabs.SelectedTab=$t; [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 150; [Windows.Forms.Application]::DoEvents()
                        $bmp=New-Object Drawing.Bitmap $form.Width,$form.Height; $form.DrawToBitmap($bmp,(New-Object Drawing.Rectangle(0,0,$form.Width,$form.Height)))
                        $safe=($t.Text -replace '[^A-Za-z]',''); $bmp.Save((Join-Path $env:PCC_SMOKE_SHOTS "$theme-$safe.png"),[Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
                        if($t -eq $settingsTab){ $settingsFlow.AutoScrollPosition=New-Object Drawing.Point(0,5000); [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 150; $bmp=New-Object Drawing.Bitmap $form.Width,$form.Height; $form.DrawToBitmap($bmp,(New-Object Drawing.Rectangle(0,0,$form.Width,$form.Height))); $bmp.Save((Join-Path $env:PCC_SMOKE_SHOTS "$theme-SettingsBottom.png"),[Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose(); $settingsFlow.AutoScrollPosition=New-Object Drawing.Point(0,0) }
                    }catch{ $lines.Add("SHOT FAIL $($t.Text) $($_.Exception.Message)") }
                }
            }
            try{ Switch-Theme $script:startTheme }catch{}
        }
        try{ $tabs.SelectedTab=$helpTab; Show-Help 'Projects'; $lines.Add("HELPTEXT $($script:helpCurrent.Title) chars=$($helpView.TextLength) commands=$($helpCmds.Items.Count)") }catch{ $lines.Add("HELPTEXT FAIL $($_.Exception.Message)") }
        try{ Set-DependencyGrid @([pscustomobject]@{Project='p';Needs='Python 3.12 (global install)';Detail='d';ProvidedBy='x';Status='Note'}); $lines.Add("DEPS OK rows=$($devToolsGrid.Rows.Count) cols=$($devToolsGrid.Columns.Count) users=$(@(Get-DependencyUsers $script:depRows).Count)") }catch{ $lines.Add("DEPS FAIL $($_.Exception.Message)") }
        try{ $script:depTime=Get-Date; $script:depRows=@([pscustomobject]@{Project='p';Needs='Node.js';Detail='d';ProvidedBy='C:\Program Files\nodejs\node.exe';Status='OK'}); $w=Get-UninstallDependencyWarning 'OpenJS.NodeJS.LTS'; Update-AppUses; Refresh-Home; $lines.Add("DEPWARN OK len=$($w.Length) first=$(($w -split "`r`n")[0])") }catch{ $lines.Add("DEPWARN FAIL $($_.Exception.Message)") }
        try{ $fp=[pscustomobject]@{Name='X';Path='C:\Development\ActiveProjects\X';TotalBytes=5MB;SourceBytes=1MB;GeneratedBytes=3MB;GitBytes=1MB;FileCount=9;GitState='Clean';ArchiveInfo='none';Keeps=@('Node.js: stays');Warnings=@('w');Blockers=@()}; $ft=Format-DeletePlan $fp; $lines.Add("DELETEPLAN OK len=$($ft.Length) button=$($deleteProjectBtn.Text)") }catch{ $lines.Add("DELETEPLAN FAIL $($_.Exception.Message)") }
        try{ Fill-Grid $softwareGrid @([pscustomobject]@{Name='Python 3.12.10 Core Interpreter (64-bit)';Version='3.12.10150.0';Location='';Type='Program';UsedBy=''}) @('Name','Version','Location','Type','UsedBy'); $softwareGrid.Rows[0].Selected=$true; $msg=''; try{ Uninstall-SelectedApp }catch{ $msg=$_.Exception.Message }; $lines.Add("UNINSTALLGUARD $(if($msg -like '*only one part*'){'OK'}else{'FAIL: '+$msg}) source=$script:uninstallSource"); Show-Apps }catch{ $lines.Add("UNINSTALLGUARD FAIL $($_.Exception.Message)") }
        try{ Set-EnvCheckGrid @([pscustomobject]@{Status='Warning';Item='x';Detail='y';Fix='z'}); $lines.Add("ENVCHECK OK rows=$($devToolsGrid.Rows.Count) cols=$($devToolsGrid.Columns.Count)") }catch{ $lines.Add("ENVCHECK FAIL $($_.Exception.Message)") }
        try{ Set-DevStorageGrid @([pscustomobject]@{Name='A'; Kind='Cache'; Bytes=5GB; Files=3; Exists=$true; Status='Measured'; Path='C:\x'},[pscustomobject]@{Name='B'; Kind='WSL'; Bytes=0; Files=0; Exists=$false; Status='Not present'; Path='C:\y'}); $lines.Add("DEVSTORAGE OK rows=$($devToolsGrid.Rows.Count) first=$($devToolsGrid.Rows[0].Cells['Name'].Value) size=$($devToolsGrid.Rows[0].Cells['Size'].Value)"); Refresh-DevTools }catch{ $lines.Add("DEVSTORAGE FAIL $($_.Exception.Message)") }
        try{ $script:pkgCache=@([pscustomobject]@{Ecosystem='Python';Name='requests';Version='2.32.0';Scope='Project';Owner='demo';Location='C:\x'},[pscustomobject]@{Ecosystem='Node';Name='@types/node';Version='20.1.0';Scope='Global';Owner='npm global';Location='C:\y'}); $tabs.SelectedTab=$packagesTab; [Windows.Forms.Application]::DoEvents(); Show-Packages; $pkgFilter.Text='req'; $lines.Add("PACKAGES OK rows=$($pkgGrid.Rows.Count) info=$($pkgInfo.Text)"); $pkgFilter.Text=''; $pkgEco.SelectedItem='Node'; $lines.Add("PACKAGES FILTER rows=$($pkgGrid.Rows.Count)"); $pkgEco.SelectedIndex=0; $script:pkgCache=$null }catch{ $lines.Add("PACKAGES FAIL $($_.Exception.Message)") }
        try{ $tabs.SelectedTab=$scriptsTab; [Windows.Forms.Application]::DoEvents(); $all=$script:scriptItems.Count; $scriptsFilter.Text='dns'; $vis=@($script:scriptItems.ToArray() | Where-Object { $_.Button.Visible }).Count; $scriptsFilter.Text=''; $back=@($script:scriptItems.ToArray() | Where-Object { $_.Button.Visible }).Count; $lines.Add("SCRIPTS OK buttons=$all filtered=$vis restored=$back"); if($all -lt 20 -or $vis -lt 1 -or $back -ne $all){ $lines.Add('SCRIPTS FAIL button counts') } }catch{ $lines.Add("SCRIPTS FAIL $($_.Exception.Message)") }
        try{ $tabs.SelectedTab=$wifiTab; [Windows.Forms.Application]::DoEvents(); Fill-Grid $wifiGrid @([pscustomobject]@{Network='Home';Status='OK';Note='x'}) @('Network','Status','Note'); $wifiGrid.Rows[0].Selected=$true; $lines.Add("WIFI OK rows=$($wifiGrid.Rows.Count) verdict=$($wifiVerdict.Text.Length) chars"); $tabs.SelectedTab=$homeTab }catch{ $lines.Add("WIFI FAIL $($_.Exception.Message)") }
        try{ $tabs.SelectedTab=$wifiTab; [Windows.Forms.Application]::DoEvents(); foreach($n in 1..12){ Add-SignalSample $script:wifiSamples @{X=(Get-Date).AddSeconds($n*2);Y=[double](40+$n*3)} 90 }; Set-ChartData $wifiChart @{Series=@(@{Name='Signal %';Points=$script:wifiSamples.ToArray()});Unit='Signal %';MinY=0;MaxY=100;TimeFormat='HH:mm:ss'}; [Windows.Forms.Application]::DoEvents(); Set-WifiLive $true; $lines.Add("LIVE OK samples=$($script:wifiSamples.Count) live=$($script:wifiLive) title=$($script:wifiChartTitle.Text)"); Set-WifiLive $false; $script:wifiSamples.Clear(); $tabs.SelectedTab=$homeTab }catch{ $lines.Add("LIVE FAIL $($_.Exception.Message)") }
        try{
            $tx="Name   Id`r`n-----------------------`r`nGit     Git.Git`r`n`r`nStatus: OK`r`nVersion: 1"
            $fw=New-ResultBrowser 'Smoke result' $tx 'good' 'Done'; $fh=New-Object Windows.Forms.Form; $fh.Controls.Add($fw); $fh.Show()
            $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.ElapsedMilliseconds -lt 5000 -and ($fw.ReadyState -ne 'Complete' -or -not $fw.Document -or -not $fw.Document.Body)){ [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 50 }
            $inner=[string]$fw.Document.Body.InnerText; $rows=$fw.Document.GetElementsByTagName('tr').Count
            $fh.Close(); $fh.Dispose()
            $lines.Add("FRIENDLY OK rows=$rows hasTitle=$($inner -match 'Smoke result') hasGit=$($inner -match 'Git.Git') hasOk=$($inner -match 'OK')")
            if($rows -lt 3 -or $inner -notmatch 'Git.Git'){ $lines.Add('FRIENDLY FAIL page did not render') }
        }catch{ $lines.Add("FRIENDLY FAIL $($_.Exception.Message)") }        try{ $tmp=Join-Path $env:TEMP 'pcc-smoke-report.html'; Set-Content -LiteralPath $tmp -Value '<html><body><h1>Smoke</h1></body></html>'; $rp=Get-ReportPath "x`r`nReport: $tmp"; $vt=ConvertTo-ViewText ("a"+[char]0+"b`nc"); $lines.Add("VIEWER OK reportPath=$($rp -eq $tmp) text=[$($vt -replace "`r`n",'|')] none=[$(Get-ReportPath 'Report: C:\nope.html')]"); if($rp -ne $tmp -or $vt -ne "ab`r`nc"){ $lines.Add('VIEWER FAIL') }; $script:smokeHtml=$tmp }catch{ $lines.Add("VIEWER FAIL $($_.Exception.Message)") }
        # Result actions (1.12.0): a viewer with a fake spec; read the grid and buttons, then close with nothing run.
        try{
            $script:smokeView=''; $script:smokeRan=$false
            $script:ViewerShownHook={ param($dlg)
              try{
                if($env:PCC_SMOKE_SHOTS){ $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.ElapsedMilliseconds -lt 2500){ [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 50 }; $dlg.TopMost=$true; [Windows.Forms.Application]::DoEvents(); $bmp=New-Object Drawing.Bitmap $dlg.Width,$dlg.Height; $gr=[Drawing.Graphics]::FromImage($bmp); $gr.CopyFromScreen($dlg.Location,[Drawing.Point]::Empty,$dlg.Size); $gr.Dispose(); $bmp.Save((Join-Path $env:PCC_SMOKE_SHOTS 'ResultActions.png'),[Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose() }
                $g=$dlg.Tag.Grid; $bs=$dlg.Tag.Buttons.ToArray()
                $before=(@($bs | ForEach-Object { "$($_.Tag.BaseText)=$($_.Enabled)" }) -join ',')
                $g.Rows[1].Cells['Pick'].Value=$true; Update-ActionButtons $dlg
                $sel=(@(Get-ActionIds $g $dlg.Tag.Spec 'selection') -join '+'); $all=(@(Get-ActionIds $g $dlg.Tag.Spec 'all') -join '+')
                $g.Rows[0].Cells['Pick'].Value=$false; $g.Rows[1].Cells['Pick'].Value=$false; Update-ActionButtons $dlg
                $none="$($bs[0].Enabled)"
                $script:task=[pscustomobject]@{Elevated=$false}; Update-ActionButtons $dlg; $busy="change=$($bs[1].Enabled) open=$($bs[2].Enabled)"; $script:task=$null
                $script:smokeView="rows=$($g.Rows.Count) cols=$($g.Columns.Count) pinnedLocked=$($g.Rows[2].Cells['Pick'].ReadOnly) before=[$before] selected=$sel all=$all emptySelectionEnabled=$none busy=[$busy] count=[$($dlg.Tag.Count.Text)] role=$($bs[0].Name)"
              }catch{ $script:smokeView="hook error: $($_.Exception.Message)" } finally { $script:task=$null; $dlg.DialogResult='Cancel'; $dlg.Close() }
            }
            $spec=@{Columns=@('Program','Installed','New version','Note');Rows=@(@{Id='A.B';Values=@('A','1','2','');Checked=$true;InAll=$true},@{Id='C.D';Values=@('C','1','2','unknown');Checked=$false;InAll=$false},@{Id='P.Q';Values=@('P','1','2','pinned');Selectable=$false;InAll=$false});Actions=@(@{Text='Update selected';Kind='change';Needs='selection';Run={ $script:smokeRan=$true }},@{Text='Update all';Kind='change';Needs='all';Run={ $script:smokeRan=$true }},(New-OpenAction 'Open Services' 'services'))}
            Show-ResultViewer 'Smoke actions' "Name Id`r`n-------`r`nA    A.B" '' 'Done' 'good' $spec
            $script:ViewerShownHook=$null
            $lines.Add("ACTIONS OK $($script:smokeView) ran=$($script:smokeRan)")
            if($script:smokeView -notmatch 'rows=3 ' -or $script:smokeView -notmatch 'selected=A\.B\+C\.D ' -or $script:smokeView -notmatch 'all=A\.B ' -or $script:smokeView -notmatch 'emptySelectionEnabled=False' -or $script:smokeView -notmatch 'busy=\[change=False open=True\]' -or $script:smokeView -notmatch 'pinnedLocked=True' -or $script:smokeView -notmatch 'role=change' -or $script:smokeRan){ $lines.Add('ACTIONS FAIL grid or buttons') }
            $u=Get-UpgradeActionSpec $env:TEMP; $lines.Add("ACTIONS SPEC missing-file=$($null -eq $u) builders=$($script:resultActionBuilders.Count)")
        }catch{ $script:ViewerShownHook=$null; $lines.Add("ACTIONS FAIL $($_.Exception.Message)") }
        # Back navigation (1.12.0).
        try{
            Set-AdvancedMode $false $false
            $tabs.SelectedTab=$homeTab; Clear-NavHistory
            $tabs.SelectedTab=$scriptsTab; $tabs.SelectedTab=$activityTab; $lab=$backButton.Text; Go-Back; $r1=$tabs.SelectedTab.Text
            $tabs.SelectedTab=$homeTab; Clear-NavHistory; $tabs.SelectedTab=$softwareTab; $tabs.SelectedTab=$helpTab; Go-Back; $r2=$tabs.SelectedTab.Text; Go-Back; $r3=$tabs.SelectedTab.Text
            Clear-NavHistory; Go-Back; $r4=$tabs.SelectedTab.Text
            Set-AdvancedMode $true $false; $tabs.SelectedTab=$homeTab; Clear-NavHistory; $tabs.SelectedTab=$historyTab; $tabs.SelectedTab=$homeTab; Set-AdvancedMode $false $false; $vis=$backButton.Visible; Go-Back; $r5=$tabs.SelectedTab.Text
            Set-ActivityOrigin $scriptsTab; $r6=$script:activityBackBtn.Text; Go-ActivityOrigin; $r7=$tabs.SelectedTab.Text; Set-ActivityOrigin $homeTab; $tabs.SelectedTab=$homeTab; Clear-NavHistory
            $lines.Add("NAVBACK OK label=[$($lab.Substring(1).Trim())] scripts-activity-back=$r1 apps-help-back=$r2 back-again=$r3 empty=$r4 hiddenSkipped=$r5 visible=$vis activity=[$r6] -> $r7")
            if($r1 -ne 'Scripts' -or $r2 -ne 'Software' -or $r3 -ne 'Home' -or $r4 -ne 'Home' -or $r5 -ne 'Home' -or $vis -or $r6 -ne 'Back to Scripts' -or $r7 -ne 'Scripts' -or $lab -notmatch 'Back to Scripts'){ $lines.Add('NAVBACK FAIL') }
        }catch{ $lines.Add("NAVBACK FAIL $($_.Exception.Message)") }
        try{ $tabs.SelectedTab=$startupTab; [Windows.Forms.Application]::DoEvents(); $lines.Add("STARTUP OK rows=$($startupGrid.Rows.Count) on=$(@($script:startupRows | Where-Object { $_.Enabled }).Count) info=$($startupInfo.Text.Substring(0,30))"); if($startupGrid.Rows.Count -lt 1){ $lines.Add('STARTUP FAIL empty') }; $tabs.SelectedTab=$homeTab }catch{ $lines.Add("STARTUP FAIL $($_.Exception.Message)") }
        try{ $wb=Get-WifiBasicInfo; $lines.Add("WIFIBASIC OK $(if($wb){"state=$($wb.State) ch=$($wb.Channel) signal=$($wb.Signal) rssi=$($wb.RssiDbm)"}else{'no adapter'})") }catch{ $lines.Add("WIFIBASIC FAIL $($_.Exception.Message)") }
        if($env:PCC_SMOKE_DIALOG_DIR){
            # Test hook: show each dialog, capture it after a moment, close it with Cancel (nothing is changed).
            $script:dlgTimer=New-Object Windows.Forms.Timer; $script:dlgTimer.Interval=700
            $script:dlgTimer.Add_Tick({ foreach($f in @([Windows.Forms.Application]::OpenForms)){ if($f -ne $form -and $f.Visible){ try{ $bmp=New-Object Drawing.Bitmap $f.Width,$f.Height; $f.DrawToBitmap($bmp,(New-Object Drawing.Rectangle(0,0,$f.Width,$f.Height))); $bmp.Save((Join-Path $env:PCC_SMOKE_DIALOG_DIR (($f.Text -replace '[^A-Za-z]','')+'.png')),[Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose() }catch{}; $f.DialogResult='Cancel'; $f.Close() } } })
            $script:dlgTimer.Start()
            foreach($fn in @('Show-DuplicateOptions','Show-ScheduleDialog','(Show-KeepRuleDialog @("C:\Users"))','(Show-ResultViewer ''Smoke text result'' ("line one"+[char]13+[char]10+"line two") '''' ''SUCCEEDED'')','(Show-ResultViewer ''Smoke html report'' ''text'' $script:smokeHtml '''')')){ try{ if($fn -like 'Show-*'){ [void](& $fn) } else { [void](Invoke-Expression $fn) }; $lines.Add("DIALOG OK $fn") }catch{ $lines.Add("DIALOG FAIL $fn $($_.Exception.Message)") } }
            $script:dlgTimer.Stop()
        }
        if($env:PCC_SMOKE_WIZARD_SHOT){ try{ Show-SetupWizard $false; $lines.Add("WIZARD OK shot=$(Test-Path -LiteralPath $env:PCC_SMOKE_WIZARD_SHOT)") }catch{ $lines.Add("WIZARD FAIL $($_.Exception.Message)") } }
        $lines.Add("STATUS $($script:status.Text)")
        [IO.File]::WriteAllLines($env:PCC_SMOKE_RESULT,$lines)
        $timer.Stop(); $form.Close()
    })
}
if(-not $env:PCC_SMOKE_RESULT -and (Test-FirstRunNeeded (Get-PccSettingsPath))){
    $form.Add_Shown({ try{ Show-SetupWizard $true }catch{ Alert "Setup could not finish: $($_.Exception.Message)" } })
}
[void]$form.ShowDialog()
$timer.Stop();$timer.Dispose();$form.Dispose()
