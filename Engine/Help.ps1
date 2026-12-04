# Handbook parsing for the Help & Documentation tab (Windows PowerShell 5.1).
# The handbook is Docs\Handbook.md, read as UTF-8 (it contains non-ASCII
# punctuation; PS 5.1 would otherwise read a BOM-less file as ANSI).

function Get-HandbookPath { Join-Path (Split-Path -Parent $PSScriptRoot) 'Docs\Handbook.md' }

# Split markdown into sections at '## ' and '### ' headings. Each section has
# its own text (excluding child sections) and its fenced code blocks.
function ConvertFrom-HandbookMarkdown([string]$Text) {
    $sections = New-Object 'System.Collections.Generic.List[object]'
    $current = [pscustomobject]@{ Title='Introduction'; Level=1; Parent=''; Lines=(New-Object 'System.Collections.Generic.List[string]'); Code=(New-Object 'System.Collections.Generic.List[string]') }
    $sections.Add($current)
    $parent = ''; $inCode = $false; $codeBuf = $null
    foreach ($raw in ($Text -split "`r?`n")) {
        if (-not $inCode -and $raw -match '^(#{2,3})\s+(.+?)\s*$') {
            $level = $Matches[1].Length; $title = $Matches[2]
            if ($level -eq 2) { $parent = $title }
            $current = [pscustomobject]@{ Title=$title; Level=$level; Parent=$(if($level -eq 3){$parent}else{''}); Lines=(New-Object 'System.Collections.Generic.List[string]'); Code=(New-Object 'System.Collections.Generic.List[string]') }
            $sections.Add($current)
            continue
        }
        if ($raw -match '^```') {
            if ($inCode) { $current.Code.Add(($codeBuf -join "`r`n")); $inCode = $false }
            else { $inCode = $true; $codeBuf = New-Object 'System.Collections.Generic.List[string]' }
            $current.Lines.Add($raw)
            continue
        }
        if ($inCode) { $codeBuf.Add($raw) }
        $current.Lines.Add($raw)
    }
    if ($inCode) { $current.Code.Add(($codeBuf -join "`r`n")) }
    foreach ($s in $sections) {
        $s | Add-Member -NotePropertyName Body -NotePropertyValue ($s.Lines -join "`n")
        $s | Add-Member -NotePropertyName Display -NotePropertyValue $(if ($s.Level -eq 3) { '    ' + $s.Title } else { $s.Title })
    }
    $sections.ToArray()
}

function Read-Handbook {
    $p = Get-HandbookPath
    if (-not (Test-Path -LiteralPath $p)) { throw "Handbook not found: $p" }
    ConvertFrom-HandbookMarkdown ([IO.File]::ReadAllText($p, [Text.Encoding]::UTF8))
}

# Plain-text rendering of inline markdown for display.
function ConvertTo-PlainInline([string]$s) {
    $s = [regex]::Replace($s, '\[([^\]]+)\]\(([^)]+)\)', '$1 ($2)')
    $s = $s -replace '\*\*([^*]+)\*\*', '$1' -replace '`([^`]+)`', '$1'
    $s
}

# Sections whose title or text contains every word of $Query.
function Find-HandbookSections($Sections,[string]$Query) {
    $words = @($Query -split '\s+' | Where-Object { $_ })
    if (-not $words.Count) { return $Sections }
    foreach ($s in $Sections) {
        $hay = $s.Title + "`n" + $s.Body
        $all = $true
        foreach ($w in $words) { if ($hay.IndexOf($w, [StringComparison]::OrdinalIgnoreCase) -lt 0) { $all = $false; break } }
        if ($all) { $s }
    }
}

# Contextual help: dashboard tab -> handbook section title.
$script:HelpTopics = @{
    'Home'='Home'; 'Settings'='Settings'
    'Overview'='Home'; 'Storage & reports'='Storage & reports'; 'Audit history'='Audit history'
    'Software'='Software'; 'Cleanup'='Cleanup'; 'Development'='Development'; 'Projects'='Projects'
    'Archives'='Archive, restore and back up projects'
    'Dev tools'='Dev tools'; 'System'='System and Activity'; 'Activity'='System and Activity'
    'Help'='Quick reference'; 'Scripts'='Scripts'; 'Wi-Fi'='Wi-Fi and network'; 'Startup'='Startup programs'
}
# Keep this file ASCII-only: Windows PowerShell 5.1 reads BOM-less scripts
# as ANSI, so non-ASCII literals here would not match the UTF-8 handbook.
function Find-HelpSection($Sections,[string]$Topic) {
    $t = $Topic
    if ($script:HelpTopics.ContainsKey($Topic)) { $t = $script:HelpTopics[$Topic] }
    $hit = @($Sections | Where-Object { $_.Title -eq $t })
    if (-not $hit.Count) { $hit = @($Sections | Where-Object { $_.Title.IndexOf($t, [StringComparison]::OrdinalIgnoreCase) -ge 0 }) }
    if ($hit.Count) { $hit[0] } else { $null }
}

# The standing instructions for AI coding agents (Docs\AI-Instructions.md), with the placeholder
# <DevRoot> replaced by this PC's development folder. Same text as handbook section 12.
function Get-AiInstructions([string]$DevRoot) {
    $p = Join-Path (Split-Path -Parent $PSScriptRoot) 'Docs\AI-Instructions.md'
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { throw 'Docs\AI-Instructions.md is missing.' }
    $t = [IO.File]::ReadAllText($p, [Text.Encoding]::UTF8).Replace("`r`n", "`n").TrimEnd()
    $t.Replace('<DevRoot>', $DevRoot.TrimEnd([char]92))
}
