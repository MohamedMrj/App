# Optimize-Windows.ps1 | Windows 11 personal PCs | v1.0
# Default: preview only. Apply explicitly. No remote scripts or downloads.
# Run in Windows PowerShell 5.1 as administrator, from your own account.
[CmdletBinding(DefaultParameterSetName='Preview')]
param(
    [Parameter(ParameterSetName='Apply',Mandatory=$true)][switch]$Apply,
    [Parameter(ParameterSetName='Apply')][switch]$AllowNoRestorePoint,
    [Parameter(ParameterSetName='Preview')][Parameter(ParameterSetName='Apply')][switch]$RemoveOneDrive,
    [Parameter(ParameterSetName='Preview')][Parameter(ParameterSetName='Apply')][switch]$RemoveXbox,
    [Parameter(ParameterSetName='Preview')][Parameter(ParameterSetName='Apply')][switch]$KeepRecording,
    [Parameter(ParameterSetName='Preview')][Parameter(ParameterSetName='Apply')][switch]$KeepTeams,
    [Parameter(ParameterSetName='Rollback',Mandatory=$true)][string]$Rollback
)
$ErrorActionPreference = 'Stop'
if ($RemoveXbox -and $KeepRecording) { throw 'Choose either -RemoveXbox or -KeepRecording, not both.' }
if ($PSVersionTable.PSEdition -ne 'Desktop' -or -not [Environment]::Is64BitProcess) { throw 'Use 64-bit Windows PowerShell 5.1 (powershell.exe), not PowerShell 7.' }
$id = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($id)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Open Windows PowerShell as administrator, using your own account.' }
$os = Get-CimInstance Win32_OperatingSystem
if ([int]$os.BuildNumber -lt 22000 -or $os.ProductType -ne 1) { throw 'This script is for Windows 11 client PCs only.' }
$computer = Get-CimInstance Win32_ComputerSystem
if ($computer.PartOfDomain) { throw 'Domain-joined computer detected. Do not run this on a managed PC.' }
$root = Join-Path $env:LOCALAPPDATA 'WindowsOptimization'
$run = Join-Path $root ((Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0,6))
New-Item -ItemType Directory -Path $run -Force | Out-Null
$log = Join-Path $run 'Run.log'
$script:failures = 0
function Log([string]$Message,[string]$Level='INFO') {
    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'HH:mm:ss'),$Level,$Message
    Add-Content -LiteralPath $log -Value $line -Encoding UTF8
    if ($Level -eq 'ERROR') { $script:failures++; Write-Host $line -ForegroundColor Red }
    elseif ($Level -eq 'WARN') { Write-Host $line -ForegroundColor Yellow }
    else { Write-Host $line }
}
function Reg([string]$Path,[string]$Name,[int]$Value,[string]$Label) {
    [pscustomobject]@{Path=$Path;Name=$Name;Value=$Value;Label=$Label}
}
function Run-Exe([string]$File,[string[]]$Arguments) {
    $output = & $File @Arguments 2>&1
    $code = $LASTEXITCODE
    foreach ($line in $output) { Log ([string]$line) }
    if ($code -ne 0) { throw "$File returned exit code $code" }
}
function Get-ActivePowerPlan {
    $result = & powercfg.exe /getactivescheme
    if ($LASTEXITCODE -ne 0) { throw 'Cannot read active power plan.' }
    $match = [regex]::Match(($result -join ' '),'[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}')
    if (-not $match.Success) { throw 'Cannot identify active power plan.' }
    $match.Value
}
Log "Windows build $($os.BuildNumber); account $($id.Name); logs $run"
Log 'Use only on a personally owned, unmanaged PC. User settings affect the account running this script.'

if ($PSCmdlet.ParameterSetName -eq 'Rollback') {
    $backup = Import-Clixml -LiteralPath $Rollback
    if ($backup.Schema -ne 1 -or $backup.UserSid -ne $id.User.Value -or $backup.Computer -ne $env:COMPUTERNAME) { throw 'Backup must belong to this computer and Windows account.' }
    foreach ($entry in $backup.Registry) {
        try {
            if ($entry.Exists) {
                if (-not (Test-Path -LiteralPath $entry.Path)) { New-Item -Path $entry.Path -Force | Out-Null }
                $oldValue = switch ($entry.Kind) {
                    'DWord' { [int]$entry.OldValue; break }
                    'QWord' { [long]$entry.OldValue; break }
                    'Binary' { ,([byte[]]$entry.OldValue); break }
                    'MultiString' { ,([string[]]$entry.OldValue); break }
                    default { [string]$entry.OldValue }
                }
                New-ItemProperty -LiteralPath $entry.Path -Name $entry.Name -Value $oldValue -PropertyType $entry.Kind -Force | Out-Null
            } elseif (Test-Path -LiteralPath $entry.Path) {
                $key = Get-Item -LiteralPath $entry.Path
                if ($key.GetValueNames() -contains $entry.Name) { Remove-ItemProperty -LiteralPath $entry.Path -Name $entry.Name }
            }
            Log "Restored $($entry.Path) / $($entry.Name)"
        } catch { Log "Rollback failed for $($entry.Name): $_" 'ERROR' }
    }
    try { Run-Exe 'powercfg.exe' @('/setactive',[string]$backup.PowerPlan) } catch { Log "Power plan rollback failed: $_" 'ERROR' }
    Log 'Registry and power plan rollback finished. Removed apps are NOT restored by this operation. Reinstall them from Store or use System Restore.' 'WARN'
    Log "Errors: $script:failures. Restart manually."
    return
}

$apps = @(
    'Microsoft.Copilot','Microsoft.MicrosoftOfficeHub','Microsoft.OutlookForWindows',
    'Microsoft.Todos','Clipchamp.Clipchamp','Microsoft.BingNews','Microsoft.BingWeather',
    'Microsoft.MicrosoftSolitaireCollection','MicrosoftCorporationII.MicrosoftFamily',
    'Microsoft.YourPhone','Microsoft.WindowsFeedbackHub','Microsoft.WindowsMaps',
    'Microsoft.People','Microsoft.Getstarted','Microsoft.GetHelp','Microsoft.549981C3F5F10',
    'Microsoft.SkypeApp','Microsoft.ZuneMusic','Microsoft.ZuneVideo','Microsoft.Windows.DevHome',
    'Microsoft.MicrosoftJournal','Microsoft.PowerAutomateDesktop','Microsoft.MixedReality.Portal',
    'Microsoft.BingFinance','Microsoft.BingSports','Microsoft.BingFoodAndDrink',
    'Microsoft.BingHealthAndFitness','Microsoft.BingTravel','Microsoft.3DBuilder',
    'Microsoft.Microsoft3DViewer','Microsoft.Print3D','Disney.37853FC22B2CE',
    'SpotifyAB.SpotifyMusic','king.com.CandyCrushSaga','king.com.CandyCrushFriends',
    'Facebook.Facebook','BytedancePte.Ltd.TikTok','AmazonVideo.PrimeVideo',
    '4DF9E0F8.Netflix','Instagram.Instagram'
)
if (-not $KeepTeams) { $apps += @('MicrosoftTeams','MSTeams') }
if ($RemoveXbox) { $apps += @('Microsoft.GamingApp','Microsoft.XboxGamingOverlay','Microsoft.XboxGameOverlay','Microsoft.Xbox.TCUI','Microsoft.XboxSpeechToTextOverlay') }
# Exact names only. No wildcards or broad removal of Microsoft packages.
$cu = 'HKCU:\Software\Microsoft\Windows\CurrentVersion'
$lm = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows'
$settings = @(
    (Reg "$cu\AdvertisingInfo" 'Enabled' 0 'Advertising ID off')
    (Reg "$lm\AdvertisingInfo" 'DisabledByGroupPolicy' 1 'Disable advertising ID policy')
    (Reg "$cu\Privacy" 'TailoredExperiencesWithDiagnosticDataEnabled' 0 'Personalized offers off')
    (Reg 'HKCU:\Software\Policies\Microsoft\Windows\CloudContent' 'DisableTailoredExperiencesWithDiagnosticData' 1 'No diagnostic-based offers')
    (Reg "$lm\CloudContent" 'DisableWindowsConsumerFeatures' 1 'Consumer suggestions policy')
    (Reg "$lm\DataCollection" 'AllowTelemetry' 1 'Required diagnostic data only, where supported')
    (Reg 'HKCU:\Software\Microsoft\Siuf\Rules' 'NumberOfSIUFInPeriod' 0 'Feedback prompts off')
    (Reg 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' 'DisableSearchBoxSuggestions' 1 'Bing suggestions off')
    (Reg 'HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot' 'TurnOffWindowsCopilot' 1 'Legacy Copilot integration off')
    (Reg "$cu\Explorer\Advanced" 'TaskbarDa' 0 'Hide Widgets')
    (Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh' 'AllowNewsAndInterests' 0 'Disable Widgets policy')
    (Reg "$cu\Explorer\Advanced" 'ShowCopilotButton' 0 'Hide legacy Copilot taskbar button')
    (Reg "$cu\Explorer\Advanced" 'ShowSyncProviderNotifications' 0 'File Explorer promotions off')
    (Reg "$cu\Explorer\Advanced" 'Start_IrisRecommendations' 0 'Start recommendations off where supported')
    (Reg "$cu\Explorer\Advanced" 'Start_AccountNotifications' 0 'Start account prompts off')
    (Reg "$cu\UserProfileEngagement" 'ScoobeSystemSettingEnabled' 0 'Finish setting up PC prompts off')
    (Reg "$cu\ContentDeliveryManager" 'SilentInstalledAppsEnabled' 0 'Suggested apps auto-install off')
    (Reg "$cu\ContentDeliveryManager" 'SoftLandingEnabled' 0 'Windows tips off')
    (Reg "$cu\ContentDeliveryManager" 'SystemPaneSuggestionsEnabled' 0 'Start suggestions off')
    (Reg "$cu\ContentDeliveryManager" 'RotatingLockScreenEnabled' 0 'Lock screen rotating content off')
    (Reg "$cu\ContentDeliveryManager" 'RotatingLockScreenOverlayEnabled' 0 'Lock screen tips off')
    (Reg 'HKCU:\Software\Policies\Microsoft\Windows\CloudContent' 'DisableWindowsSpotlightFeatures' 1 'Spotlight off where supported')
    (Reg "$lm\DeliveryOptimization" 'DODownloadMode' 0 'Windows updates without peer-to-peer sharing')
    (Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'StartupBoostEnabled' 0 'Edge startup boost off')
    (Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'BackgroundModeEnabled' 0 'Edge background mode off')
    (Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'HubsSidebarEnabled' 0 'Edge sidebar off where supported')
    (Reg "$cu\Themes\Personalize" 'EnableTransparency' 0 'Transparency off')
    (Reg "$cu\Explorer\Advanced" 'TaskbarAnimations' 0 'Taskbar animations off')
    (Reg 'HKCU:\Control Panel\Desktop\WindowMetrics' 'MinAnimate' 0 'Window animations off')
    (Reg 'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled' 1 'Game Mode on')
    (Reg 'HKCU:\Software\Microsoft\GameBar' 'AllowAutoGameMode' 1 'Game Mode allowed')
)
# MinAnimate is REG_SZ on Windows. Set its type explicitly below.
foreach ($setting in $settings) {
    $kind = if ($setting.Name -eq 'MinAnimate') { 'String' } else { 'DWord' }
    $setting | Add-Member -NotePropertyName Kind -NotePropertyValue $kind
}
foreach ($n in @('310093','338388','338389','338393','353694','353696','353698')) {
    $s = Reg "$cu\ContentDeliveryManager" "SubscribedContent-${n}Enabled" 0 'Suggestions and promotional content off'
    $s | Add-Member -NotePropertyName Kind -NotePropertyValue 'DWord'
    $settings += $s
}
if (-not $KeepRecording) {
    foreach ($s in @((Reg "$cu\GameDVR" 'AppCaptureEnabled' 0 'Game capture off'),(Reg 'HKCU:\System\GameConfigStore' 'GameDVR_Enabled' 0 'Game DVR off'))) {
        $s | Add-Member -NotePropertyName Kind -NotePropertyValue 'DWord'; $settings += $s
    }
}
# Keep Recall feature itself intact; disable saving snapshots where policy applies.
$s = Reg "$lm\WindowsAI" 'DisableAIDataAnalysis' 1 'Disable Recall snapshots where supported'
$s | Add-Member -NotePropertyName Kind -NotePropertyValue 'DWord'; $settings += $s

$installed = @(Get-AppxPackage | Where-Object { $_.Name -in $apps -and -not $_.IsFramework -and -not $_.NonRemovable })
$provisioned = @(Get-AppxProvisionedPackage -Online | Where-Object { $_.DisplayName -in $apps })
$installed | Select-Object Name,PackageFullName | Export-Csv (Join-Path $run 'InstalledApps.csv') -NoTypeInformation -Encoding UTF8
$provisioned | Select-Object DisplayName,PackageName | Export-Csv (Join-Path $run 'ProvisionedApps.csv') -NoTypeInformation -Encoding UTF8
$settings | Export-Csv (Join-Path $run 'PlannedSettings.csv') -NoTypeInformation -Encoding UTF8
Log "App packages for current user: $($installed.Count); provisioned packages for future users: $($provisioned.Count); settings: $($settings.Count)"
foreach ($app in $installed) { Log "Remove current-user app: $($app.Name)" }
foreach ($app in $provisioned) { Log "Deprovision: $($app.DisplayName)" }
foreach ($setting in $settings) { Log "Configure: $($setting.Label) [$($setting.Name)=$($setting.Value)]" }
Log 'Power plan: Balanced. No changes to HAGS, pagefile, BIOS, system services, updates, Defender, firewall or virtualization.'
if ($RemoveOneDrive) { Log 'OneDrive uninstall requested: uses local winget. Confirm synced files are backed up and locally accessible first.' 'WARN' }
else { Log 'OneDrive preserved. Add -RemoveOneDrive only if you do not use synchronization.' }
if (-not $RemoveXbox) { Log 'Xbox app/Game Pass/Game Bar preserved (recording disabled unless -KeepRecording). Add -RemoveXbox to remove selected gaming apps.' }
if (-not $Apply) { Log 'PREVIEW COMPLETE. No system settings or app packages changed. Add -Apply to execute.'; return }

if ($RemoveOneDrive) {
    $answer = Read-Host 'OneDrive removal may interrupt sync. Verify your backup and type REMOVE to proceed'
    if ($answer -cne 'REMOVE') { throw 'Cancelled before system changes.' }
}
# Preserve exact original registry values and active power scheme before making changes.
$registryBackup = foreach ($setting in $settings) {
    $exists = $false; $old = $null; $kind = $null
    if (Test-Path -LiteralPath $setting.Path) {
        $key = Get-Item -LiteralPath $setting.Path
        $exists = $key.GetValueNames() -contains $setting.Name
        if ($exists) {
            $old = $key.GetValue($setting.Name,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            $kind = [string]$key.GetValueKind($setting.Name)
        }
    }
    [pscustomobject]@{Path=$setting.Path;Name=$setting.Name;Exists=$exists;OldValue=$old;Kind=$kind}
}
$backupFile = Join-Path $run 'RegistryBackup.clixml'
[pscustomobject]@{Schema=1;UserSid=$id.User.Value;Computer=$env:COMPUTERNAME;Registry=@($registryBackup);PowerPlan=(Get-ActivePowerPlan)} | Export-Clixml -LiteralPath $backupFile -Depth 6
Log "Backup saved: $backupFile"
try {
    Enable-ComputerRestore -Drive "$($env:SystemDrive)\" -ErrorAction Stop
    $before = @(Get-ComputerRestorePoint -ErrorAction SilentlyContinue | Select-Object -ExpandProperty SequenceNumber)
    Checkpoint-Computer -Description 'Before Windows Optimization' -RestorePointType MODIFY_SETTINGS -ErrorAction Stop
    $new = @(Get-ComputerRestorePoint -ErrorAction Stop | Where-Object { $_.SequenceNumber -notin $before -and $_.Description -eq 'Before Windows Optimization' })
    if ($new.Count -eq 0) { throw 'No new restore point was verified (Windows may limit creation frequency).' }
    Log "Restore point verified: $($new[-1].SequenceNumber)"
} catch {
    Log "Could not verify a new restore point: $_" 'WARN'
    if (-not $AllowNoRestorePoint) { throw 'Stopped before optimization. Enable System Protection or create a restore point manually; only then consider -AllowNoRestorePoint.' }
    Log 'Proceeding without verified new restore point by explicit override.' 'WARN'
}
foreach ($setting in $settings) {
    try {
        if (-not (Test-Path -LiteralPath $setting.Path)) { New-Item -Path $setting.Path -Force | Out-Null }
        $value = if ($setting.Kind -eq 'String') { [string]$setting.Value } else { [int]$setting.Value }
        New-ItemProperty -LiteralPath $setting.Path -Name $setting.Name -Value $value -PropertyType $setting.Kind -Force | Out-Null
        Log "Configured $($setting.Label)"
    } catch { Log "Failed $($setting.Name): $_" 'ERROR' }
}
# Remove only listed app packages, never dependencies or system components.
foreach ($app in $installed) {
    try { Remove-AppxPackage -Package $app.PackageFullName -ErrorAction Stop; Log "Removed $($app.Name)" }
    catch { Log "Failed to remove $($app.Name): $_" 'ERROR' }
}
foreach ($app in $provisioned) {
    try { Remove-AppxProvisionedPackage -Online -PackageName $app.PackageName -ErrorAction Stop | Out-Null; Log "Deprovisioned $($app.DisplayName)" }
    catch { Log "Failed to deprovision $($app.DisplayName): $_" 'ERROR' }
}
if ($RemoveOneDrive) {
    try {
        $winget = Get-Command winget.exe -ErrorAction Stop
        Run-Exe $winget.Source @('uninstall','--id','Microsoft.OneDrive','--exact','--source','winget','--disable-interactivity')
        Log 'OneDrive uninstall command succeeded. No OneDrive folders were explicitly deleted.'
    } catch { Log "OneDrive uninstall failed or not installed: $_. Check Settings > Apps > Installed apps." 'ERROR' }
}
try { Run-Exe 'powercfg.exe' @('/setactive','381b4222-f694-41f0-9685-ff5bb260df2e'); Log 'Balanced power plan activated.' } catch { Log "Power plan failed: $_" 'ERROR' }
Log "FINISHED. Errors: $script:failures. Review log: $log"
Log "Rollback registry and power plan: .\Optimize-Windows.ps1 -Rollback `"$backupFile`""
Log 'Reinstall removed apps from Microsoft Store or use System Restore if needed. No automatic reboot. Restart manually.'
Log 'Some registry settings are Windows-build/edition dependent; successful writes do not guarantee that the OS honors the setting.' 'WARN'
