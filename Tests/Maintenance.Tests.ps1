# Pester 3.4 syntax. Folder index, storage-check retention and junk cleanup.
# Everything happens under TestDrive; LOCALAPPDATA is redirected.
$engine = Join-Path (Split-Path -Parent $PSScriptRoot) 'Engine'

Describe 'Folder index (Storage page)' {
    $realLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"
    $csv = Join-Path $TestDrive 'Folders.csv'
    $lines = @('"Path","Bytes","GiB"', '"C:\","1000","0"', '"C:\Windows","600","0"', '"C:\Windows\System32","500","0"', '"C:\Users","300","0"', '"D:\","50","0"', '"C:\Program Files (x86)","10","0"')
    [IO.File]::WriteAllLines($csv, $lines, (New-Object Text.UTF8Encoding($true)))
    $idx = Read-FolderIndex $csv
    It 'finds drive roots' { @($idx.Roots).Count | Should Be 2; (@($idx.Roots | ForEach-Object { $_.Path }) -join ',') | Should Be 'C:\,D:\' }
    It 'groups children under their parent, case-insensitively' {
        $kids = $idx.Children['c:\'].ToArray()
        $kids.Count | Should Be 3
        (@($kids | Sort-Object { $_.Bytes } -Descending | ForEach-Object { $_.Name }) -join ',') | Should Be 'Windows,Users,Program Files (x86)'
        $idx.Children['c:\windows'].ToArray()[0].Name | Should Be 'System32'
    }
    It 'keeps sizes by lower-case path' { $idx.Size['c:\windows'] | Should Be 600 }
    It 'computes parent paths' {
        Get-ParentPath 'C:\Windows' | Should Be 'C:\'
        Get-ParentPath 'C:\Windows\System32' | Should Be 'C:\Windows'
        Get-ParentPath 'C:\' | Should Be ''
    }
    It 'returns an empty index for a missing file' { @((Read-FolderIndex (Join-Path $TestDrive 'none.csv')).Roots).Count | Should Be 0 }
    It 'reads columns by header name, in any order' {
        $p = Join-Path $TestDrive 'Swapped.csv'
        [IO.File]::WriteAllLines($p, @('"GiB","Bytes","Path"', '"0","77","C:\"', '"0","33","C:\X"'))
        $i2 = Read-FolderIndex $p
        $i2.Size['c:\x'] | Should Be 33
    }
    $env:LOCALAPPDATA = $realLocal
}

Describe 'Storage check retention' {
    $realLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"
    $root = Join-Path $TestDrive 'Audits'
    New-Item -ItemType Directory -Path $root | Out-Null
    function New-FakeAudit([string]$name,[bool]$complete) {
        $d = Join-Path $root $name; New-Item -ItemType Directory -Path $d | Out-Null
        'x' * 100 | Set-Content (Join-Path $d 'Folders.csv')
        if ($complete) {
            foreach ($f in @('Drives.json','Apps.json','Report.html')) { 'x' | Set-Content (Join-Path $d $f) }
            '{"Completed":"2026-12-01T10:00:00"}' | Set-Content (Join-Path $d 'Complete.json')
        }
        $d
    }
    # Oldest ... newest: 12 completed checks, one old unfinished, one fresh unfinished.
    foreach ($i in 1..12) { [void](New-FakeAudit ('Audit-202612{0:D2}-100000-{1:x6}' -f $i, $i) $true) }
    $oldBad = New-FakeAudit 'Audit-20261101-100000-bbbbbb' $false
    (Get-Item $oldBad).LastWriteTime = (Get-Date).AddDays(-3)
    $freshBad = New-FakeAudit 'Audit-20261230-100000-cccccc' $false
    New-Item -ItemType Directory -Path (Join-Path $root 'Notes') | Out-Null
    $plan = @(Get-AuditPrunePlan $root 10)
    It 'removes older completed checks beyond the newest 10 but keeps the baseline' {
        $names = @($plan | ForEach-Object { $_.Name })
        $names -contains 'Audit-20261202-100000-000002' | Should Be $true     # 2nd oldest: removable
        $names -contains 'Audit-20261201-100000-000001' | Should Be $false    # oldest: baseline, kept
        $names -contains 'Audit-20261212-100000-00000c' | Should Be $false    # newest: kept
    }
    It 'removes unfinished checks only when they are old' {
        $names = @($plan | ForEach-Object { $_.Name })
        $names -contains 'Audit-20261101-100000-bbbbbb' | Should Be $true
        $names -contains 'Audit-20261230-100000-cccccc' | Should Be $false
    }
    It 'never lists folders that are not storage checks' { @($plan | Where-Object { $_.Name -eq 'Notes' }).Count | Should Be 0 }
    It 'keeps named checks' {
        $p2 = @(Get-AuditPrunePlan $root 10 @('Audit-20261202-100000-000002'))
        @($p2 | Where-Object { $_.Name -eq 'Audit-20261202-100000-000002' }).Count | Should Be 0
    }
    It 'reports sizes' { ($plan | Measure-Object Bytes -Sum).Sum -gt 0 | Should Be $true }
    It 'refuses a plan entry outside the storage check folder' {
        $evil = [pscustomobject]@{ Path = (Join-Path $TestDrive 'Notes'); Bytes = 0 }
        { Remove-AuditRuns @($evil) $root } | Should Throw
        Test-Path (Join-Path $root 'Notes') | Should Be $true
    }
    It 'removes exactly the planned folders' {
        $r = Remove-AuditRuns $plan $root
        $r.Removed | Should Be $plan.Count
        Test-Path (Join-Path $root 'Audit-20261202-100000-000002') | Should Be $false
        Test-Path (Join-Path $root 'Audit-20261201-100000-000001') | Should Be $true
        Test-Path (Join-Path $root 'Audit-20261230-100000-cccccc') | Should Be $true
    }
    $env:LOCALAPPDATA = $realLocal
}

Describe 'Junk cleanup (temporary files)' {
    $realLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"
    . "$engine\Junk.ps1"
    $temp = Join-Path $env:LOCALAPPDATA 'Temp'
    New-Item -ItemType Directory -Path $temp -Force | Out-Null
    function New-OldFile([string]$path,[int]$days) {
        New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force | Out-Null
        'data' * 100 | Set-Content $path
        $f = Get-Item $path; $f.LastWriteTime = (Get-Date).AddDays(-$days); $f.CreationTime = (Get-Date).AddDays(-$days)
    }
    New-OldFile (Join-Path $temp 'old1.tmp') 10
    New-OldFile (Join-Path $temp 'sub\old2.tmp') 10
    New-OldFile (Join-Path $temp 'recent.tmp') 0
    New-OldFile (Join-Path $temp 'ro.tmp') 10
    (Get-Item (Join-Path $temp 'ro.tmp')).IsReadOnly = $true
    (Get-Item (Join-Path $temp 'sub')).LastWriteTime = (Get-Date).AddDays(-10)
    It 'only allows the current user Temp folder' {
        Test-TempRootAllowed $temp | Should Be $true
        Test-TempRootAllowed 'C:\' | Should Be $false
        Test-TempRootAllowed 'C:\Windows\Temp' | Should Be $false
        Test-TempRootAllowed (Join-Path $env:LOCALAPPDATA 'Documents') | Should Be $false
        Test-TempRootAllowed 'relative\Temp' | Should Be $false
        { Get-TempPlan 'C:\Windows' 2 } | Should Throw
    }
    It 'previews old files without deleting anything' {
        $plan = Get-TempPlan $temp 2
        $plan.FileCount | Should Be 3
        $plan.Recent | Should Be 1
        $plan.Bytes -gt 0 | Should Be $true
        (Get-ChildItem $temp -Recurse -File).Count | Should Be 4
    }
    It 'deletes only old files and keeps recent ones' {
        $r = Invoke-TempCleanup $temp 2
        $r.Deleted | Should Be 3
        Test-Path (Join-Path $temp 'recent.tmp') | Should Be $true
        Test-Path (Join-Path $temp 'old1.tmp') | Should Be $false
        Test-Path (Join-Path $temp 'ro.tmp') | Should Be $false      # read-only files are removed too
        Test-Path (Join-Path $temp 'sub') | Should Be $false         # old folder left empty is removed
    }
    It 'skips a file that is in use instead of failing' {
        New-OldFile (Join-Path $temp 'locked.tmp') 10
        $fs = [IO.File]::Open((Join-Path $temp 'locked.tmp'), 'Open', 'Read', 'None')
        try { $r = Invoke-TempCleanup $temp 2 } finally { $fs.Dispose() }
        $r.Skipped | Should Be 1
        Test-Path (Join-Path $temp 'locked.tmp') | Should Be $true
    }
    It 'does not follow or delete through a junction' {
        $outside = Join-Path $TestDrive 'Outside'; New-Item -ItemType Directory -Path $outside | Out-Null
        New-OldFile (Join-Path $outside 'precious.txt') 30
        cmd /c mklink /J "$temp\jlink" "$outside" | Out-Null
        $plan = Get-TempPlan $temp 2
        $plan.Links | Should Be 1
        $null = Invoke-TempCleanup $temp 2
        Test-Path (Join-Path $outside 'precious.txt') | Should Be $true
        cmd /c rmdir "$temp\jlink" | Out-Null
    }
    $env:LOCALAPPDATA = $realLocal
}

Describe 'Dev storage report (1.6.0)' {
    $realLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"
    . "$engine\DevStorage.ps1"
    $root = Join-Path $TestDrive 'dev'
    New-Item -ItemType Directory -Path (Join-Path $root 'a\b') -Force | Out-Null
    [IO.File]::WriteAllBytes((Join-Path $root 'a\one.bin'), (New-Object byte[] 1000))
    [IO.File]::WriteAllBytes((Join-Path $root 'a\b\two.bin'), (New-Object byte[] 500))
    It 'sums file sizes recursively' {
        $m = Measure-DevFolder $root
        $m.Bytes | Should Be 1500; $m.Files | Should Be 2; $m.Exists | Should Be $true
    }
    It 'reports a missing folder as not present, not zero' {
        $r = @(Get-DevStorageReport @([pscustomobject]@{ Name = 'x'; Kind = 'k'; Path = (Join-Path $TestDrive 'nope') }))
        $r[0].Exists | Should Be $false; $r[0].Status | Should Be 'Not present'
    }
    It 'does not follow junctions' {
        $target = Join-Path $TestDrive 'target'; New-Item -ItemType Directory $target | Out-Null
        [IO.File]::WriteAllBytes((Join-Path $target 'big.bin'), (New-Object byte[] 9999))
        cmd /c mklink /J "$root\link" "$target" | Out-Null
        $m = Measure-DevFolder $root
        $m.Bytes | Should Be 1500; $m.Links | Should Be 1
        Test-Path (Join-Path $target 'big.bin') | Should Be $true
    }
    It 'marks a measurement as partial when the entry limit is hit' {
        (Measure-DevFolder $root -MaxEntries 1).Truncated | Should Be $true
    }
    It 'lists the handbook locations' {
        (@(Get-DevStorageLocations | ForEach-Object { $_.Path }) -contains ([IO.Path]::Combine((Get-PccSettings).DevRoot, 'Caches\uv'))) | Should Be $true
    }
    $env:LOCALAPPDATA = $realLocal
}

Describe 'Portability (1.6.0)' {
    $realLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"
    . "$engine\DevStorage.ps1"
    It 'derives every default path from DevRoot' {
        $s = Get-PccSettings
        $s.ActiveProjectRoots[0] | Should Be (Join-Path $s.DevRoot 'ActiveProjects')
        (Get-ExpectedPaths).UV_CACHE_DIR | Should Be (Join-Path $s.DevRoot 'Caches\uv')
    }
    It 'honours a DevRoot override from Settings.json' {
        New-Item -ItemType Directory -Path (Join-Path $env:LOCALAPPDATA 'SystemManagement\Configuration') -Force | Out-Null
        [IO.File]::WriteAllText((Get-PccSettingsPath), (ConvertTo-Json @{ DevRoot = 'E:\Code' }))
        (Get-ExpectedPaths).HF_HOME | Should Be 'E:\Code\AIModels\HuggingFace'
        ((Get-DevStorageLocations | ForEach-Object { $_.Path }) -contains 'E:\Code\Caches\uv') | Should Be $true
        Remove-Item (Get-PccSettingsPath)
    }
    It 'never assumes an unregistered external drive is ours' {
        $id = [pscustomobject]@{ Label = ''; FileSystem = 'NTFS'; TotalBytes = 1800GB; VolumeGuid = 'x'; SerialNumber = 1 }
        Test-ExternalIdentity $id (Get-PccSettings).ExternalDrive | Should Be $false
    }
    $env:LOCALAPPDATA = $realLocal
}

Describe 'Dev cache clean-up (1.6.0)' {
    $realLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"
    . "$engine\DevStorage.ps1"
    . "$engine\DevCaches.ps1"
    $cache = Join-Path $TestDrive 'fakecache'
    New-Item -ItemType Directory -Path $cache | Out-Null
    [IO.File]::WriteAllBytes((Join-Path $cache 'a.bin'), (New-Object byte[] 4096))
    $fake = [pscustomobject]@{ Id = 'fake'; Name = 'Fake'; Exe = 'cmd.exe'; DirArgs = @('/c', 'echo', $cache); CleanArgs = @('/c', 'del', '/q', "`"$cache\*`""); Note = 'n' }
    $broken = [pscustomobject]@{ Id = 'broken'; Name = 'Broken'; Exe = 'cmd.exe'; DirArgs = @('/c', 'echo', $cache); CleanArgs = @('/c', 'exit', '3'); Note = 'n' }
    It 'allowlist contains only fixed official commands' {
        (@(Get-DevCacheTools | ForEach-Object { $_.Id }) -join ',') | Should Be 'uv,npm,pnpm,pip,nuget'
    }
    It 'previews size and command without deleting' {
        $p = @(Get-DevCachePlan -Tools @($fake))[0]
        $p.Bytes | Should Be 4096; $p.CacheDir | Should Be $cache; $p.Status | Should Be 'Ready'
        Test-Path (Join-Path $cache 'a.bin') | Should Be $true
    }
    It 'reports a missing tool as not installed' {
        $none = [pscustomobject]@{ Id = 'x'; Name = 'X'; Exe = 'definitely-not-a-tool.exe'; DirArgs = @(); CleanArgs = @(); Note = '' }
        @(Get-DevCachePlan -Tools @($none))[0].Status | Should Be 'Not installed'
    }
    It 'refuses ids that are not on the allowlist' {
        $r = @(Invoke-DevCacheClean -Ids @('rm-rf') -Tools @($fake))[0]
        $r.Outcome | Should Be 'Refused'
    }
    It 'reports a failing tool as Failed, never success' {
        (@(Invoke-DevCacheClean -Ids @('broken') -Tools @($broken))[0]).Outcome | Should Be 'Failed'
    }
    It 'runs the tool command and reports the freed space' {
        $r = @(Invoke-DevCacheClean -Ids @('fake') -Tools @($fake))[0]
        $r.Outcome | Should Be 'Succeeded'; $r.FreedBytes | Should Be 4096
    }
    $env:LOCALAPPDATA = $realLocal
}

Describe 'System health check (1.6.0)' {
    . "$engine\SystemHealth.ps1"
    It 'rates ages against warning and attention limits' {
        Get-AgeStatus 1 3 14 | Should Be 'OK'
        Get-AgeStatus 3 3 14 | Should Be 'Warning'
        Get-AgeStatus 20 3 14 | Should Be 'Attention'
    }
    It 'returns rows with an area, item, status and detail, and never throws' {
        $rows = @(Get-SystemHealth)
        $rows.Count | Should BeGreaterThan 3
        foreach ($r in $rows) { (@('OK','Info','Warning','Attention','Unavailable') -contains $r.Status) | Should Be $true }
    }
}

Describe 'Duplicate finder (1.6.0)' {
    . "$engine\Common.ps1"
    . "$engine\Duplicates.ps1"
    $root = Join-Path $TestDrive 'dups'
    New-Item -ItemType Directory -Path (Join-Path $root 'sub') -Force | Out-Null
    $a = New-Object byte[] 5000; (New-Object Random 1).NextBytes($a)
    $b = New-Object byte[] 5000; (New-Object Random 2).NextBytes($b)   # same size, different content
    $c = New-Object byte[] 5000; [Array]::Copy($a, $c, 5000); $c[4999] = [byte](($c[4999] + 1) % 256)  # same first bytes, differs at the end
    [IO.File]::WriteAllBytes((Join-Path $root 'one.bin'), $a)
    [IO.File]::WriteAllBytes((Join-Path $root 'sub\copy.bin'), $a)
    [IO.File]::WriteAllBytes((Join-Path $root 'other.bin'), $b)
    [IO.File]::WriteAllBytes((Join-Path $root 'nearly.bin'), $c)
    [IO.File]::WriteAllBytes((Join-Path $root 'tiny.bin'), (New-Object byte[] 10))
    [IO.File]::WriteAllBytes((Join-Path $root 'tiny2.bin'), (New-Object byte[] 10))
    (Get-Item (Join-Path $root 'one.bin')).LastWriteTimeUtc = [datetime]'2020-01-01'
    cmd /c mklink /H "$root\hard.bin" "$root\other.bin" | Out-Null
    $res = Find-DuplicateFiles -Roots @($root) -MinBytes 1000
    It 'finds identical files and nothing else' {
        @($res.Groups).Count | Should Be 1
        @($res.Groups[0].Files).Count | Should Be 2
        (@($res.Groups[0].Files | ForEach-Object { Split-Path $_.Path -Leaf }) -join ',') | Should Be 'one.bin,copy.bin'
    }
    It 'ignores hard links, near-identical files and files under the size limit' {
        (@($res.Groups[0].Files | ForEach-Object { $_.Path }) -join '|') | Should Not Match 'hard|nearly|other|tiny'
    }
    It 'reports the space that removal would free' { Get-DuplicateWaste $res.Groups | Should Be 5000 }
    It 'refuses system folders and whole drives' {
        Test-DuplicateRootAllowed $env:SystemRoot | Should Be $false
        Test-DuplicateRootAllowed 'C:\' | Should Be $false
        Test-DuplicateRootAllowed (Join-Path $env:ProgramFiles 'x') | Should Be $false
        Test-DuplicateRootAllowed $root | Should Be $true
    }
    It 'keeps the oldest copy and recycles only verified extras' {
        $log = New-Object Collections.Generic.List[string]
        $r = Remove-DuplicateExtras -Groups $res.Groups -Recycle { param($p) $log.Add($p); Remove-Item -LiteralPath $p }
        $r.Moved | Should Be 1; $r.FreedBytes | Should Be 5000
        Test-Path (Join-Path $root 'one.bin') | Should Be $true
        Test-Path (Join-Path $root 'sub\copy.bin') | Should Be $false
    }
    It 'refuses to remove a file that changed since the scan' {
        [IO.File]::WriteAllBytes((Join-Path $root 'sub\copy.bin'), $a)
        $res2 = Find-DuplicateFiles -Roots @($root) -MinBytes 1000
        [IO.File]::WriteAllBytes((Join-Path $root 'sub\copy.bin'), $b)   # changed after the scan
        $r = Remove-DuplicateExtras -Groups $res2.Groups -Recycle { param($p) throw 'must not be called' }
        $r.Moved | Should Be 0; $r.Refused | Should Be 1
        Test-Path (Join-Path $root 'sub\copy.bin') | Should Be $true
    }
}

Describe 'Scheduled storage check (1.6.0)' {
    $realLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"
    . "$engine\Scheduled.ps1"
    It 'validates frequency, weekday and time' {
        Test-ScheduleSpec 'Weekly' 'Monday' '12:30' | Should Be ''
        Test-ScheduleSpec 'Daily' '' '7:05' | Should Be ''
        (Test-ScheduleSpec 'Hourly' '' '12:30') | Should Not Be ''
        (Test-ScheduleSpec 'Daily' '' '25:00') | Should Not Be ''
        (Test-ScheduleSpec 'Weekly' 'Funday' '12:30') | Should Not Be ''
    }
    It 'warns under the percent or the absolute threshold, not otherwise' {
        $ok = [pscustomobject]@{ Drive = 'C'; TotalBytes = 1000GB; FreeBytes = 500GB }
        $pct = [pscustomobject]@{ Drive = 'C'; TotalBytes = 1000GB; FreeBytes = 100GB }
        $abs = [pscustomobject]@{ Drive = 'C'; TotalBytes = 100GB; FreeBytes = 20GB }
        @(Get-FreeSpaceAlerts @($ok) 15 30).Count | Should Be 0
        @(Get-FreeSpaceAlerts @($pct) 15 30).Count | Should Be 1
        @(Get-FreeSpaceAlerts @($abs) 15 30).Count | Should Be 1
    }
    It 'refuses to remove a task outside the app folder' {
        { Unregister-StorageSchedule -Folder '\Microsoft\Windows\' -Name 'X' } | Should Throw
    }
    It 'registers, reads and removes a real task in a test folder' {
        $folder = '\PCControlCenterTest\'; $name = 'Test ' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        try {
            Register-StorageSchedule -Frequency 'Weekly' -Day 'Friday' -Time '03:15' -ScriptPath "$engine\Run-Scheduled.ps1" -Folder $folder -Name $name
            $i = Get-ScheduleInfo -Folder $folder -Name $name
            $i.Registered | Should Be $true; $i.Enabled | Should Be $true; $i.NextRun | Should Not BeNullOrEmpty
            $t = Get-ScheduledTask -TaskPath $folder -TaskName $name
            $t.Actions[0].Execute | Should Be 'powershell.exe'
            $t.Principal.RunLevel | Should Be 'Limited'
        } finally {
            try { Unregister-StorageSchedule -Folder $folder -Name $name } catch { }
        }
        (Get-ScheduleInfo -Folder $folder -Name $name).Registered | Should Be $false
    }
    It 'writes a result record when run, without notifying' {
        $r = Start-Process powershell.exe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$engine\Run-Scheduled.ps1`"", '-NoNotify', '-SkipAudit') -Wait -PassThru -WindowStyle Hidden
        $r.ExitCode | Should Be 0
        $last = Get-LastScheduledResult
        $last.Outcome | Should Be 'Succeeded'
    }
    $env:LOCALAPPDATA = $realLocal
}

Describe 'First-run setup (1.6.0)' {
    $realLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"
    . "$engine\Setup.ps1"
    $sp = Join-Path $TestDrive 'Settings.json'
    It 'is needed on a fresh install only' {
        Test-FirstRunNeeded $sp | Should Be $true
        [IO.File]::WriteAllText($sp, '{"Theme":"Dark"}')
        Test-FirstRunNeeded $sp | Should Be $false
        [IO.File]::WriteAllText($sp, '{"FirstRunDone":false}')
        Test-FirstRunNeeded $sp | Should Be $true
        [IO.File]::WriteAllText($sp, '{"FirstRunDone":true}')
        Test-FirstRunNeeded $sp | Should Be $false
    }
    It 'rejects unsafe or invalid development folders' {
        (Test-DevRootValid '') | Should Not Be ''
        (Test-DevRootValid 'relative\path') | Should Not Be ''
        (Test-DevRootValid 'C:\') | Should Not Be ''
        (Test-DevRootValid $env:SystemRoot) | Should Not Be ''
        (Test-DevRootValid (Join-Path $env:ProgramFiles 'Dev')) | Should Not Be ''
        (Test-DevRootValid '\\server\share\dev') | Should Not Be ''
        (Test-DevRootValid 'ZZ:\nope') | Should Not Be ''
        (Test-DevRootValid (Join-Path $env:SystemDrive 'Development')) | Should Be ''
    }
    It 'derives project roots from the chosen folder and marks setup done' {
        $s = Get-SetupSettings (Get-PccDefaultSettings) (Join-Path $env:SystemDrive 'Code') '' 'Dark' $true
        $s.DevRoot | Should Be (Join-Path $env:SystemDrive 'Code')
        $s.ActiveProjectRoots[0] | Should Be ((Join-Path $env:SystemDrive 'Code') + '\ActiveProjects')
        $s.Theme | Should Be 'Dark'; $s.ShowAdvanced | Should Be $true; $s.FirstRunDone | Should Be $true
    }
    It 'a new external letter clears the old registration and moves the archive roots' {
        $cur = Get-PccDefaultSettings
        $cur.ExternalDrive.VolumeGuid = 'abc'; $cur.ExternalDrive.SerialNumber = 5
        $s = Get-SetupSettings $cur (Join-Path $env:SystemDrive 'Development') 'e' 'Light' $false
        $s.ExternalDrive.Letter | Should Be 'E'; $s.ExternalDrive.VolumeGuid | Should Be ''
        $s.ArchiveRoot | Should Be 'E:\Development\ArchivedProjects'
        $s.ExternalProjectRoots[0] | Should Be 'E:\Development\Projects'
    }
    It 'keeps the registration when the letter is unchanged' {
        $cur = Get-PccDefaultSettings
        $cur.ExternalDrive.VolumeGuid = 'abc'
        (Get-SetupSettings $cur (Join-Path $env:SystemDrive 'Development') 'D' 'Light' $false).ExternalDrive.VolumeGuid | Should Be 'abc'
    }
    It 'refuses a bad drive letter' {
        { Get-SetupSettings (Get-PccDefaultSettings) (Join-Path $env:SystemDrive 'Development') '1' 'Light' $false } | Should Throw
    }
    $env:LOCALAPPDATA = $realLocal
}

Describe 'Duplicate keep rules (1.6.0)' {
    . "$engine\Common.ps1"
    . "$engine\Duplicates.ps1"
    $files = @(
        [pscustomobject]@{ Path = 'C:\x\a\old-long-name.bin'; Modified = '2020-01-01T00:00:00Z' },
        [pscustomobject]@{ Path = 'C:\x\b\new.bin'; Modified = '2024-01-01T00:00:00Z' },
        [pscustomobject]@{ Path = 'C:\x\keep\mid.bin'; Modified = '2022-01-01T00:00:00Z' }
    )
    It 'keeps the oldest by default' { (Get-KeepOrder $files 'Oldest')[0].Path | Should Be 'C:\x\a\old-long-name.bin' }
    It 'can keep the newest' { (Get-KeepOrder $files 'Newest')[0].Path | Should Be 'C:\x\b\new.bin' }
    It 'can keep the shortest path' { (Get-KeepOrder $files 'ShortestPath')[0].Path | Should Be 'C:\x\b\new.bin' }
    It 'prefers a chosen folder, and falls back to the oldest when no copy is inside it' {
        (Get-KeepOrder $files 'PreferFolder' 'C:\x\keep')[0].Path | Should Be 'C:\x\keep\mid.bin'
        (Get-KeepOrder $files 'PreferFolder' 'C:\x\nothing')[0].Path | Should Be 'C:\x\a\old-long-name.bin'
    }
    It 'a folder name that only shares a prefix does not count as inside' {
        (Get-KeepOrder $files 'PreferFolder' 'C:\x\kee')[0].Path | Should Be 'C:\x\a\old-long-name.bin'
    }
    It 'removal honours the keep rule and still verifies content' {
        $root = Join-Path $TestDrive 'kr'; New-Item -ItemType Directory -Path "$root\a", "$root\b" -Force | Out-Null
        $bytes = New-Object byte[] 3000; (New-Object Random 7).NextBytes($bytes)
        [IO.File]::WriteAllBytes("$root\a\f.bin", $bytes); [IO.File]::WriteAllBytes("$root\b\f.bin", $bytes)
        (Get-Item "$root\a\f.bin").LastWriteTimeUtc = [datetime]'2020-01-01'
        $res = Find-DuplicateFiles -Roots @($root) -MinBytes 1000
        $r = Remove-DuplicateExtras -Groups $res.Groups -KeepRule 'Newest' -Recycle { param($p) Remove-Item -LiteralPath $p }
        $r.Moved | Should Be 1
        Test-Path "$root\b\f.bin" | Should Be $true
        Test-Path "$root\a\f.bin" | Should Be $false
    }
}

Describe 'Leftover detector (1.6.0, report only)' {
    . "$engine\Common.ps1"
    . "$engine\Leftovers.ps1"
    $installed = @(
        [pscustomobject]@{ Name = 'Visual Studio Code'; Publisher = 'Microsoft Corporation'; Paths = @('C:\Users\x\AppData\Local\Programs\Microsoft VS Code\Code.exe') },
        [pscustomobject]@{ Name = 'Steam'; Publisher = 'Valve'; Paths = @() },
        [pscustomobject]@{ Name = 'Obscure Tool'; Publisher = ''; Paths = @('D:\Tools\Weird\tool.exe') }
    )
    It 'recognises folders of installed programs by name, publisher and path' {
        Test-FolderInstalled 'Steam' 'C:\Program Files (x86)\Steam' $installed | Should Be $true
        Test-FolderInstalled 'Valve' 'C:\ProgramData\Valve' $installed | Should Be $true
        Test-FolderInstalled 'Weird' 'D:\Tools\Weird' $installed | Should Be $true
    }
    It 'does not recognise an unrelated folder, and never judges very short names' {
        Test-FolderInstalled 'OldGameStudio' 'C:\ProgramData\OldGameStudio' $installed | Should Be $false
        Test-FolderInstalled 'ab' 'C:\ProgramData\ab' $installed | Should Be $true
    }
    It 'a path that only shares a name prefix does not count as inside' {
        Test-FolderInstalled 'Wei' 'D:\Tools\Wei' @([pscustomobject]@{ Name = 'Zzz'; Publisher = ''; Paths = @('D:\Tools\Weird\tool.exe') }) | Should Be $false
    }
    It 'matches a folder to a program seen earlier' {
        Get-PreviousMatch 'OldGameStudio' @('Old Game Studio Launcher', 'Steam') $installed | Should Be 'Old Game Studio Launcher'
        Get-PreviousMatch 'Unrelated' @('Old Game Studio Launcher') $installed | Should Be ''
    }
    $root = Join-Path $TestDrive 'AppData'
    foreach ($n in 'OldGameStudio', 'BigIdle', 'BigRecent', 'SmallIdle', 'Steam', 'Microsoft') { New-Item -ItemType Directory -Path (Join-Path $root $n) -Force | Out-Null }
    function Write-Sized($name, $bytes, $daysOld) { $f = Join-Path $root "$name\data.bin"; [IO.File]::WriteAllBytes($f, (New-Object byte[] $bytes)); (Get-Item $f).LastWriteTime = (Get-Date).AddDays(-$daysOld) }
    Write-Sized 'OldGameStudio' 1000 5       # small and recent, but an earlier inventory knew it
    Write-Sized 'BigIdle' 6MB 400
    Write-Sized 'BigRecent' 6MB 3
    Write-Sized 'SmallIdle' 1000 400
    Write-Sized 'Steam' 6MB 400
    Write-Sized 'Microsoft' 6MB 400
    $rows = @(Find-LeftoverCandidates -Roots @([pscustomobject]@{ Path = $root; Kind = 'Test' }) -Installed $installed -PreviousNames @('Old Game Studio') )
    It 'reports High for a program seen earlier and Medium for big, idle, unmatched folders only' {
        $byName = @{}; foreach ($r in $rows) { $byName[$r.Name] = $r.Confidence }
        $byName['OldGameStudio'] | Should Be 'High'
        $byName['BigIdle'] | Should Be 'Medium'
        $byName.ContainsKey('BigRecent') | Should Be $false
        $byName.ContainsKey('SmallIdle') | Should Be $false
        $byName.ContainsKey('Steam') | Should Be $false
        $byName.ContainsKey('Microsoft') | Should Be $false
    }
    It 'gives every candidate a reason and changes nothing' {
        foreach ($r in $rows) { $r.Reason | Should Not BeNullOrEmpty }
        Test-Path (Join-Path $root 'BigIdle\data.bin') | Should Be $true
    }
    It 'contains no delete code at all' {
        $src = Get-Content -LiteralPath "$engine\Leftovers.ps1" -Raw
        $src | Should Not Match 'Remove-Item|\.Delete\(|rmdir|rd /s|Remove-TreeNoFollow'
    }
}

Describe 'Dev big items: WSL, Docker, Unity (1.6.0)' {
    . "$engine\Common.ps1"
    . "$engine\DevStorage.ps1"
    $pf = Join-Path $TestDrive 'PF'
    New-Item -ItemType Directory -Path "$pf\Unity\Hub\Editor\6000.0.1f1", "$pf\Unity\Hub\Editor\2022.3.5f1" -Force | Out-Null
    $wsl = @(
        [pscustomobject]@{ DistributionName = 'Ubuntu'; BasePath = '\\?\C:\Users\x\AppData\Local\wsl\{abc}' },
        [pscustomobject]@{ DistributionName = 'NoPath'; BasePath = '' },
        [pscustomobject]@{ Other = 1 }
    )
    $items = @(Get-DevBigItemLocations -WslEntries $wsl -LocalAppData 'C:\L' -ProgramFilesDir $pf -ProgramDataDir 'C:\PD')
    It 'lists WSL distributions with their folder, ignoring broken entries and the long-path prefix' {
        $u = @($items | Where-Object { $_.Name -eq 'WSL: Ubuntu' })
        $u.Count | Should Be 1; $u[0].Path | Should Be 'C:\Users\x\AppData\Local\wsl\{abc}'
        @($items | Where-Object { $_.Kind -eq 'WSL' }).Count | Should Be 1
    }
    It 'lists Docker Desktop folders and each Unity editor version' {
        @($items | Where-Object { $_.Kind -eq 'Docker' }).Count | Should Be 2
        (@($items | Where-Object { $_.Kind -eq 'Unity' } | ForEach-Object { $_.Name } | Sort-Object) -join ',') | Should Be 'Unity editor 2022.3.5f1,Unity editor 6000.0.1f1'
    }
    It 'is part of the dev storage locations and never throws without WSL or Unity' {
        (@(Get-DevStorageLocations | ForEach-Object { $_.Kind }) -contains 'Docker') | Should Be $true
        { Get-DevBigItemLocations -WslEntries @() -LocalAppData '' -ProgramFilesDir '' -ProgramDataDir '' | Out-Null } | Should Not Throw
    }
}

Describe 'Scheduled full check option (1.6.0)' {
    $realLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"
    . "$engine\Scheduled.ps1"
    It 'a full schedule passes -Full and is reported as full; a quick one is not' {
        $folder = '\PCControlCenterTest\'; $name = 'Test ' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        try {
            Register-StorageSchedule -Frequency 'Daily' -Time '04:00' -ScriptPath "$engine\Run-Scheduled.ps1" -Folder $folder -Name $name -Full
            (Get-ScheduleInfo -Folder $folder -Name $name).Full | Should Be $true
            (Get-ScheduledTask -TaskPath $folder -TaskName $name).Actions[0].Arguments | Should Match ' -Full$'
            Register-StorageSchedule -Frequency 'Daily' -Time '04:00' -ScriptPath "$engine\Run-Scheduled.ps1" -Folder $folder -Name $name
            (Get-ScheduleInfo -Folder $folder -Name $name).Full | Should Be $false
        } finally { try { Unregister-StorageSchedule -Folder $folder -Name $name } catch { } }
    }
    $env:LOCALAPPDATA = $realLocal
}

Describe 'AI instructions (1.6.0)' {
    $realLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"
    . "$engine\Help.ps1"
    It 'fills in the development folder and leaves no placeholder' {
        $t = Get-AiInstructions 'E:\Code\'
        $t | Should Match ([regex]::Escape('E:\Code\ActiveProjects'))
        $t | Should Not Match '<DevRoot>'
        $t | Should Match 'uv'; $t | Should Match 'pnpm'; $t | Should Match 'winget'
    }
    It 'the handbook section is the same text as the standalone file (no drift)' {
        $raw = [IO.File]::ReadAllText((Join-Path (Split-Path -Parent $engine) 'Docs\AI-Instructions.md'), [Text.Encoding]::UTF8).Replace("`r`n", "`n").TrimEnd()
        $hb = [IO.File]::ReadAllText((Join-Path (Split-Path -Parent $engine) 'Docs\Handbook.md'), [Text.Encoding]::UTF8).Replace("`r`n", "`n")
        $hb.Contains($raw) | Should Be $true
    }
    It 'is reachable as a handbook command block' {
        $sections = ConvertFrom-HandbookMarkdown ([IO.File]::ReadAllText((Get-HandbookPath), [Text.Encoding]::UTF8))
        $s = @($sections | Where-Object { $_.Title -like '12 *' })[0]
        @($s.Code).Count | Should BeGreaterThan 0
    }
    $env:LOCALAPPDATA = $realLocal
}

Describe 'JSON arrays (1.6.0)' {
    $realLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"
    It 'returns a flat array for zero, one and many rows' {
        $f = Join-Path $TestDrive 'rows.json'
        Save-Json @() $f; @(ConvertFrom-JsonArray (Get-Content -LiteralPath $f -Raw)).Count | Should Be 0
        Save-Json @([pscustomobject]@{ A = 1 }) $f; @(ConvertFrom-JsonArray (Get-Content -LiteralPath $f -Raw)).Count | Should Be 1
        Save-Json @([pscustomobject]@{ A = 1 }, [pscustomobject]@{ A = 2 }, [pscustomobject]@{ A = 3 }) $f
        $r = @(ConvertFrom-JsonArray (Get-Content -LiteralPath $f -Raw))
        $r.Count | Should Be 3; $r[2].A | Should Be 3
    }
    It 'treats empty text as no rows' { @(ConvertFrom-JsonArray '').Count | Should Be 0 }
    $env:LOCALAPPDATA = $realLocal
}

Describe 'Package inventory (1.6.0, read only)' {
    . "$engine\Common.ps1"
    . "$engine\Packages.ps1"
    $base = Join-Path $TestDrive 'pk'
    $proj = "$base\Projects\demo"; $dev = "$base\Dev"; $user = "$base\User"
    # Python project env (one level below the project folder, like a grouped project)
    $site = "$proj\app\.venv\Lib\site-packages"
    New-Item -ItemType Directory -Path "$site\requests-2.32.0.dist-info", "$site\typing_extensions-4.12.2.dist-info", "$site\requests", "$site\foo-1.0.egg-info" -Force | Out-Null
    # Node project: plain, scoped, with package.json, a dot folder and a folder without package.json
    $nm = "$proj\node_modules"
    New-Item -ItemType Directory -Path "$nm\left-pad", "$nm\@types\node", "$nm\.bin", "$nm\nojson" -Force | Out-Null
    [IO.File]::WriteAllText("$nm\left-pad\package.json", '{"name":"left-pad","version":"1.3.0"}')
    [IO.File]::WriteAllText("$nm\@types\node\package.json", '{"name":"@types/node","version":"20.1.0"}')
    # uv tool, interpreter, extension, nuget
    New-Item -ItemType Directory -Path "$dev\Environments\uv-tools\ruff\Lib\site-packages\ruff-0.5.0.dist-info", "$dev\SDKs\Python\cpython-3.12.4-windows-x86_64-none", "$user\.vscode\extensions\ms-python.python-2026.10.0-win32-x64", "$user\.nuget\packages\newtonsoft.json\13.0.3" -Force | Out-Null
    $rows = @(Get-PackageInventory -ProjectRoots @("$base\Projects") -DevRoot $dev -UserProfile $user -AppData "$base\nowhere" -LocalAppData "$base\nowhere")
    It 'reads Python packages from dist-info folders, with name and version, ignoring egg-info and plain folders' {
        $py = @($rows | Where-Object { $_.Scope -eq 'Project' -and $_.Ecosystem -eq 'Python' })
        (@($py | ForEach-Object { $_.Name + ' ' + $_.Version } | Sort-Object) -join ',') | Should Be 'requests 2.32.0,typing_extensions 4.12.2'
        $py[0].Owner | Should Be 'demo\app'
    }
    It 'reads Node packages including scoped ones, skipping dot folders, and tolerates a missing package.json' {
        $nd = @($rows | Where-Object { $_.Ecosystem -eq 'Node' })
        (@($nd | ForEach-Object { $_.Name } | Sort-Object) -join ',') | Should Be '@types/node,left-pad,nojson'
        (@($nd | Where-Object { $_.Name -eq 'left-pad' })[0]).Version | Should Be '1.3.0'
        (@($nd | Where-Object { $_.Name -eq 'nojson' })[0]).Version | Should Be ''
    }
    It 'finds uv tools, interpreters, VS Code extensions and NuGet packages' {
        (@($rows | Where-Object { $_.Scope -eq 'Tool' })[0]).Name | Should Be 'ruff'
        (@($rows | Where-Object { $_.Scope -eq 'Interpreter' })[0]).Version | Should Be '3.12.4'
        $x = @($rows | Where-Object { $_.Ecosystem -eq 'VS Code' })[0]; $x.Name | Should Be 'ms-python.python'; $x.Version | Should Be '2026.10.0'
        $n = @($rows | Where-Object { $_.Ecosystem -eq '.NET (NuGet)' })[0]; $n.Name | Should Be 'newtonsoft.json'; $n.Version | Should Be '13.0.3'
    }
    It 'parses extension and dist-info folder names' {
        (ConvertFrom-ExtensionFolder 'anthropic.claude-code-2.1.335-win32-x64').Id | Should Be 'anthropic.claude-code'
        (ConvertFrom-ExtensionFolder 'ms-python.vscode-pylance-2026.4.1').Version | Should Be '2026.4.1'
        ConvertFrom-ExtensionFolder 'extensions.json' | Should BeNullOrEmpty
        (ConvertFrom-DistInfoName 'typing_extensions-4.12.2.dist-info').Name | Should Be 'typing_extensions'
    }
    It 'never throws when nothing is installed, and changes nothing' {
        { Get-PackageInventory -ProjectRoots @('Z:\none') -DevRoot 'Z:\dev' -UserProfile 'Z:\u' -AppData 'Z:\a' -LocalAppData 'Z:\l' | Out-Null } | Should Not Throw
        Test-Path "$nm\left-pad\package.json" | Should Be $true
    }
    It 'contains no command that runs a package tool, changes files or uses the network' {
        $src = Get-Content -LiteralPath "$engine\Packages.ps1" -Raw
        $src | Should Not Match 'Start-Process|Invoke-Expression|& (pip|npm|uv|pnpm)|Remove-Item|Set-Content|WriteAll|New-Item|Invoke-RestMethod|Invoke-WebRequest|WebClient|HttpClient|Net\.Sockets'
    }
}

Describe 'Package inventory extras (versions, users, places, sizes)' {
    . "$engine\Common.ps1"
    . "$engine\Packages.ps1"
    . "$engine\PackagesOnline.ps1"
    $base = Join-Path $TestDrive 'pk2'
    $user = "$base\User"; $appd = "$base\Roaming"; $loc = "$base\Local"; $dev = "$base\Dev"
    # Same package at two versions in two projects, a third project with the newer one.
    foreach ($p in @(@('a', '2.31.0'), @('b', '2.32.0'), @('c', '2.32.0'))) {
        New-Item -ItemType Directory -Path "$base\Projects\$($p[0])\.venv\Lib\site-packages\requests-$($p[1]).dist-info", "$base\Projects\$($p[0])\.venv\Lib\site-packages\requests" -Force | Out-Null
    }
    [IO.File]::WriteAllText("$base\Projects\a\.venv\Lib\site-packages\requests\x.py", '12345')
    [IO.File]::WriteAllText("$base\Projects\a\.venv\Lib\site-packages\requests-2.31.0.dist-info\top_level.txt", "requests`r`n")
    [IO.File]::WriteAllText("$base\Projects\a\.venv\Lib\site-packages\requests-2.31.0.dist-info\RECORD", '1234567890')
    # pipx, pip --user, conda (base and a named env), duplicate path given twice
    New-Item -ItemType Directory -Path "$user\.local\pipx\venvs\black\Lib\site-packages\black-24.1.0.dist-info", "$appd\Python\Python312\site-packages\six-1.16.0.dist-info",
        "$user\miniconda3\Lib\site-packages\numpy-1.26.0.dist-info", "$user\miniconda3\envs\ml\Lib\site-packages\scipy-1.11.0.dist-info" -Force | Out-Null
    $rows = @(Get-PackageInventory -ProjectRoots @("$base\Projects") -DevRoot $dev -UserProfile $user -AppData $appd -LocalAppData $loc -PipxHome "$user\.local\pipx")
    It 'finds Python packages in pipx, pip --user and conda, each only once' {
        (@($rows | Where-Object { $_.Owner -eq 'pipx: black' })).Count | Should Be 1
        (@($rows | Where-Object { $_.Name -eq 'six' })[0]).Scope | Should Be 'User'
        (@($rows | Where-Object { $_.Name -eq 'numpy' })[0]).Owner | Should Be 'conda: miniconda3 (base)'
        (@($rows | Where-Object { $_.Name -eq 'scipy' })[0]).Owner | Should Be 'conda: miniconda3\ml'
    }
    It 'compares versions as numbers and treats pre-releases as older' {
        Compare-PackageVersion '1.10.0' '1.9.0' | Should Be 1
        Compare-PackageVersion '2.0' '2.0.0' | Should Be 0
        Compare-PackageVersion '2.0rc1' '2.0' | Should Be -1
        Compare-PackageVersion '3.0.0-beta.2' '3.0.0' | Should Be -1
        Compare-PackageVersion '1.0.0' '1.0.1' | Should Be -1
        Compare-PackageVersion '20.1.0' '9.9.9' | Should Be 1
    }
    It 'flags older and newest copies of the same package without any network' {
        $st = @(Add-PackageStatus $rows | Where-Object { $_.Name -eq 'requests' })
        $st.Count | Should Be 3
        (@($st | Where-Object { $_.Version -eq '2.31.0' })[0]).Status | Should Be 'Older: newest on this PC is 2.32.0'
        (@($st | Where-Object { $_.Owner -eq 'b' })[0]).Status | Should Be 'Newest of 2 versions'
        (@(Add-PackageStatus $rows | Where-Object { $_.Name -eq 'six' })[0]).Status | Should Be ''
    }
    It 'does not call caches or interpreters duplicates' {
        $x = @((New-PackageRow 'Python' 'cpython (interpreter)' '3.12.4' 'Interpreter' 'uv' 'L' 'F'), (New-PackageRow 'Python' 'cpython (interpreter)' '3.11.0' 'Interpreter' 'uv' 'L' 'F'))
        (@(Add-PackageStatus $x | Where-Object { $_.Status }).Count) | Should Be 0
    }
    It 'treats Python names that differ only by - _ . and case as one package' {
        (Get-PackageKey (New-PackageRow 'Python' 'Typing_Extensions' '1' 'Project' 'a' 'L')) | Should Be (Get-PackageKey (New-PackageRow 'Python' 'typing-extensions' '2' 'Project' 'b' 'L'))
    }
    It 'lists every project that uses a package, with versions' {
        $row = @($rows | Where-Object { $_.Name -eq 'requests' })[0]
        $users = @(Get-PackageUsers $rows $row)
        $users.Count | Should Be 3
        $txt = Get-PackageUsageText $rows $row
        $txt | Should Match '2 different versions'
        $txt | Should Match '2\.31\.0'
    }
    It 'measures a Python package from dist-info and top_level.txt, and reports a missing folder' {
        $a = @($rows | Where-Object { $_.Name -eq 'requests' -and $_.Owner -eq 'a' })[0]
        $s = Get-PackageSize $a
        $s.Bytes | Should Be 25
        $s.Partial | Should Be $false
        (Get-PackageSize (New-PackageRow 'Python' 'gone' '1' 'Project' 'x' 'L' "$base\nothing")).Text | Should Be 'Not found'
    }
    It 'says a size is partial when the entry limit is hit' {
        $s = Get-PackageSize (@($rows | Where-Object { $_.Name -eq 'requests' -and $_.Owner -eq 'a' })[0]) 1
        $s.Partial | Should Be $true
        $s.Text | Should Match '^>= '
    }
    It 'old cached rows without a Folder still work' {
        $old = [pscustomobject]@{ Ecosystem = 'Node'; Name = 'x'; Version = '1'; Scope = 'Project'; Owner = 'p'; Location = 'L' }
        (Get-PackageSize $old).Text | Should Be 'Not found'
        { Add-PackageStatus @($old) | Out-Null } | Should Not Throw
    }
    It 'builds online lookups only for Python and Node, with safe names, and reads the answer' {
        Get-PackageOnlineUrl 'Python' 'requests' | Should Be 'https://pypi.org/pypi/requests/json'
        Get-PackageOnlineUrl 'Node' '@types/node' | Should Be 'https://registry.npmjs.org/@types%2Fnode/latest'
        { Get-PackageOnlineUrl 'Python' 'a b;rm' } | Should Throw
        { Get-PackageOnlineUrl 'VS Code' 'x.y' } | Should Throw
        Get-LatestPackageVersion 'Python' 'requests' { param($u) [pscustomobject]@{ info = [pscustomobject]@{ version = '9.9' } } } | Should Be '9.9'
        Get-LatestPackageVersion 'Node' 'left-pad' { param($u) [pscustomobject]@{ version = '1.3.0' } } | Should Be '1.3.0'
    }
}

Describe 'Dashboard string interpolation' {
    It 'never puts ? or : right after a bare $variable inside a double-quoted string' {
        # "$id?" reads the variable named "id?" and throws under StrictMode. Use "${id}?".
        $dash = Join-Path (Split-Path -Parent $PSScriptRoot) 'Dashboard.ps1'
        $bad = @(Select-String -LiteralPath $dash -Pattern '"[^"]*\$[A-Za-z_]\w*\?[^"]*"' | Where-Object { $_.Line -notmatch '\$\(' })
        $bad.Count | Should Be 0
    }
}

Describe 'Environment check' {
    $realLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"
    . "$engine\EnvCheck.ps1"
    $dev = Join-Path $TestDrive 'Dev'
    $uvPy = "$dev\SDKs\Python\cpython-3.12\python.exe"
    $globalPy = "$TestDrive\Programs\Python312\python.exe"
    $vars = @{ UV_CACHE_DIR = "$dev\Caches\uv" }
    $none = { param($n) @() }
    function Run-Check($py, $user, $resolve, $actual) {
        if ($null -eq $resolve) { $resolve = $none }
        if ($null -eq $actual) { $actual = $vars }
        @(Get-EnvCheck -DevRoot $dev -ProcessPath '' -UserPath $user -ExpectedVars $vars -ActualVars $actual -PythonInstalls $py -ResolveCommand $resolve)
    }
    $okPath = [string]$TestDrive
    It 'says Python is uv-managed but not on PATH (the "assistant could not find Python" case)' {
        $r = Run-Check @($uvPy) $okPath
        @($r | Where-Object { $_.Item -like 'Python is installed by uv*' }).Count | Should Be 1
        @($r | Where-Object { $_.Status -eq 'Warning' }).Count | Should Be 0
    }
    It 'warns about a global Python next to the uv one' {
        $r = Run-Check @($uvPy, $globalPy) $okPath
        @($r | Where-Object { $_.Item -eq 'Two separate Pythons' }).Count | Should Be 1
    }
    It 'warns about a global Python alone' {
        @(Run-Check @($globalPy) $okPath | Where-Object { $_.Item -like 'Global Python*' }).Count | Should Be 1
    }
    It 'flags the Windows Store python shortcut' {
        $store = { param($n) if ($n -eq 'python.exe') { @('C:\Users\x\AppData\Local\Microsoft\WindowsApps\python.exe') } else { @() } }
        @(Run-Check @() $okPath $store | Where-Object { $_.Item -like 'Windows Store*' }).Count | Should Be 1
    }
    It 'flags duplicate and missing PATH entries' {
        $r = Run-Check @($uvPy) "$okPath;$($okPath.ToUpper());$TestDrive\gone"
        @($r | Where-Object { $_.Item -like 'Duplicate*' }).Count | Should Be 1
        @($r | Where-Object { $_.Item -like '*do not exist*' }).Count | Should Be 1
    }
    It 'flags several copies of a tool' {
        $two = { param($n) if ($n -eq 'node.exe') { @('C:\a\node.exe', 'C:\b\node.exe') } else { @() } }
        @(Run-Check @($uvPy) $okPath $two | Where-Object { $_.Item -like 'node.exe*' }).Count | Should Be 1
    }
    It 'flags folder variables that are unset or different' {
        @(Run-Check @($uvPy) $okPath $none @{ UV_CACHE_DIR = '' } | Where-Object { $_.Item -like 'Folder variables*' }).Count | Should Be 1
        @(Run-Check @($uvPy) $okPath $none @{ UV_CACHE_DIR = 'C:\Other' } | Where-Object { $_.Item -like 'Folder variables*' }).Count | Should Be 1
        @(Run-Check @($uvPy) $okPath $none @{ UV_CACHE_DIR = "$dev\Caches\uv\" } | Where-Object { $_.Item -like 'Folder variables*' }).Count | Should Be 0
    }
    It 'reports OK when a real python is on PATH and nothing else is wrong' {
        $one = { param($n) if ($n -eq 'python.exe') { @('C:\Dev\SDKs\Python\x\python.exe') } else { @() } }
        $r = @(Run-Check @($uvPy) $okPath $one)
        $r.Count | Should Be 1
        $r[0].Status | Should Be 'OK'
    }
    It 'is read-only: no install, delete or environment-writing commands in the engine' {
        $src = Get-Content -LiteralPath "$engine\EnvCheck.ps1", "$engine\Check-Environment.ps1" -Raw | Out-String
        $src | Should Not Match 'Remove-Item|\.Delete\(|SetEnvironmentVariable|Set-ItemProperty|Start-Process|Invoke-Expression'
    }
    $env:LOCALAPPDATA = $realLocal
}

Describe 'Project dependency map' {
    $realLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"
    . "$engine\Dependencies.ps1"
    $dev = Join-Path $TestDrive 'DevD'
    $roots = Join-Path $TestDrive 'ProjD'
    $uvHome = "$dev\SDKs\Python\cpython-3.12.16"; $globalHome = "$TestDrive\GlobalPy"
    New-Item -ItemType Directory -Force $uvHome, $globalHome | Out-Null
    foreach ($h in $uvHome, $globalHome) { Set-Content "$h\python.exe" 'x' }
    function New-Proj($name, $files) {
        $d = Join-Path $roots $name; New-Item -ItemType Directory -Force $d | Out-Null
        foreach ($k in $files.Keys) { $f = Join-Path $d $k; New-Item -ItemType Directory -Force (Split-Path -Parent $f) | Out-Null; Set-Content -LiteralPath $f -Value $files[$k] }
    }
    New-Proj 'uvproj' @{ '.venv\pyvenv.cfg' = "home = $uvHome`r`nversion = 3.12.16"; 'pyproject.toml' = 'requires-python = ">=3.12"'; 'uv.lock' = '' }
    New-Proj 'globproj' @{ '.venv\pyvenv.cfg' = "home = $globalHome`r`nversion = 3.12.10"; 'requirements.txt' = 'x' }
    New-Proj 'brokenproj' @{ '.venv\pyvenv.cfg' = "home = $TestDrive\GonePython`r`nversion = 3.11.0"; 'requirements.txt' = 'x' }
    New-Proj 'nodeproj' @{ 'package.json' = '{"engines":{"node":">=20"},"packageManager":"pnpm@9.1.0"}' }
    New-Proj 'dotnet' @{ 'a.csproj' = '<Project><PropertyGroup><TargetFramework>net8.0</TargetFramework></PropertyGroup></Project>' }
    New-Proj 'unity' @{ 'ProjectSettings\ProjectVersion.txt' = 'm_EditorVersion: 2022.3.1f1' }
    New-Proj 'empty' @{ 'notes.txt' = 'hi' }
    $have = @{ 'node.exe' = 'C:\n\node.exe'; 'uv.exe' = 'C:\u\uv.exe' }
    $resolve = { param($n) if ($have.ContainsKey($n)) { $have[$n] } else { '' } }
    $rows = @(Get-ProjectDependencies -ProjectRoots @($roots) -DevRoot $dev -Resolve $resolve -UnityEditorRoot "$TestDrive\Unity")
    function Pick($proj, $like) { @($rows | Where-Object { $_.Project -eq $proj -and $_.Needs -like $like }) }
    It 'recognises a uv-managed Python as fine' {
        $r = @(Pick 'uvproj' 'Python 3.12.16*'); $r.Count | Should Be 1
        $r[0].Needs | Should Match 'uv-managed'; $r[0].Status | Should Be 'OK'
    }
    It 'marks a project that depends on a global Python' {
        $r = Pick 'globproj' 'Python*'; $r[0].Needs | Should Match 'global install'; $r[0].Status | Should Be 'Note'
    }
    It 'marks an environment whose Python is gone as Broken' { (Pick 'brokenproj' 'Python*')[0].Status | Should Be 'Broken' }
    It 'reads Node and the package manager from package.json' {
        (Pick 'nodeproj' 'Node.js')[0].Status | Should Be 'OK'
        (Pick 'nodeproj' 'Node.js')[0].Detail | Should Match '>=20'
        (Pick 'nodeproj' 'pnpm')[0].Status | Should Be 'Missing'
    }
    It 'reads .NET target frameworks and the uv tool of a uv project' {
        (Pick 'dotnet' '.NET SDK')[0].Detail | Should Match 'net8.0'
        (Pick 'dotnet' '.NET SDK')[0].Status | Should Be 'Missing'
        (Pick 'uvproj' 'uv')[0].Status | Should Be 'OK'
    }
    It 'checks the Unity editor version' { (Pick 'unity' 'Unity Editor')[0].Status | Should Be 'Missing' }
    It 'lists a project with nothing recognisable' { (Pick 'empty' '(nothing*')[0].Status | Should Be 'OK' }
    It 'gives the reverse view: which projects use each dependency' {
        $u = @(Get-DependencyUsers $rows)
        $g = @($u | Where-Object { $_.Needs -like '*global install*' })
        $g.Count | Should Be 1
        $g[0].UsedBy | Should Be 'globproj'
        $g[0].Notes | Should Be 1
    }
    It 'is read-only: no tool is run and nothing is written or deleted' {
        $src = Get-Content -LiteralPath "$engine\Dependencies.ps1", "$engine\List-Dependencies.ps1" -Raw | Out-String
        $src | Should Not Match 'Remove-Item|\.Delete\(|Start-Process|Invoke-Expression|Set-Content|Out-File|WriteAllText|SetEnvironmentVariable\('
    }
    $env:LOCALAPPDATA = $realLocal
}

Describe 'Project dependency map, external roots' {
    $realLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"
    . "$engine\Dependencies.ps1"
    $ext = Join-Path $TestDrive 'ExtRoot'; $arc = Join-Path $TestDrive 'ArcRoot'
    New-Item -ItemType Directory -Force "$ext\webapp", "$arc\oldtool", "$arc\.pcc-manifests" | Out-Null
    Set-Content "$ext\webapp\package.json" '{}'; Set-Content "$arc\oldtool\go.mod" 'go 1.22'
    $resolve = { param($n) '' }
    $rows = @(Get-ProjectDependencies -ProjectRoots @(
        [pscustomobject]@{ Root = $ext; Location = 'External' },
        [pscustomobject]@{ Root = $arc; Location = 'Archived (external)' }) -DevRoot "$TestDrive\D" -Resolve $resolve)
    It 'labels external and archived projects and skips .pcc- folders' {
        @($rows | Where-Object { $_.Project -eq '[External] webapp' }).Count | Should BeGreaterThan 0
        @($rows | Where-Object { $_.Project -eq '[Archived] oldtool' -and $_.Needs -eq 'Go' }).Count | Should Be 1
        @($rows | Where-Object { $_.Project -like '*pcc*' }).Count | Should Be 0
    }
    It 'still accepts plain path strings' {
        @(Get-ProjectDependencies -ProjectRoots @($ext) -DevRoot "$TestDrive\D" -Resolve $resolve | Where-Object { $_.Project -eq 'webapp' }).Count | Should BeGreaterThan 0
    }
    $env:LOCALAPPDATA = $realLocal
}

Describe 'Check cache, app users and AI brief' {
    $realLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"
    . "$engine\Dependencies.ps1"
    . "$engine\EnvCheck.ps1"
    . "$engine\Help.ps1"
    It 'returns nothing when no check was ever saved' { (Read-CheckCache 'Nope') -eq $null | Should Be $true }
    It 'saves and reads back rows, time and the external flag (one row stays an array)' {
        Write-CheckCache 'T1' @([pscustomobject]@{ Project = 'p'; Needs = 'n' }) @{ ExternalIncluded = $true }
        $c = Read-CheckCache 'T1'
        @($c.Rows).Count | Should Be 1
        $c.Rows[0].Project | Should Be 'p'
        $c.ExternalIncluded | Should Be $true
        (((Get-Date) - $c.Time).TotalMinutes -lt 2) | Should Be $true
    }
    It 'treats a damaged cache as no cache' {
        Set-Content -LiteralPath (Get-CheckCachePath 'T1') -Value '{ not json'
        (Read-CheckCache 'T1') -eq $null | Should Be $true
    }
    $rows = @(
        (New-DepRow 'tcl' 'Python 3.12.10 (global install)' 'd' 'Global Python: C:\Py\Python312\python.exe (x)' 'Note'),
        (New-DepRow 'poe' 'Python 3.12.16 (uv-managed)' 'd' 'uv-managed: C:\Dev\SDKs\Python\x\python.exe' 'OK'),
        (New-DepRow 'web' 'Node.js' 'd' 'C:\Program Files\nodejs\node.exe' 'OK'),
        (New-DepRow 'web' 'npm' 'd' 'C:\Program Files\nodejs\npm.cmd' 'OK'),
        (New-DepRow 'web' 'Git' 'd' 'C:\Program Files\Git\cmd\git.exe' 'OK'))
    It 'finds the projects that use a program by install folder' {
        @(Get-AppUserNames (Get-AppUsers $rows 'Python 3.12.10 (64-bit)' 'C:\Py\Python312')) -join ',' | Should Be 'tcl'
        @(Get-AppUserNames (Get-AppUsers $rows 'Node.js' 'C:\Program Files\nodejs\')) -join ',' | Should Be 'web'
    }
    It 'matches by name only on a whole word (GitHub CLI is not Git)' {
        @(Get-AppUsers $rows 'Git' '').Count | Should Be 1
        @(Get-AppUsers $rows 'GitHub CLI' '').Count | Should Be 0
    }
    It 'copes with a program nobody uses (empty result)' {
        @(Get-AppUserNames (Get-AppUsers $rows '7-Zip' 'C:\Program Files\7-Zip')).Count | Should Be 0
        @(Get-AppUserNames $null).Count | Should Be 0
    }
    It 'does not blame the uv Python on the global Python app' {
        @(Get-AppUserNames (Get-AppUsers $rows 'Python 3.12.10 (64-bit)' 'C:\Py\Python312')) -contains 'poe' | Should Be $false
    }
    It 'maps a winget id to installed programs' {
        $apps = @([pscustomobject]@{ Name = 'Python 3.12.10 (64-bit)'; Location = 'x' }, [pscustomobject]@{ Name = 'Node.js'; Location = 'y' }, [pscustomobject]@{ Name = 'GitHub CLI'; Location = 'z' }, [pscustomobject]@{ Name = 'Git'; Location = 'g' })
        @(Find-AppsForPackageId $apps 'Python.Python.3.12').Count | Should Be 1
        @(Find-AppsForPackageId $apps 'OpenJS.NodeJS.LTS')[0].Name | Should Be 'Node.js'
        @(Find-AppsForPackageId $apps 'Git.Git').Count | Should Be 1
    }
    $dev = Join-Path $TestDrive 'DevB'
    $facts = Get-AiEnvironmentFacts -DevRoot $dev -ProjectRoots @("$dev\ActiveProjects") -ExpectedVars @{ UV_CACHE_DIR = "$dev\Caches\uv" } -ActualVars @{ UV_CACHE_DIR = "$dev\Caches\uv" } `
        -PythonInstalls @("$dev\SDKs\Python\cp312\python.exe", 'C:\Py\Python312\python.exe') -DepRows $rows -Now ([datetime]'2026-12-04 10:00') `
        -ResolveCommand { param($n) if ($n -eq 'uv.exe') { @('C:\u\uv.exe') } else { @() } }
    It 'says plainly that Python is off PATH on purpose and where it really is' {
        $facts | Should Match 'NOT on PATH on purpose'
        $facts | Should Match ([regex]::Escape('cp312\python.exe'))
        $facts | Should Match ([regex]::Escape('uv: C:\u\uv.exe'))
    }
    It 'warns agents off the global Python and lists what each project uses' {
        $facts | Should Match ([regex]::Escape('global Python also exists: C:\Py\Python312'))
        $facts | Should Match 'tcl: Python 3.12.10 \(global install\)'
        $facts | Should Match 'web: Node.js, npm, Git'
        $facts | Should Match '2026-12-04 10:00'
    }
    It 'does not claim Python is off PATH when a real one is on PATH' {
        $f2 = Get-AiEnvironmentFacts -DevRoot $dev -ProjectRoots @('x') -ExpectedVars @{} -ActualVars @{} -PythonInstalls @() -ResolveCommand { param($n) if ($n -eq 'python.exe') { @('C:\Py\python.exe') } else { @() } }
        $f2 | Should Match ([regex]::Escape('resolves to: C:\Py\python.exe'))
        $f2 | Should Not Match 'NOT on PATH on purpose'
    }
    $env:LOCALAPPDATA = $realLocal
}

Describe 'App users: python.org installs have no install folder' {
    $realLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"
    . "$engine\Dependencies.ps1"
    $rows = @((New-DepRow 'tcl' 'Python 3.12.10 (global install)' 'd' 'Global Python: C:\Py\python.exe (x)' 'Note'))
    It 'matches by version when the program has no location' {
        @(Get-AppUsers $rows 'Python 3.12.10 (64-bit)' '').Count | Should Be 1
        @(Get-AppUsers $rows 'Python 3.12.10 Core Interpreter (64-bit)' '').Count | Should Be 1
    }
    It 'does not match another Python version' {
        @(Get-AppUsers $rows 'Python 3.14.1 (64-bit)' '').Count | Should Be 0
        @(Get-AppUsers $rows 'Python 3.12.1 (64-bit)' '').Count | Should Be 0
    }
    $env:LOCALAPPDATA = $realLocal
}
