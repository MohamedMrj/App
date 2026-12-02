# Pester 3.4 syntax.
$engine = Join-Path (Split-Path -Parent $PSScriptRoot) 'Engine'

Describe 'Snapshot reading (regression: PS 5.1 JSON arrays)' {
    $realLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"
    It 'enumerates a one-element JSON array as one row' {
        $p = Join-Path $TestDrive 'one.json'
        Save-Json @([pscustomobject]@{ Drive='C'; UsedBytes=1 }) $p
        $rows = @(Read-SnapshotRows $p 'Drive')
        $rows.Count | Should Be 1
        $rows[0].Drive | Should Be 'C'
    }
    It 'enumerates a multi-element JSON array row by row' {
        $p = Join-Path $TestDrive 'two.json'
        Save-Json @([pscustomobject]@{ Drive='C' },[pscustomobject]@{ Drive='D' }) $p
        @(Read-SnapshotRows $p 'Drive').Count | Should Be 2
    }
    It 'rejects rows without the required property' {
        $p = Join-Path $TestDrive 'bad.json'
        Save-Json @([pscustomobject]@{ Other=1 }) $p
        { @(Read-SnapshotRows $p 'Drive') } | Should Throw
    }
    It 'detects added, removed and changed applications' {
        $a = @([pscustomobject]@{Id='1';Name='A';Version='1';Location=''},[pscustomobject]@{Id='2';Name='B';Version='1';Location=''})
        $b = @([pscustomobject]@{Id='1';Name='A';Version='2';Location=''},[pscustomobject]@{Id='3';Name='C';Version='1';Location=''})
        $c = @(Get-AppChanges $a $b)
        ($c | Where-Object Change -eq 'Changed').Name | Should Be 'A'
        ($c | Where-Object Change -eq 'Added').Name | Should Be 'C'
        ($c | Where-Object Change -eq 'Removed').Name | Should Be 'B'
    }
    $env:LOCALAPPDATA = $realLocal
}

Describe 'External drive identity' {
    $realLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"
    $registered = @{ Label='Seagate'; VolumeGuid='972e3d53-ca27-4790-8854-d8818aeb1a45'; SerialNumber=102401381 }
    $id = [pscustomobject]@{ VolumeGuid='972e3d53-ca27-4790-8854-d8818aeb1a45'; SerialNumber=102401381; Label='Seagate'; FileSystem='NTFS'; TotalBytes=2000382062592 }
    It 'accepts the registered volume' { Test-ExternalIdentity $id $registered | Should Be $true }
    It 'rejects another device with the same label and size (different GUID)' {
        $other = $id.PSObject.Copy(); $other.VolumeGuid = '00000000-0000-0000-0000-000000000000'
        Test-ExternalIdentity $other $registered | Should Be $false
    }
    It 'rejects a matching GUID with a different serial (reformatted volume)' {
        $other = $id.PSObject.Copy(); $other.SerialNumber = 1
        Test-ExternalIdentity $other $registered | Should Be $false
    }
    It 'treats a missing volume as offline, not as empty' { Test-ExternalIdentity $null $registered | Should Be $false }
    It 'uses the legacy label+size rule only while unregistered' {
        Test-ExternalIdentity $id @{ Label='Seagate'; VolumeGuid=''; SerialNumber=0 } | Should Be $true
        $small = $id.PSObject.Copy(); $small.TotalBytes = 500GB
        Test-ExternalIdentity $small @{ Label='Seagate'; VolumeGuid=''; SerialNumber=0 } | Should Be $false
    }
    It 'reads C: identity quickly through Win32' {
        $c = Get-VolumeIdentity 'C'
        $c.VolumeGuid | Should Match '^[0-9a-f-]{36}$'
        $c.TotalBytes | Should BeGreaterThan 0
    }
    It 'returns null for a letter with no volume' { Get-VolumeIdentity 'Q' | Should BeNullOrEmpty }

    Context 'registered drive not present' {
        New-Item -ItemType Directory -Path (Join-Path $env:LOCALAPPDATA 'SystemManagement\Configuration') -Force | Out-Null
        $s = Get-PccDefaultSettings
        $s.ExternalDrive.Letter = 'Q'; $s.ExternalDrive.VolumeGuid = '11111111-1111-1111-1111-111111111111'; $s.ExternalDrive.SerialNumber = 5
        Save-PccSettings $s
        It 'reports the drive offline' { Test-ExternalDrive -NoCache | Should Be $false }
        It 'omits the offline drive from snapshots instead of reporting zero' {
            $snap = @(Get-DriveSnapshot)
            @($snap | Where-Object Drive -eq 'Q').Count | Should Be 0
            @($snap | Where-Object Drive -eq 'C').Count | Should Be 1
        }
        It 'refuses to create run folders on the offline drive' { { New-RunFolder 'Q:\Logs' 'Test' } | Should Throw }
        It 'still allows local run folders' { Test-Path (New-RunFolder (Join-Path $TestDrive 'Runs') 'Test') | Should Be $true }
    }
    $env:LOCALAPPDATA = $realLocal
}

Describe 'Path validation' {
    . "$engine\Common.ps1"
    It 'accepts a child path' { Test-PathUnder 'C:\Development\ActiveProjects\X' 'C:\Development\ActiveProjects' | Should Be $true }
    It 'rejects the root itself' { Test-PathUnder 'C:\Development\ActiveProjects' 'C:\Development\ActiveProjects' | Should Be $false }
    It 'rejects a sibling with a common prefix' { Test-PathUnder 'C:\Development\ActiveProjectsOld\X' 'C:\Development\ActiveProjects' | Should Be $false }
    It 'rejects .. traversal' { Test-PathUnder 'C:\Development\ActiveProjects\..\..\Windows' 'C:\Development\ActiveProjects' | Should Be $false }
    It 'rejects UNC and relative paths' {
        Test-PathUnder '\\server\share\x' 'C:\' | Should Be $false
        Test-PathUnder 'relative\x' 'C:\' | Should Be $false
    }
    It 'rejects junction ancestors' {
        $target = Join-Path $TestDrive 'real'; New-Item -ItemType Directory $target | Out-Null
        $link = Join-Path $TestDrive 'link'
        cmd /c mklink /J "$link" "$target" | Out-Null
        New-Item -ItemType Directory (Join-Path $target 'child') | Out-Null
        { Assert-NoReparseAncestors (Join-Path $link 'child') } | Should Throw
        { Assert-NoReparseAncestors (Join-Path $target 'child') } | Should Not Throw
    }
}
