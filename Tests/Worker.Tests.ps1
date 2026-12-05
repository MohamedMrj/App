# Regression tests for fixed bugs #2-#4: CLIXML on stderr, missing exit codes,
# explicit completion marker. Starts real hidden powershell.exe workers.
$engine = Join-Path (Split-Path -Parent $PSScriptRoot) 'Engine'
. "$engine\Worker.ps1"

function Invoke-TestWorker([string]$Command) {
    $dir = Join-Path $TestDrive ([guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $dir | Out-Null
    $w = Start-WorkerProcess $Command $dir
    $w.Process.WaitForExit(60000) | Out-Null
    $code = $null; try { $code = $w.Process.ExitCode } catch { }
    [pscustomobject]@{ W=$w; Outcome=(Get-WorkerOutcome $code $w.Completion); Errors=(Read-TaskErrors $w.Error); Output=(Read-TaskLog $w.Output) }
}

Describe 'Background worker' {
    It 'reports success with an explicit completion marker' {
        $r = Invoke-TestWorker 'Write-Output "hello"'
        $r.Outcome.Outcome | Should Be 'Succeeded'
        $r.Outcome.WorkerResult | Should Be 0
        $r.Output | Should Match 'hello'
    }
    It 'captures Write-Host output (information stream merged)' {
        $r = Invoke-TestWorker 'Write-Host "visible-host-line"'
        $r.Output | Should Match 'visible-host-line'
        $r.Outcome.Outcome | Should Be 'Succeeded'
    }
    It 'does not surface progress records as errors' {
        $r = Invoke-TestWorker 'Write-Progress -Activity a -Status b; Import-Module Microsoft.PowerShell.Archive; Write-Output ok'
        $r.Errors | Should BeNullOrEmpty
        $r.Outcome.Outcome | Should Be 'Succeeded'
    }
    It 'reports failure and keeps the real error text' {
        $r = Invoke-TestWorker 'throw "genuine-failure-text"'
        $r.Outcome.Outcome | Should Be 'Failed'
        $r.Errors | Should Match 'genuine-failure-text'
    }
    It 'keeps non-terminating errors visible' {
        $r = Invoke-TestWorker 'Write-Error "visible-error" -ErrorAction Continue; Write-Output done'
        $r.Errors | Should Match 'visible-error'
    }
    It 'substitutes the task folder token' {
        $r = Invoke-TestWorker '[IO.File]::WriteAllText((Join-Path __TASK_FOLDER__ "x.txt"), "1")'
        Test-Path (Join-Path $r.W.Folder 'x.txt') | Should Be $true
    }
}

Describe 'Worker output text (1.11.1)' {
    It 'keeps long lines whole (the hidden console would hard-wrap them at 120 columns)' {
        $r = Invoke-TestWorker 'Write-Host ("A" * 300); Write-Host "end"'
        $lines = @($r.Output -split "`r`n")
        $lines[0].Length | Should Be 300
        $lines[1] | Should Be 'end'
    }
    It 'decodes non-ASCII output in the code page the worker wrote it in' {
        $s = '31' + [char]0xA0 + '862 MB ' + [char]0xE5 + [char]0xE4 + [char]0xF6 + [char]0xC5
        $r = Invoke-TestWorker 'Write-Host (''31'' + [char]0xA0 + ''862 MB '' + [char]0xE5 + [char]0xE4 + [char]0xF6 + [char]0xC5)'
        $r.Output | Should BeExactly $s
        Test-Path (Join-Path $r.W.Folder 'OutputCodePage.txt') | Should Be $true
    }
    It 'returns every line with -Tail 0 and the last 220 lines by default' {
        $r = Invoke-TestWorker '1..500 | ForEach-Object { Write-Host ("line " + $_) }'
        @($r.Output -split "`r`n").Count | Should Be 220
        $all = @((Read-TaskLog $r.W.Output 0) -split "`r`n")
        $all.Count | Should Be 500
        $all[0] | Should Be 'line 1'
        $all[499] | Should Be 'line 500'
    }
    It 'falls back to the OEM code page for older task folders, honours a byte-order mark, and decodes errors the same way' {
        $dir = Join-Path $TestDrive 'oldtask'; New-Item -ItemType Directory $dir | Out-Null
        $oem = [Text.Encoding]::GetEncoding([int](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Nls\CodePage').OEMCP)
        $s = 'Total: 31' + [char]0xA0 + '862 MB ' + [char]0xE5
        [IO.File]::WriteAllBytes((Join-Path $dir 'Output.txt'), $oem.GetBytes($s + "`r`n"))
        Read-TaskLog (Join-Path $dir 'Output.txt') 0 | Should BeExactly $s
        [IO.File]::WriteAllBytes((Join-Path $dir 'Errors.txt'), $oem.GetBytes($s))
        Read-TaskErrors (Join-Path $dir 'Errors.txt') | Should BeExactly $s
        $u = Join-Path $dir 'u.txt'; [IO.File]::WriteAllText($u, $s, (New-Object Text.UTF8Encoding $true))
        Read-TaskLog $u 0 | Should BeExactly $s
        Read-TaskLog (Join-Path $dir 'missing.txt') | Should Be ''
        [IO.File]::WriteAllText((Join-Path $dir 'empty.txt'), ''); Read-TaskLog (Join-Path $dir 'empty.txt') 0 | Should Be ''
    }
    It 'the dashboard reads the whole output for the result page when a run ends' {
        $d = Get-Content -LiteralPath (Join-Path (Split-Path -Parent $PSScriptRoot) 'Dashboard.ps1') -Raw
        $d | Should Match '\$message=Read-TaskLog \$t\.Output 0;'
    }
}

Describe 'Worker outcome rules' {
    $m = Join-Path $TestDrive 'marker.txt'
    It 'treats a missing marker as unverified, never success' { (Get-WorkerOutcome 0 (Join-Path $TestDrive 'none.txt')).Outcome | Should Be 'Unverified' }
    It 'treats a non-zero exit code as failure even with marker 0' { Set-Content $m '0'; (Get-WorkerOutcome 3 $m).Outcome | Should Be 'Failed' }
    It 'accepts a null exit code when the marker says 0' { Set-Content $m '0'; (Get-WorkerOutcome $null $m).Outcome | Should Be 'Succeeded' }
    It 'reports cancellation explicitly' { Set-Content $m '0'; (Get-WorkerOutcome 1 $m $true).Outcome | Should Be 'Cancelled' }
    It 'keeps CLIXML that contains error records' {
        $p = Join-Path $TestDrive 'err.txt'
        Set-Content $p '#< CLIXML<Objs Version="1.1.0.1" xmlns="http://schemas.microsoft.com/powershell/2004/04"><S S="Error">real problem</S></Objs>'
        Read-TaskErrors $p | Should Match 'real problem'
    }
}

Describe 'Cancellation' {
    It 'stops the worker and its child processes' {
        $dir = Join-Path $TestDrive 'cancel'; New-Item -ItemType Directory $dir | Out-Null
        $w = Start-WorkerProcess '& ping.exe -n 60 127.0.0.1 | Out-Null' $dir
        Start-Sleep -Milliseconds 1500
        $child = @(Get-CimInstance Win32_Process -Filter "ParentProcessId=$($w.Process.Id)")
        Stop-WorkerTree $w.Process
        $w.Process.HasExited | Should Be $true
        foreach ($c in $child) { Get-Process -Id $c.ProcessId -ErrorAction SilentlyContinue | Should BeNullOrEmpty }
        (Get-WorkerOutcome $null $w.Completion $true).Outcome | Should Be 'Cancelled'
    }
}
