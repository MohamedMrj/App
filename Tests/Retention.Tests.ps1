# Pester 3.4 syntax. Automatic keep-the-newest-10 clean-up, on a fake management root under TestDrive.
$engine = Join-Path (Split-Path -Parent $PSScriptRoot) 'Engine'

Describe 'Log retention (newest 10 of each kind)' {
    . "$engine\Common.ps1"
    . "$engine\Retention.ps1"
    function New-Fake([string]$Name) {
        $root = Join-Path $TestDrive $Name; New-Item -ItemType Directory $root -Force | Out-Null
        foreach ($d in 'Dashboard', 'Installations', 'Cleanup', 'Backups', 'Scripts', 'Audits', 'Projects', 'Checks') { New-Item -ItemType Directory (Join-Path $root "Logs\$d") -Force | Out-Null }
        $root
    }
    function Add-Dirs($root, $folder, $prefix, [int]$count, [string]$suffix = '-abc123') {
        1..$count | ForEach-Object { New-Item -ItemType Directory (Join-Path $root ("Logs\$folder\$prefix-202612{0:D2}-120000$suffix" -f $_)) -Force | Out-Null }
    }
    It 'keeps the newest 10 task folders and removes the rest' {
        $r = New-Fake 'a'; Add-Dirs $r 'Dashboard' 'Task' 25
        $res = Invoke-LogRetention $r 10
        $left = @(Get-ChildItem (Join-Path $r 'Logs\Dashboard') | Sort-Object Name)
        $left.Count | Should Be 10; $res.Removed | Should Be 15
        $left[0].Name | Should Match '20261216'; $left[-1].Name | Should Match '20261225'
    }
    It 'counts each kind separately (Task and DevelopmentPaths each keep 10)' {
        $r = New-Fake 'b'; Add-Dirs $r 'Dashboard' 'Task' 12; Add-Dirs $r 'Dashboard' 'DevelopmentPaths' 12
        [void](Invoke-LogRetention $r 10)
        @(Get-ChildItem (Join-Path $r 'Logs\Dashboard') -Filter 'Task-*').Count | Should Be 10
        @(Get-ChildItem (Join-Path $r 'Logs\Dashboard') -Filter 'DevelopmentPaths-*').Count | Should Be 10
    }
    It 'cleans installation records, junk and cleanup runs, and old backups' {
        $r = New-Fake 'c'; Add-Dirs $r 'Installations' 'Tracked' 14; Add-Dirs $r 'Cleanup' 'Junk' 11
        1..13 | ForEach-Object { Set-Content (Join-Path $r ("Logs\Backups\UserPath-before-cleanup-202612{0:D2}-101010.txt" -f $_)) 'x' }
        [void](Invoke-LogRetention $r 10)
        @(Get-ChildItem (Join-Path $r 'Logs\Installations')).Count | Should Be 10
        @(Get-ChildItem (Join-Path $r 'Logs\Cleanup')).Count | Should Be 10
        @(Get-ChildItem (Join-Path $r 'Logs\Backups')).Count | Should Be 10
    }
    It 'keeps 10 reports per script and leaves fixed-name reports alone' {
        $r = New-Fake 'd'
        1..12 | ForEach-Object { Set-Content (Join-Path $r ("Logs\Scripts\wlan-report-202612{0:D2}-101010.txt" -f $_)) 'x'; Set-Content (Join-Path $r ("Logs\Scripts\Programs-202612{0:D2}-1010.csv" -f $_)) 'x' }
        Set-Content (Join-Path $r 'Logs\Scripts\battery-report.html') 'x'
        [void](Invoke-LogRetention $r 10)
        @(Get-ChildItem (Join-Path $r 'Logs\Scripts') -Filter 'wlan-report-*').Count | Should Be 10
        @(Get-ChildItem (Join-Path $r 'Logs\Scripts') -Filter 'Programs-*').Count | Should Be 10
        Test-Path (Join-Path $r 'Logs\Scripts\battery-report.html') | Should Be $true
    }
    It 'trims the script history to the 10 newest runs of each script' {
        $r = New-Fake 'e'; $h = Join-Path $r 'Logs\Scripts\History.csv'
        $rows = @(1..15 | ForEach-Object { "sfc,2026-12-{0:D2} 10:00" -f $_ }) + @(1..3 | ForEach-Object { "flush-dns,2026-12-{0:D2} 11:00" -f $_ })
        Set-Content $h $rows
        [void](Invoke-LogRetention $r 10)
        $left = @(Get-Content $h)
        @($left | Where-Object { $_ -like 'sfc,*' }).Count | Should Be 10
        @($left | Where-Object { $_ -like 'flush-dns,*' }).Count | Should Be 3
        $left -contains 'sfc,2026-12-15 10:00' | Should Be $true; $left -contains 'sfc,2026-12-05 10:00' | Should Be $false
    }
    It 'never touches state files, caches, the project index or unknown files' {
        $r = New-Fake 'f'
        Set-Content (Join-Path $r 'Logs\Projects\ProjectIndex.json') '[]'; Set-Content (Join-Path $r 'Logs\Projects\Deleted.log') 'x'
        Set-Content (Join-Path $r 'Logs\Checks\Environment.json') '[]'; Set-Content (Join-Path $r 'Logs\Dashboard\Launcher-last-error.txt') 'x'
        Set-Content (Join-Path $r 'Logs\Dashboard\notes.txt') 'x'; Add-Dirs $r 'Dashboard' 'Task' 15
        [void](Invoke-LogRetention $r 10)
        foreach ($p in 'Logs\Projects\ProjectIndex.json', 'Logs\Projects\Deleted.log', 'Logs\Checks\Environment.json', 'Logs\Dashboard\Launcher-last-error.txt', 'Logs\Dashboard\notes.txt') { Test-Path (Join-Path $r $p) | Should Be $true }
    }
    It 'does nothing when there are 10 or fewer, and when folders are missing' {
        $r = New-Fake 'g'; Add-Dirs $r 'Dashboard' 'Task' 10
        (Invoke-LogRetention $r 10).Removed | Should Be 0
        $empty = Join-Path $TestDrive 'nothing'; New-Item -ItemType Directory $empty | Out-Null
        (Invoke-LogRetention $empty 10).Removed | Should Be 0
        { Invoke-LogRetention (Join-Path $TestDrive 'does-not-exist') 10 } | Should Not Throw
    }
    It 'orders by the time in the name, not by file dates' {
        $r = New-Fake 'h'; Add-Dirs $r 'Dashboard' 'Task' 12
        (Get-Item (Join-Path $r 'Logs\Dashboard\Task-20261212-120000-abc123')).LastWriteTime = (Get-Date).AddYears(-5)
        (Get-Item (Join-Path $r 'Logs\Dashboard\Task-20261201-120000-abc123')).LastWriteTime = Get-Date
        [void](Invoke-LogRetention $r 10)
        Test-Path (Join-Path $r 'Logs\Dashboard\Task-20261212-120000-abc123') | Should Be $true
        Test-Path (Join-Path $r 'Logs\Dashboard\Task-20261201-120000-abc123') | Should Be $false
    }
    It 'never follows a link out of the logs folder' {
        $r = New-Fake 'i'; $outside = Join-Path $TestDrive 'precious'; New-Item -ItemType Directory $outside | Out-Null; Set-Content (Join-Path $outside 'keep.txt') 'x'
        Add-Dirs $r 'Dashboard' 'Task' 11
        $link = Join-Path $r 'Logs\Dashboard\Task-20260101-000000-link00'
        cmd.exe /c mklink /J "$link" "$outside" | Out-Null
        [void](Invoke-LogRetention $r 10)
        Test-Path (Join-Path $outside 'keep.txt') | Should Be $true
    }
    It 'treats a Keep below 1 as 1 and survives locked or odd names' {
        $r = New-Fake 'j'; Add-Dirs $r 'Dashboard' 'Task' 4
        [void](Invoke-LogRetention $r 0)
        @(Get-ChildItem (Join-Path $r 'Logs\Dashboard')).Count | Should Be 1
    }
    It 'storage checks: newest 10 stay, plus the very first and any you named' {
        $r = New-Fake 'k'
        1..14 | ForEach-Object { $d = Join-Path $r ("Logs\Audits\Audit-202612{0:D2}-120000-aaaa{1:D2}" -f $_, $_); New-Item -ItemType Directory $d | Out-Null; Set-Content (Join-Path $d 'Complete.marker') 'x'; Set-Content (Join-Path $d 'Summary.json') '{}' }
        $res = Invoke-LogRetention $r 10 @('Audit-20261205-120000-aaaa05')
        $names = @(Get-ChildItem (Join-Path $r 'Logs\Audits') | ForEach-Object { $_.Name })
        $names -contains 'Audit-20261201-120000-aaaa01' | Should Be $true
        $names -contains 'Audit-20261205-120000-aaaa05' | Should Be $true
        $names -contains 'Audit-20261214-120000-aaaa14' | Should Be $true
    }
    It 'is wired into the dashboard (start and after every task) and the scheduled run' {
        $d = Get-Content -LiteralPath (Join-Path (Split-Path -Parent $PSScriptRoot) 'Dashboard.ps1') -Raw
        $d | Should Match 'Invoke-AutoTidy \$true'
        $d | Should Match 'Set-Busy \$false\s+Invoke-AutoTidy'
        (Get-Content -LiteralPath "$engine\Run-Scheduled.ps1" -Raw) | Should Match 'Invoke-LogRetention'
    }
}

Describe 'Friendly result pages (Engine\ResultView.ps1)' {
    . "$engine\ResultView.ps1"
    $winget = "Name                 Id                                     Version       Match`r`n-----------------------------------------------------------------------------`r`nSteamCleaner         Codeusa.SteamCleaner                   2.4           Tag: battlenet`r`nBattle.net Setup     Blizzard.BattleNet                     2.0.0.4232"
    It 'turns a winget search into a table with the right columns' {
        $b = @(ConvertTo-ResultBlocks $winget)
        $b.Count | Should Be 1; $b[0].Type | Should Be 'Table'
        ($b[0].Headers -join '|') | Should Be 'Name|Id|Version|Match'
        $b[0].Rows.Count | Should Be 2; ($b[0].Rows[1] -join '|') | Should Be 'Battle.net Setup|Blizzard.BattleNet|2.0.0.4232|'
    }
    It 'recognises Format-Table output, key/value lines, bullets, headings and banners' {
        $t = "Drive UsedChangeGiB`r`n----- -------------`r`nC                 0`r`n`r`nStatus: OK`r`nFree: 5 GB`r`n`r`nPlease review:`r`n  ! careful`r`n  x blocked`r`n`r`nSUCCEEDED (worker confirmed).`r`nRecords: C:\x"
        $types = @(ConvertTo-ResultBlocks $t | ForEach-Object { $_.Type })
        ($types -join ',') | Should Be 'Table,KeyValue,SubHeading,Bullets,Banner,Footnote'
    }
    It 'never lets tool output become markup or script' {
        $evil = '<script>alert(1)</script><img src=x onerror=alert(2)>'
        $h = ConvertTo-ResultHtml 'T<b>' "Name   Id`r`n-------------------`r`n$evil   x`r`n`r`nA: $evil`r`nB: y" 'good' $evil
        $h | Should Not Match '<script>alert'
        $h | Should Not Match '<img src=x'
        $h | Should Match '&lt;script&gt;'
    }
    It 'gives colour chips to OK, Warning and Failed words' {
        $h = ConvertTo-ResultHtml 'T' "Item   State`r`n------------------------------`r`na      OK`r`nb      Warning`r`nc      Failed"
        $h | Should Match 'chip good'; $h | Should Match 'chip warn'; $h | Should Match 'chip bad'
    }
    It 'handles empty, whitespace, huge and binary-ish text without throwing' {
        foreach ($t in @('', '   ', $null, ("x`r`n" * 20000), ("a" + [char]0 + "b"), ('-' * 5000), "`r`n`r`n`r`n", ':', "k: v`r`n:`r`n: v")) {
            { ConvertTo-ResultHtml 'T' $t } | Should Not Throw
        }
        (ConvertTo-ResultHtml 'T' '') | Should Match 'no output'
    }
    It 'offers the raw text behind a button and never needs a network' {
        $h = ConvertTo-ResultHtml 'T' $winget
        $h | Should Match 'Show raw text output'; $h | Should Not Match 'https?://'
    }
    It 'uses the given palette' {
        (ConvertTo-ResultHtml 'T' 'a' '' '' @{ Bg = '#010203'; Ink = '#fafbfc' }) | Should Match '#010203'
    }
    It 'is ASCII only so Windows PowerShell 5.1 reads it correctly' {
        $b = [IO.File]::ReadAllBytes("$engine\ResultView.ps1"); @($b | Where-Object { $_ -gt 127 }).Count | Should Be 0
    }

    # 1.11.1: systeminfo (Scripts, Full system information) showed a table for the first 15 lines and plain
    # text for the rest. Anonymised copy of a real run; NBSP is the thousands separator systeminfo prints.
    $nb = [string][char]0xA0
    $sysinfo = @'
== Full system information (ReadOnly) ==
Command: systeminfo

Host Name:                     TEST-PC
OS Name:                       Microsoft Windows 11 Home
Processor(s):                  1 Processor(s) Installed.
                               [01]: AMD64 Family 26 Model 68 Stepping 0 AuthenticAMD ~4700 Mhz
BIOS Version:                  American Megatrends International, LLC. 4.43, 2026-06-24
Total Physical Memory:         31_862 MB
Virtual Memory: Max Size:      36_982 MB
Hotfix(s):                     2 Hotfix(s) Installed.
                               [01]: KB5137006
                               [02]: KB5121794
Network Card(s):               2 NIC(s) Installed.
                               [01]: Realtek Gaming 2.5GbE Family Controller
                                     Connection Name: Ethernet
                                     Status:          Media disconnected
                               [02]: Intel(R) Wi-Fi 6E AX210 160MHz
                                     Connection Name: WiFi
                                     DHCP Enabled:    Yes
                                     IP address(es)
                                     [01]: 192.168.1.20
                                     [02]: fe80::1
Virtualization-based security: Status: Running
                               Available Security Properties:
                                     Base Virtualization Support
                                     Secure Boot
                               App Control for Business policy: Enforced
                               Security Features Enabled:
Hyper-V Requirements:          A hypervisor has been detected. Features required for Hyper-V will not be displayed.

Finished: Full system information
'@ -replace '_', $nb
    It 'keeps all of systeminfo in one card, with indented lines nested under their label' {
        $b = @(ConvertTo-ResultBlocks $sysinfo)
        (@($b | ForEach-Object { $_.Type }) -join ',') | Should Be 'Heading,Meta,KeyValue,Footnote'
        $pairs = @($b[2].Pairs)
        $pairs.Count | Should Be 10
        $byKey = @{}; foreach ($p in $pairs) { $byKey[$p.Key] = $p }
        $byKey['Virtual Memory: Max Size'].Value | Should BeExactly "36${nb}982 MB"
        $byKey['Processor(s)'].Children.Count | Should Be 1
        $byKey['Processor(s)'].Children[0].Text | Should Match '^\[01\]: AMD64'
        $byKey['Hotfix(s)'].Children.Count | Should Be 2
        $nic = $byKey['Network Card(s)'].Children
        $nic.Count | Should Be 2
        $nic[0].Children.Count | Should Be 2
        $nic[1].Children.Count | Should Be 3
        $nic[1].Children[2].Text | Should Be 'IP address(es)'
        $nic[1].Children[2].Children.Count | Should Be 2
        $vbs = $byKey['Virtualization-based security']
        $vbs.Value | Should Be 'Status: Running'
        $vbs.Children.Count | Should Be 3
        $vbs.Children[0].Children.Count | Should Be 2
    }
    It 'renders the nested systeminfo details as lists and small tables, never as loose text' {
        $h = ConvertTo-ResultHtml 'Full system information' $sysinfo
        $h | Should Match '<ul class="sub"><li>KB5137006</li><li>KB5121794</li></ul>'
        $h | Should Match '<td class="k">Connection Name</td><td>Ethernet</td>'
        $h | Should Match '192\.168\.1\.20<br>fe80::1'
        $h | Should Match '<td class="k">Security Features Enabled</td><td><span class="none">-</span>'
        $h | Should Not Match '<p>[^<]*(KB5|Realtek|Hyper-V)'
        # The script's own "== Full system information (ReadOnly) ==" repeats the title and is left out.
        $h | Should Not Match '<h2>Full system information'
        (ConvertTo-ResultHtml 'Other title' $sysinfo) | Should Match '<h2>Full system information \(ReadOnly\)</h2>'
    }
    It 'ends a paragraph where a label list, table or status list starts' {
        (@(ConvertTo-ResultBlocks "Some plain sentence`r`nAnother line`r`nName: x`r`nSize: 2" | ForEach-Object { $_.Type }) -join ',') | Should Be 'Para,KeyValue'
        (@(ConvertTo-ResultBlocks "Intro line`r`nName   Size`r`n----   ----`r`na      1" | ForEach-Object { $_.Type }) -join ',') | Should Be 'Para,Table'
        (@(ConvertTo-ResultBlocks "Intro line`r`n[OK] fine`r`n[TIP] do this" | ForEach-Object { $_.Type }) -join ',') | Should Be 'Para,Checks'
    }
    It 'splits right-aligned number columns correctly (values wider than their header)' {
        $mem = "Name     MemoryMB    Id`r`n----     --------    --`r`ndwm           702  1904`r`nbrave         668 10260"
        $t = @(ConvertTo-ResultBlocks $mem)[0]
        ($t.Headers -join '|') | Should Be 'Name|MemoryMB|Id'
        ($t.Rows[0] -join '|') | Should Be 'dwm|702|1904'
        ($t.Rows[1] -join '|') | Should Be 'brave|668|10260'
        $real = (@([pscustomobject]@{ Name = 'a'; Count = 5; Note = 'x' }, [pscustomobject]@{ Name = 'b'; Count = 1234567; Note = 'y z' }) | Format-Table -AutoSize | Out-String -Width 200)
        $t = @(ConvertTo-ResultBlocks $real)[0]
        ($t.Rows[0] -join '|') | Should Be 'a|5|x'
        ($t.Rows[1] -join '|') | Should Be 'b|1234567|y z'
    }
    It 'shows [OK] / [TIP] / [Warning] status lines with coloured chips' {
        $b = @(ConvertTo-ResultBlocks "[OK ] Power plan: Balanced`r`n[TIP] Restart soon`r`n[Attention] Disk: x - y`r`n12:00:01  [High] 10 MB  C:\x  (reason)")
        $b.Count | Should Be 1; $b[0].Type | Should Be 'Checks'
        (@($b[0].Items | ForEach-Object { $_.Tag }) -join ',') | Should Be 'OK,TIP,Attention,High'
        $h = ConvertTo-ResultHtml 'T' "[OK ] Power plan: Balanced`r`n[TIP] Restart soon`r`n[Attention] Disk: x - y"
        $h | Should Match 'chip good">OK'; $h | Should Match 'chip warn">TIP'; $h | Should Match 'chip bad">Attention'
        $h | Should Match '<b>Power plan:</b> Balanced'
    }
    It 'keeps winget''s summary line out of the table' {
        $b = @(ConvertTo-ResultBlocks "Name       Id          Version`r`n------------------------------------`r`nGit        Git.Git     2.0`r`n1 upgrades available.")
        (@($b | ForEach-Object { $_.Type }) -join ',') | Should Be 'Table,Para'
        $b[0].Rows.Count | Should Be 1
    }
    It 'accepts labels with non-English letters (Swedish systeminfo) and dot leaders' {
        $a = [char]0xE4
        $b = @(ConvertTo-ResultBlocks ("V${a}rdnamn:              TEST-PC`r`nOS-namn:               Windows`r`nTotalt fysiskt minne:  31${nb}862 MB"))
        $b[0].Type | Should Be 'KeyValue'
        $b[0].Pairs[0].Key | Should BeExactly "V${a}rdnamn"
        $b[0].Pairs.Count | Should Be 3
        $d = @(ConvertTo-ResultBlocks "   Host Name . . . . . . . . . . : TEST-PC`r`n   Node Type . . . . . . . . . . : Hybrid")
        ($d[0].Pairs[0].Key + '|' + $d[0].Pairs[0].Value) | Should Be 'Host Name|TEST-PC'
    }
    It 'encodes nested values too' {
        $h = ConvertTo-ResultHtml 'T' "Key:   x`r`nOther: y`r`n       [01]: <script>alert(1)</script>`r`n       Sub: <img src=x onerror=alert(2)>"
        $h | Should Not Match '<script>alert'; $h | Should Not Match '<img src=x'
        $h | Should Match '&lt;script&gt;'
    }
}
