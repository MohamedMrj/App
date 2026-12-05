#requires -Version 5.1
# Automatic clean-up of the app's own logs and reports: only the newest N of each kind are kept.
# It touches nothing but items under <Root>\Logs whose names match a known pattern, never follows
# links, and never touches state files (settings, caches, project index, archives).
# Needs Common.ps1 (Test-Link, Test-PathUnder, Get-AuditPrunePlan, Remove-AuditRuns).

# Each rule: folder under Logs, Dirs or Files, and a name pattern whose group "g" says which kind an item is.
$script:RetentionRules = @(
    @{ Dir = 'Dashboard';     Kind = 'Dir';  Pattern = '^(?<g>[A-Za-z]+)-\d{8}-\d{6}' }
    @{ Dir = 'Installations'; Kind = 'Dir';  Pattern = '^(?<g>Tracked)-\d{8}-\d{6}' }
    @{ Dir = 'Cleanup';       Kind = 'Dir';  Pattern = '^(?<g>[A-Za-z]+)-\d{8}-\d{6}' }
    @{ Dir = 'Backups';       Kind = 'File'; Pattern = '^(?<g>.+?)-\d{8}-\d{6}\.\w+$' }
    @{ Dir = 'Scripts';       Kind = 'File'; Pattern = '^(?<g>.+?)-\d{8}-\d{4,6}\.\w+$' }
)

function Get-RetentionStamp($Item) {
    $m = [regex]::Match($Item.Name, '(\d{8})-(\d{4,6})')
    if ($m.Success) { return ($m.Groups[1].Value + $m.Groups[2].Value.PadRight(6, '0')) }
    $Item.LastWriteTime.ToString('yyyyMMddHHmmss')
}

function Get-RetentionPlan([string]$Root, [int]$Keep = 10) {
    $plan = New-Object 'System.Collections.Generic.List[object]'
    if ($Keep -lt 1) { $Keep = 1 }
    $logs = Join-Path $Root 'Logs'
    foreach ($rule in $script:RetentionRules) {
        $dir = Join-Path $logs $rule.Dir
        if (-not (Test-Path -LiteralPath $dir -PathType Container)) { continue }
        $items = @(Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue | Where-Object {
            (($rule.Kind -eq 'Dir') -eq $_.PSIsContainer) -and -not (Test-Link $_) -and $_.Name -match $rule.Pattern })
        $groups = @{}
        foreach ($it in $items) { [void]($it.Name -match $rule.Pattern); $g = $Matches['g'].ToLowerInvariant(); if (-not $groups.ContainsKey($g)) { $groups[$g] = New-Object 'System.Collections.Generic.List[object]' }; $groups[$g].Add($it) }
        foreach ($g in $groups.Keys) {
            $sorted = @($groups[$g].ToArray() | Sort-Object { Get-RetentionStamp $_ } -Descending)
            if ($sorted.Count -le $Keep) { continue }
            foreach ($old in $sorted[$Keep..($sorted.Count - 1)]) {
                if (Test-PathUnder $old.FullName $logs) { $plan.Add([pscustomobject]@{ Path = $old.FullName; Name = $old.Name; Folder = $rule.Dir; IsDir = $old.PSIsContainer }) }
            }
        }
    }
    $plan.ToArray()
}

# Keep the newest $Keep rows of each script id in Scripts\History.csv (lines "id,yyyy-MM-dd HH:mm").
function Compress-ScriptHistory([string]$Root, [int]$Keep = 10) {
    $p = Join-Path $Root 'Logs\Scripts\History.csv'
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { return 0 }
    $lines = @(Get-Content -LiteralPath $p -ErrorAction Stop | Where-Object { $_ -match '\S' })
    $seen = @{}; $keepLines = New-Object 'System.Collections.Generic.List[string]'
    for ($i = $lines.Count - 1; $i -ge 0; $i--) {
        $id = ($lines[$i] -split ',', 2)[0]
        if (-not $seen.ContainsKey($id)) { $seen[$id] = 0 }
        if ($seen[$id] -lt $Keep) { $seen[$id]++; $keepLines.Add($lines[$i]) }
    }
    $removed = $lines.Count - $keepLines.Count
    if ($removed -gt 0) { $keepLines.Reverse(); $tmp = "$p.tmp"; Set-Content -LiteralPath $tmp -Value $keepLines.ToArray() -Encoding ASCII; Move-Item -LiteralPath $tmp -Destination $p -Force }
    $removed
}

# Returns Removed (items), Failed, and Audits (storage checks removed). Never throws.
function Invoke-LogRetention([string]$Root = (Get-ManagementRoot), [int]$Keep = 10, [string[]]$KeepAudits = @()) {
    $removed = 0; $failed = 0; $audits = 0
    try {
        foreach ($it in @(Get-RetentionPlan $Root $Keep)) {
            try { Remove-Item -LiteralPath $it.Path -Recurse -Force -ErrorAction Stop; $removed++ } catch { $failed++ }
        }
    } catch { $failed++ }
    try { $removed += (Compress-ScriptHistory $Root $Keep) } catch { $failed++ }
    try {
        $auditRoot = Join-Path $Root 'Logs\Audits'
        $plan = @(Get-AuditPrunePlan $auditRoot $Keep $KeepAudits)
        if ($plan.Count) { $r = Remove-AuditRuns $plan $auditRoot; $audits = [int]$r.Removed; $removed += $audits }
    } catch { $failed++ }
    [pscustomobject]@{ Removed = $removed; Failed = $failed; Audits = $audits }
}
