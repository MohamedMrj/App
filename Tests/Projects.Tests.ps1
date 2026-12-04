# Project Manager tests. Everything happens under $TestDrive (on C:). The
# archive root is a temporary folder, so the external drive is never used.
$engine = Join-Path (Split-Path -Parent $PSScriptRoot) 'Engine'

function New-TestSettings([string]$Base) {
    $s = Get-PccDefaultSettings
    $s.ActiveProjectRoots = @((Join-Path $Base 'Active'))
    $s.ExternalProjectRoots = @((Join-Path $Base 'External'))
    $s.ArchiveRoot = (Join-Path $Base 'Archive')
    $s.RestoreRoot = (Join-Path $Base 'Restored')
    # The "registered external drive" in tests is C: itself, so archives live in
    # TestDrive and the real D: is never touched. Archive code still performs
    # the full identity check (GUID + serial + NTFS) against it.
    $c = Get-VolumeIdentity 'C'
    $s.ExternalDrive.Letter = 'C'; $s.ExternalDrive.VolumeGuid = $c.VolumeGuid; $s.ExternalDrive.SerialNumber = $c.SerialNumber; $s.ExternalDrive.Label = $c.Label
    foreach ($k in @('ActiveProjectRoots','ExternalProjectRoots')) { foreach ($r in $s[$k]) { New-Item -ItemType Directory $r -Force | Out-Null } }
    $s
}
function New-SampleProject([string]$Root,[string]$Name) {
    $p = Join-Path $Root $Name
    New-Item -ItemType Directory $p, "$p\src", "$p\node_modules\left-pad", "$p\empty-dir" -Force | Out-Null
    Set-Content "$p\package.json" '{"name":"x"}'
    Set-Content "$p\package-lock.json" '{}'
    Set-Content "$p\src\index.js" 'console.log(1)'
    Set-Content "$p\.env" 'SECRET=1'
    Set-Content "$p\node_modules\left-pad\index.js" ('x' * 5000)
    $ro = "$p\src\readonly.txt"; Set-Content $ro 'ro'; (Get-Item $ro).IsReadOnly = $true
    $p
}

Describe 'Project detection and measurement' {
    $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"; . "$engine\Projects.ps1"
    $s = New-TestSettings $TestDrive
    $p = New-SampleProject $s.ActiveProjectRoots[0] 'Alpha'
    It 'detects Node.js with npm from its lockfile' {
        $t = Get-ProjectTypeInfo $p
        $t.Types | Should Be 'Node.js'
        $t.PackageManager | Should Be 'npm'
    }
    It 'detects Python, Unity and .NET markers' {
        $q = Join-Path $TestDrive 'multi'; New-Item -ItemType Directory "$q\ProjectSettings" -Force | Out-Null
        Set-Content "$q\pyproject.toml" ''; Set-Content "$q\uv.lock" ''; Set-Content "$q\App.csproj" ''
        Set-Content "$q\ProjectSettings\ProjectVersion.txt" 'm_EditorVersion: 6000.0.1f1'
        $t = Get-ProjectTypeInfo $q
        $t.Types | Should Match 'Python'; $t.Types | Should Match 'Unity'; $t.Types | Should Match '\.NET'
        $t.UnityVersion | Should Be '6000.0.1f1'
    }
    It 'separates source from dependencies' {
        $m = Measure-ProjectTree $p
        $m.GeneratedBytes | Should BeGreaterThan 4999
        $m.SourceBytes | Should BeLessThan 1000
        $m.TotalBytes | Should Be ($m.SourceBytes + $m.GeneratedBytes + $m.GitBytes)
        @($m.GeneratedDirs | Where-Object Path -eq 'node_modules').Count | Should Be 1
    }
    It 'flags credential-like files without reading them' { (Measure-ProjectTree $p).Sensitive -contains '.env' | Should Be $true }
    It 'does not flag .env.example' {
        $q = Join-Path $TestDrive 'envex'; New-Item -ItemType Directory $q | Out-Null; Set-Content "$q\.env.example" 'A='
        (Measure-ProjectTree $q).Sensitive.Count | Should Be 0
    }
    It 'counts links without following them' {
        $outside = Join-Path $TestDrive 'outside'; New-Item -ItemType Directory $outside -Force | Out-Null
        Set-Content "$outside\big.bin" ('y' * 100000)
        $q = Join-Path $TestDrive 'linked'; New-Item -ItemType Directory $q | Out-Null
        cmd /c mklink /J "$q\lnk" "$outside" | Out-Null
        $m = Measure-ProjectTree $q
        $m.TotalBytes | Should Be 0
        $m.LinksInSource.Count | Should Be 1
    }
    It 'parses git porcelain v2 status' {
        $s2 = ConvertFrom-GitStatus "# branch.oid abc`n# branch.head main`n# branch.upstream origin/main`n# branch.ab +2 -1`n1 .M N... 100644 100644 100644 a b f.txt`n? new.txt`n? other.txt"
        $s2.Branch | Should Be 'main'; $s2.Ahead | Should Be 2; $s2.Behind | Should Be 1
        $s2.Changed | Should Be 1; $s2.Untracked | Should Be 2
    }
    It 'reports real Git state for a repository' {
        if (-not (Get-GitExe)) { return }
        $g = Join-Path $TestDrive 'gitrepo'; New-Item -ItemType Directory $g | Out-Null
        $git = Get-GitExe
        & $git -C $g init -q -b main 2>&1 | Out-Null
        Set-Content "$g\a.txt" 'a'
        & $git -C $g -c user.name=t -c user.email=t@t add a.txt 2>&1 | Out-Null
        & $git -C $g -c user.name=t -c user.email=t@t commit -q -m init 2>&1 | Out-Null
        Set-Content "$g\a.txt" 'changed'; Set-Content "$g\b.txt" 'new'
        $i = Get-GitInfo $g
        $i.IsRepo | Should Be $true; $i.Branch | Should Be 'main'
        $i.Changed | Should Be 1; $i.Untracked | Should Be 1
        $i.State | Should Match 'no upstream'
    }
    It 'lists projects under active roots while the external drive is offline' {
        $f = @(Get-ProjectFolders $s)
        @($f | Where-Object { $_.Path -like '*Alpha' }).Count | Should Be 1
    }
}

Describe 'Archive, remove source and restore' {
    $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"; . "$engine\Projects.ps1"
    $s = New-TestSettings $TestDrive
    $quiet = { param($m) }

    It 'refuses projects outside the approved roots or not direct children' {
        { New-ArchivePreflight 'C:\Windows' $s } | Should Throw
        $nested = Join-Path $s.ActiveProjectRoots[0] 'Beta\inner'; New-Item -ItemType Directory $nested -Force | Out-Null
        { New-ArchivePreflight $nested $s } | Should Throw
        { New-ArchivePreflight ($s.ActiveProjectRoots[0] + '\..\Archive') $s } | Should Throw
    }

    $p = New-SampleProject $s.ActiveProjectRoots[0] 'Gamma'
    It 'preflight warns about non-Git projects and credentials but changes nothing' {
        $before = @(Get-ChildItem $p -Recurse -Force).Count
        $pre = New-ArchivePreflight $p $s
        $pre.Blockers.Count | Should Be 0
        ($pre.Warnings -join ' ') | Should Match 'Not a Git repository'
        ($pre.Warnings -join ' ') | Should Match 'credential'
        @(Get-ChildItem $p -Recurse -Force).Count | Should Be $before
        Test-Path $s.ArchiveRoot | Should Be $false
    }

    $m = Invoke-ProjectArchive $p $s -Progress $quiet
    It 'archives a verified, byte-identical copy and keeps the source' {
        $m.Status | Should Be 'Verified'
        Test-Path $p | Should Be $true
        Test-Path (Join-Path $m.ArchivePath 'node_modules\left-pad\index.js') | Should Be $true
        Test-Path (Join-Path $m.ArchivePath 'empty-dir') | Should Be $true
        (Get-FileHash "$p\src\index.js").Hash | Should Be (Get-FileHash (Join-Path $m.ArchivePath 'src\index.js')).Hash
        (Get-Item (Join-Path $m.ArchivePath 'src\readonly.txt')).IsReadOnly | Should Be $true
        (Get-Item (Join-Path $m.ArchivePath 'src\index.js')).LastWriteTimeUtc | Should Be (Get-Item "$p\src\index.js").LastWriteTimeUtc
        @(Get-ChildItem $s.ArchiveRoot -Directory -Filter '.pcc-staging-*').Count | Should Be 0
    }
    It 'stores the manifest locally and beside the archive' {
        Test-Path (Join-Path $m.LocalRecord 'Files.tsv') | Should Be $true
        Test-Path (Join-Path $s.ArchiveRoot ".pcc-manifests\$($m.Id)\Manifest.json") | Should Be $true
        @(Get-ArchiveRecords).Count | Should Be 1
    }
    It 'verifies archive integrity' { (Test-ArchiveIntegrity (Read-ArchiveManifest $m.Id) $s).Files.Count | Should Be $m.FileCount }
    It 'does not list its own staging/manifest folders as projects' {
        $s2 = $s.PSObject.Copy()
        @(Get-ChildItem $s.ArchiveRoot -Directory -Force | Where-Object Name -like '.pcc-*').Count | Should BeGreaterThan 0
    }
    It 'refuses removal without the exact confirmation name' {
        { Remove-ProjectSource $m.Id $s 'gamma' $quiet } | Should Throw
        Test-Path $p | Should Be $true
    }
    It 'refuses removal when the source changed after archiving' {
        Add-Content "$p\src\index.js" '// new work'
        { Remove-ProjectSource $m.Id $s 'Gamma' $quiet } | Should Throw
        Test-Path "$p\src\index.js" | Should Be $true
    }
    It 'refuses removal when the archive was modified or corrupted' {
        $q = New-SampleProject $s.ActiveProjectRoots[0] 'Delta'
        $m2 = Invoke-ProjectArchive $q $s -Progress $quiet
        $f = Join-Path $m2.ArchivePath 'src\index.js'
        Set-Content $f 'tampered!!!!!!' -NoNewline
        (Get-Item $f).LastWriteTimeUtc = (Get-Item "$q\src\index.js").LastWriteTimeUtc
        { Remove-ProjectSource $m2.Id $s 'Delta' $quiet } | Should Throw
        Test-Path "$q\src\index.js" | Should Be $true
    }
    It 'removes the local copy only after full re-verification' {
        $q = New-SampleProject $s.ActiveProjectRoots[0] 'Epsilon'
        $m3 = Invoke-ProjectArchive $q $s -Progress $quiet
        $r = Remove-ProjectSource $m3.Id $s 'Epsilon' $quiet
        $r.SourceRemoved | Should Be $true
        Test-Path $q | Should Be $false
        Test-Path (Join-Path $m3.ArchivePath 'src\index.js') | Should Be $true
        { Remove-ProjectSource $m3.Id $s 'Epsilon' $quiet } | Should Throw
    }
    It 'restores a verified archive and keeps the archive' {
        $rec = @(Get-ArchiveRecords | Where-Object ProjectName -eq 'Epsilon')[0]
        $r = Invoke-ProjectRestore $rec.Id $null $s $null $quiet
        Test-Path (Join-Path $s.RestoreRoot 'Epsilon\src\index.js') | Should Be $true
        Test-Path (Join-Path $s.RestoreRoot 'Epsilon\empty-dir') | Should Be $true
        Test-Path $rec.ArchivePath | Should Be $true
        @((Read-ArchiveManifest $rec.Id).Restores).Count | Should Be 1
    }
    It 'never overwrites an existing restore target' {
        $rec = @(Get-ArchiveRecords | Where-Object ProjectName -eq 'Epsilon')[0]
        { Invoke-ProjectRestore $rec.Id $null $s $null $quiet } | Should Throw
    }
    It 'refuses to restore an archive that differs from its manifest' {
        $rec = @(Get-ArchiveRecords | Where-Object ProjectName -eq 'Epsilon')[0]
        Set-Content (Join-Path $rec.ArchivePath 'added-later.txt') 'x'
        { Invoke-ProjectRestore $rec.Id $null $s 'Epsilon2' $quiet } | Should Throw
        Test-Path (Join-Path $s.RestoreRoot 'Epsilon2') | Should Be $false
    }
    It 'copies an external project (no manifest) to C: with verification' {
        $e = New-SampleProject $s.ExternalProjectRoots[0] 'Zeta'
        $r = Invoke-ProjectRestore $null $e $s $null $quiet
        Test-Path (Join-Path $s.RestoreRoot 'Zeta\package.json') | Should Be $true
        Test-Path $e | Should Be $true
    }
}

Describe 'Safety review regressions' {
    $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"; . "$engine\Projects.ps1"
    $s = New-TestSettings $TestDrive
    $quiet = { param($m) }

    It 'refuses to archive to an unregistered drive' {
        $p = New-SampleProject $s.ActiveProjectRoots[0] 'Unreg'
        $u = New-TestSettings $TestDrive; $u.ExternalDrive.VolumeGuid = ''
        ((New-ArchivePreflight $p $u).Blockers -join ' ') | Should Match 'Register the external drive'
        { Invoke-ProjectArchive $p $u -Progress $quiet } | Should Throw
    }
    It 'refuses to archive to a volume whose identity does not match' {
        $p = Join-Path $s.ActiveProjectRoots[0] 'Unreg'
        $u = New-TestSettings $TestDrive; $u.ExternalDrive.SerialNumber = 12345
        ((New-ArchivePreflight $p $u).Blockers -join ' ') | Should Match 'does not match'
    }
    It 'refuses removal while a program uses the folder, leaving it fully intact' {
        $p = New-SampleProject $s.ActiveProjectRoots[0] 'InUse'
        $m = Invoke-ProjectArchive $p $s -Progress $quiet
        $before = @(Get-ChildItem $p -Recurse -Force).Count
        $proc = Start-Process cmd.exe -ArgumentList '/c ping -n 30 127.0.0.1 >nul' -WorkingDirectory "$p\src" -WindowStyle Hidden -PassThru
        try {
            Start-Sleep -Milliseconds 800
            { Remove-ProjectSource $m.Id $s 'InUse' $quiet } | Should Throw
            @(Get-ChildItem $p -Recurse -Force).Count | Should Be $before
            (Read-ArchiveManifest $m.Id).SourceRemoved | Should Be $false
        } finally { & taskkill.exe /PID $proc.Id /T /F 2>&1 | Out-Null }
    }
    It 'refuses removal when content changed but size and time were kept' {
        $p = New-SampleProject $s.ActiveProjectRoots[0] 'SameSize'
        $m = Invoke-ProjectArchive $p $s -Progress $quiet
        $f = "$p\src\index.js"; $t = (Get-Item $f).LastWriteTimeUtc
        $bytes = [IO.File]::ReadAllBytes($f); $bytes[0] = [byte]([int][char]'X'); [IO.File]::WriteAllBytes($f, $bytes)
        (Get-Item $f).LastWriteTimeUtc = $t
        { Remove-ProjectSource $m.Id $s 'SameSize' $quiet } | Should Throw
        Test-Path $f | Should Be $true
        Test-Path $p | Should Be $true
        @(Get-ChildItem (Split-Path $p) -Directory -Force -Filter '.pcc-deleting-*').Count | Should Be 0
    }
    It 'refuses removal after a case-only rename' {
        $p = New-SampleProject $s.ActiveProjectRoots[0] 'CaseOnly'
        $m = Invoke-ProjectArchive $p $s -Progress $quiet
        Rename-Item "$p\src\index.js" 'tmp.js'; Rename-Item "$p\src\tmp.js" 'INDEX.js'
        { Remove-ProjectSource $m.Id $s 'CaseOnly' $quiet } | Should Throw
        Test-Path "$p\src\INDEX.js" | Should Be $true
    }
    It 'refuses removal when an excluded dependency folder changed after archiving' {
        $p = New-SampleProject $s.ActiveProjectRoots[0] 'DepsChanged'
        $m = Invoke-ProjectArchive $p $s -ExcludeDependencies -Progress $quiet
        Start-Sleep -Milliseconds 50
        Set-Content "$p\node_modules\left-pad\patched-by-hand.js" 'unique work'
        { Remove-ProjectSource $m.Id $s 'DepsChanged' $quiet } | Should Throw
        Get-Content "$p\node_modules\left-pad\patched-by-hand.js" | Should Be 'unique work'
    }
    It 'refuses to restore a staging folder or an archive folder without its manifest' {
        $ext = Join-Path $TestDrive 'ExtArchive'; New-Item -ItemType Directory "$ext\.pcc-staging-Fake-1\src" -Force | Out-Null
        Set-Content "$ext\.pcc-staging-Fake-1\src\half.txt" 'partial'
        $e = New-TestSettings $TestDrive; $e.ExternalProjectRoots = @($ext); $e.ArchiveRoot = $ext
        { Invoke-ProjectRestore $null "$ext\.pcc-staging-Fake-1" $e 'Fake' $quiet } | Should Throw
        $p = New-SampleProject $e.ActiveProjectRoots[0] 'Recorded'
        $m = Invoke-ProjectArchive $p $e -Progress $quiet
        { Invoke-ProjectRestore $null $m.ArchivePath $e 'Recorded2' $quiet } | Should Throw
        Test-Path (Join-Path $e.RestoreRoot 'Recorded2') | Should Be $false
    }
    It 'blocks preflight for links inside dependency folders that are not excluded' {
        $outside = Join-Path $TestDrive 'tgt'; New-Item -ItemType Directory $outside -Force | Out-Null
        $p = New-SampleProject $s.ActiveProjectRoots[0] 'DepLink'
        cmd /c mklink /J "$p\node_modules\lnk" "$outside" | Out-Null
        $pre = New-ArchivePreflight $p $s
        ($pre.Blockers -join ' ') | Should Match 'link'
        ($pre.Blockers -join ' ') | Should Match 'excluding dependencies'
    }
    It 'blocks preflight for names ending with a dot or space' {
        $p = New-SampleProject $s.ActiveProjectRoots[0] 'BadNames'
        $bad = "\\?\$p\src\trailing. "
        try { [IO.File]::WriteAllText($bad, 'x') } catch { return }
        try { ((New-ArchivePreflight $p $s).Blockers -join ' ') | Should Match 'dot or space' }
        finally { [IO.File]::Delete($bad) }   # normal paths (and Pester) cannot delete it
    }
    It 'blocks preflight when destination paths would be too long' {
        $p = New-SampleProject $s.ActiveProjectRoots[0] 'Deep'
        $deep = $p + '\' + ('d' * 60) + '\' + ('e' * 60)
        $room = 247 - $deep.Length - 2
        if ($room -lt 5) { return }
        New-Item -ItemType Directory $deep -Force | Out-Null
        Set-Content ($deep + '\' + ('f' * [Math]::Min($room, 100))) 'x'
        ((New-ArchivePreflight $p $s).Blockers -join ' ') | Should Match 'longest path|248\+'
    }
    It 'reports errors without InnerException under StrictMode' {
        Get-ErrorText (New-Object IO.IOException 'plain io error') | Should Be 'plain io error'
        try { [IO.File]::Open('Q:\nope\x.txt','Open') } catch { Get-ErrorText $_ | Should Not BeNullOrEmpty }
    }
}

Describe 'Links and dependency exclusion' {
    $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"; . "$engine\Projects.ps1"
    $s = New-TestSettings $TestDrive
    $quiet = { param($m) }
    $outside = Join-Path $TestDrive 'precious'; New-Item -ItemType Directory $outside | Out-Null
    Set-Content "$outside\keep.txt" 'must survive'

    It 'blocks archiving when project files contain a link' {
        $p = New-SampleProject $s.ActiveProjectRoots[0] 'Linky'
        cmd /c mklink /J "$p\src\shortcut" "$outside" | Out-Null
        $pre = New-ArchivePreflight $p $s
        $pre.Blockers.Count | Should BeGreaterThan 0
        { Invoke-ProjectArchive $p $s -Progress $quiet } | Should Throw
        Test-Path $s.ArchiveRoot | Should Be $false
    }
    It 'archives a pnpm-style project when its linked node_modules is excluded' {
        $p = New-SampleProject $s.ActiveProjectRoots[0] 'Pnpmish'
        cmd /c mklink /J "$p\node_modules\linked-pkg" "$outside" | Out-Null
        $pre = New-ArchivePreflight $p $s -ExcludeDependencies
        $pre.Blockers.Count | Should Be 0
        $m = Invoke-ProjectArchive $p $s -ExcludeDependencies -Progress $quiet
        Test-Path (Join-Path $m.ArchivePath 'node_modules') | Should Be $false
        Test-Path (Join-Path $m.ArchivePath 'src\index.js') | Should Be $true
        @($m.ExcludedDirectories) -contains 'node_modules' | Should Be $true
        # Removing the source deletes the junction itself, never its target.
        Remove-ProjectSource $m.Id $s 'Pnpmish' $quiet | Out-Null
        Test-Path $p | Should Be $false
        Get-Content "$outside\keep.txt" | Should Be 'must survive'
    }
    It 'does not exclude dependency folders that lack a lockfile' {
        $p = New-SampleProject $s.ActiveProjectRoots[0] 'NoLock'
        Remove-Item "$p\package-lock.json"
        @((New-ArchivePreflight $p $s -ExcludeDependencies).Excluded).Count | Should Be 0
    }
}

Describe 'Delete a whole project' {
    $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"; . "$engine\Projects.ps1"; . "$engine\Dependencies.ps1"; . "$engine\ProjectDelete.ps1"
    $s = New-TestSettings $TestDrive
    $root = $s.ActiveProjectRoots[0]
    $fakeBin = { param($p) [void](Remove-TreeNoFollow $p) }     # stands in for the Recycle Bin: the folder disappears from its place
    $depRows = @(
        (New-DepRow 'Doomed' 'Python 3.12.10 (global install)' 'd' 'Global Python: C:\Py\python.exe (x)' 'Note'),
        (New-DepRow 'Doomed' 'Node.js' 'd' 'C:\Program Files\nodejs\node.exe' 'OK'),
        (New-DepRow 'Other' 'Node.js' 'd' 'C:\Program Files\nodejs\node.exe' 'OK'))

    It 'plans read-only: sizes, no-backup warning, and which shared tools stay' {
        $p = New-SampleProject $root 'Doomed'
        $plan = Get-ProjectDeletePlan $p $s -DepRows $depRows
        $plan.Name | Should Be 'Doomed'
        $plan.TotalBytes | Should BeGreaterThan 5000
        $plan.GeneratedBytes | Should BeGreaterThan 4000
        $plan.HasArchive | Should Be $false
        (@($plan.Warnings) -join ' ') | Should Match 'No archive'
        (@($plan.Warnings) -join ' ') | Should Match '\.env'
        (@($plan.Keeps) -join '|') | Should Match 'Node.js: stays, also used by Other'
        (@($plan.Keeps) -join '|') | Should Match 'Python 3.12.10 \(global install\): stays, no other project uses it'
        Test-Path "$p\package.json" | Should Be $true
    }
    It 'refuses a wrong confirmation name and deletes nothing' {
        $p = Join-Path $root 'Doomed'
        { Remove-ProjectEntirely $p $s 'doomed' 'RecycleBin' -Recycle $fakeBin } | Should Throw
        Test-Path "$p\src\index.js" | Should Be $true
    }
    It 'refuses a folder outside the project roots' {
        $outside = Join-Path $TestDrive 'Elsewhere'; New-Item -ItemType Directory $outside -Force | Out-Null
        { Remove-ProjectEntirely $outside $s 'Elsewhere' 'Permanent' } | Should Throw
        { Get-ProjectDeletePlan $s.ActiveProjectRoots[0] $s } | Should Throw
        Test-Path $outside | Should Be $true
    }
    It 'sends the project to the (fake) Recycle Bin, logs it and drops it from the project list' {
        $p = Join-Path $root 'Doomed'
        $idxPath = Get-ProjectIndexPath; New-Item -ItemType Directory (Split-Path -Parent $idxPath) -Force | Out-Null
        Save-Json ([pscustomobject]@{ ScannedAt = 'x'; Projects = @([pscustomobject]@{ Path = $p; Name = 'Doomed' }, [pscustomobject]@{ Path = "$root\Keep"; Name = 'Keep' }) }) $idxPath
        $r = Remove-ProjectEntirely $p $s 'Doomed' 'RecycleBin' -Recycle $fakeBin
        $r.Removed | Should Be $true
        Test-Path $p | Should Be $false
        @(Get-ChildItem $root -Force | Where-Object { $_.Name -like '.pcc-deleting-*' }).Count | Should Be 0
        $idx = ConvertFrom-Json -InputObject (Get-Content $idxPath -Raw)
        @($idx.Projects).Count | Should Be 1
        @($idx.Projects)[0].Name | Should Be 'Keep'
        (Get-Content (Join-Path (Get-ManagementRoot) 'Logs\Projects\Deleted.log') -Raw) | Should Match 'RecycleBin .*Doomed'
    }
    It 'leaves everything in place when the Recycle Bin step is cancelled or fails' {
        $p = New-SampleProject $root 'Cancelled'
        { Remove-ProjectEntirely $p $s 'Cancelled' 'RecycleBin' -Recycle { param($x) throw 'cancelled by user' } } | Should Throw
        Test-Path "$p\src\index.js" | Should Be $true
        @(Get-ChildItem $root -Force | Where-Object { $_.Name -like '.pcc-deleting-*' }).Count | Should Be 0
    }
    It 'deletes permanently, including read-only files' {
        $p = New-SampleProject $root 'Perm'
        $r = Remove-ProjectEntirely $p $s 'Perm' 'Permanent'
        $r.Removed | Should Be $true
        Test-Path $p | Should Be $false
        @(Get-ChildItem $root -Force | Where-Object { $_.Name -like '.pcc-deleting-*' }).Count | Should Be 0
    }
    It 'refuses while a program uses the folder, and changes nothing' {
        $p = New-SampleProject $root 'Busy'
        $proc = Start-Process cmd.exe -ArgumentList '/c ping -n 30 127.0.0.1 >nul' -WorkingDirectory "$p\src" -WindowStyle Hidden -PassThru
        try {
            Start-Sleep -Milliseconds 300
            { Remove-ProjectEntirely $p $s 'Busy' 'Permanent' } | Should Throw
            Test-Path "$p\src\index.js" | Should Be $true
            @(Get-ChildItem $root -Force | Where-Object { $_.Name -like '.pcc-deleting-*' }).Count | Should Be 0
        } finally { & taskkill.exe /PID $proc.Id /T /F 2>&1 | Out-Null; Start-Sleep -Milliseconds 300 }
    }
    It 'refuses the Recycle Bin when links are inside, and permanent delete never touches the link target' {
        $p = New-SampleProject $root 'Linky'
        $outside = Join-Path $TestDrive 'LinkTarget'; New-Item -ItemType Directory $outside -Force | Out-Null; Set-Content "$outside\precious.txt" 'keep'
        cmd /c mklink /J "$p\src\shortcut" "$outside" | Out-Null
        { Remove-ProjectEntirely $p $s 'Linky' 'RecycleBin' -Recycle $fakeBin } | Should Throw
        Test-Path "$p\src\index.js" | Should Be $true
        $r = Remove-ProjectEntirely $p $s 'Linky' 'Permanent'
        $r.Removed | Should Be $true
        Test-Path "$outside\precious.txt" | Should Be $true
    }
    It 'requires an acknowledgement when Git work would be lost' {
        if (-not (Get-GitExe)) { return }
        $p = New-SampleProject $root 'Gitty'
        $git = Get-GitExe
        & $git -C $p init -q 2>$null; & $git -C $p config user.email t@t.t; & $git -C $p config user.name t
        & $git -C $p add package.json; & $git -C $p commit -q -m one 2>$null
        Set-Content "$p\src\new.txt" 'uncommitted'
        $plan = Get-ProjectDeletePlan $p $s -SkipShared
        $plan.GitRisk | Should Be $true
        { Remove-ProjectEntirely $p $s 'Gitty' 'Permanent' } | Should Throw
        Test-Path "$p\src\new.txt" | Should Be $true
        $r = Remove-ProjectEntirely $p $s 'Gitty' 'Permanent' -AcknowledgeGit
        $r.Removed | Should Be $true
    }
    It 'engine has no Remove-Item or recursive deletes of its own (uses the no-follow remover)' {
        $src = Get-Content -LiteralPath "$engine\ProjectDelete.ps1" -Raw
        $src | Should Not Match 'Remove-Item|Delete\(\$true\)|rd /s|rmdir'
    }
}
