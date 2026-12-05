#requires -Version 5.1
# Turns the plain text a tool printed (tables, "Label: value" lines, bullet lists, headings) into a
# friendly HTML page for the in-app results view. Pure functions: no files, no UI, ASCII only.
# Everything from the tool is HTML-encoded, so output text can never run as markup or script.

function ConvertTo-HtmlText([string]$s) { [System.Net.WebUtility]::HtmlEncode($s) }

# ---- Line patterns ----------------------------------------------------------------------------
# A label may start with any letter (Swedish tools print letters with dots), may contain a colon of
# its own only when the block is aligned (see Get-ResultValueColumn), and "Name . . . :" dot leaders
# are dropped from it.
function Get-CleanKey([string]$k) { ($k -replace '(\s*\.)+\s*$', '').Trim() }
function Split-ResultPair([string]$Line) {
    $m = [regex]::Match($Line, '^(\s*)(\p{L}[\p{L}\p{N} /().#_+-]{0,60}?)\s*:\s+(\S.*)$')
    if (-not $m.Success) { return $null }
    @{ Indent = $m.Groups[1].Length; Key = (Get-CleanKey $m.Groups[2].Value); Value = $m.Groups[3].Value.Trim() }
}
# "[OK ] text", "[Warning] Disk: ...", optionally after an "HH:mm:ss" progress time.
function Get-ResultStatusMatch([string]$Line) { [regex]::Match($Line, '^\s*(?:\d{1,2}:\d\d:\d\d\s+)?\[\s*(\p{L}[\p{L} ]{0,15}?)\s*\]\s+(\S.*)$') }
function Test-ResultBullet([string]$Line) { $Line -match '^\s*(?:[-*]|[x!])\s+\S' }
# Lines with a fixed meaning: run result banners, record/report/finished notes and the command line.
function Get-ResultSpecialType([string]$Line) {
    if ($Line -match '^(SUCCEEDED|FAILED|CANCELLED|Operation ended)') { return 'Banner' }
    if ($Line -match '^(Records|Report|Finished):\s') { return 'Footnote' }
    if ($Line -match '^Command:\s') { return 'Meta' }
    ''
}
# True when line $i starts something other than a plain paragraph line: a special line, a table or
# underlined heading, a heading, a sub-heading, a bullet, a status line or a "Label: value" line.
# The same patterns as above, inlined, because function calls are slow in Windows PowerShell 5.1.
function Test-ResultBlockStart([string[]]$Lines, [int]$i) {
    $l = $Lines[$i]
    $next = $(if ($i + 1 -lt $Lines.Count) { $Lines[$i + 1] } else { '' })
    ($l -match '^(SUCCEEDED|FAILED|CANCELLED|Operation ended)|^(Records|Report|Finished|Command):\s') -or
    ($next -match '^\s*-{2,}(\s+-{2,})*\s*$|^\s*={3,}\s*$') -or
    ($l -match '^\s*[-=]{3,}\s*$|^\s*={2,}\s*\S.*?={2,}\s*$|^\s*---+\s*\S.*?---+\s*$|^\s*\p{L}[^:]{0,60}:\s*$|^\s*(?:[-*]|[x!])\s+\S') -or
    ($l -match '^\s*(?:\d{1,2}:\d\d:\d\d\s+)?\[\s*\p{L}[\p{L} ]{0,15}?\s*\]\s+\S|^\s*\p{L}[\p{L}\p{N} /().#_+-]{0,60}?\s*:\s+\S')
}

# ---- Tables -----------------------------------------------------------------------------------
# Column boundaries of a Format-Table block. In Windows PowerShell the dashes are only as long as the
# header, and numbers are right-aligned, so a value can start left of its dashes ("  1904" under "Id").
# Between two dash runs, the right-most position that is blank in every line is the real boundary.
function Get-ResultColumnBounds([string[]]$Rows, $Runs) {
    $c = @($Runs).Count; $b = New-Object 'int[]' $c
    for ($k = 1; $k -lt $c; $k++) {
        $lo = $Runs[$k - 1].Index + $Runs[$k - 1].Length; $hi = $Runs[$k].Index; $cut = $hi
        for ($p = $hi - 1; $p -ge $lo; $p--) {
            $free = $true
            foreach ($r in $Rows) { if ($p -lt $r.Length -and -not [char]::IsWhiteSpace($r[$p])) { $free = $false; break } }
            if ($free) { $cut = $p + 1; break }
        }
        $b[$k] = $cut
    }
    , $b
}
function Split-ResultRow([string]$Row, [int[]]$Bounds) {
    $cells = New-Object 'System.Collections.Generic.List[string]'
    for ($k = 0; $k -lt $Bounds.Count; $k++) {
        $s = $Bounds[$k]
        if ($s -ge $Row.Length) { $cells.Add(''); continue }
        $e = $(if ($k + 1 -lt $Bounds.Count) { [math]::Min($Bounds[$k + 1], $Row.Length) } else { $Row.Length })
        $cells.Add($(if ($e -gt $s) { $Row.Substring($s, $e - $s).Trim() } else { '' }))
    }
    , $cells.ToArray()
}

# ---- Nested details (systeminfo-style continuation lines) -------------------------------------
# Kind of one nested line: item ("[01]: text"), pair ("Label: value"), label ("Label:") or text.
function Get-ResultNodeKind([string]$Text) {
    if ($Text -match '^\[\d+\]:?\s') { return 'item' }
    if (Split-ResultPair $Text) { return 'pair' }
    if ($Text -match '^\p{L}[^:]{0,60}:$') { return 'label' }
    'text'
}
function Get-ResultItemText([string]$Text) { $Text -replace '^\[\d+\]:?\s*', '' }
# A plain line followed by "[01]: ..." lines at the same depth owns them ("IP address(es)" + addresses).
function Add-ResultAdoption($List) {
    $k = 0
    while ($k -lt $List.Count) {
        $node = $List[$k]
        if (-not $node.Children.Count -and (Get-ResultNodeKind $node.Text) -eq 'text') {
            while ($k + 1 -lt $List.Count -and (Get-ResultNodeKind $List[$k + 1].Text) -eq 'item') { $node.Children.Add($List[$k + 1]); $List.RemoveAt($k + 1) }
        }
        if ($node.Children.Count) { Add-ResultAdoption $node.Children }
        $k++
    }
}
# Build a tree from indented lines (@{ Text; Indent }): deeper indentation = child of the line above.
function ConvertTo-ResultTree($Items) {
    $root = New-Object 'System.Collections.Generic.List[object]'
    $stack = New-Object 'System.Collections.Generic.List[object]'
    foreach ($it in $Items) {
        $node = @{ Text = [string]$it.Text; Children = (New-Object 'System.Collections.Generic.List[object]') }
        while ($stack.Count -and $stack[$stack.Count - 1].Indent -ge $it.Indent) { $stack.RemoveAt($stack.Count - 1) }
        if ($stack.Count) { $stack[$stack.Count - 1].Node.Children.Add($node) } else { $root.Add($node) }
        $stack.Add(@{ Node = $node; Indent = [int]$it.Indent })
    }
    Add-ResultAdoption $root
    , $root
}

# ---- Block parser -----------------------------------------------------------------------------
# Value column of an aligned "Label:   value" block (systeminfo, Format-List): the column most lines
# put their value in after a colon and 2+ spaces. 0 when the block is not aligned.
function Get-ResultValueColumn([string[]]$Lines) {
    $count = @{}
    foreach ($x in $Lines) {
        $m = [regex]::Match($x, '^.*?:\s{2,}(?=\S)')
        if ($m.Success) { $c = $m.Length; $count[$c] = 1 + $(if ($count.ContainsKey($c)) { $count[$c] } else { 0 }) }
    }
    $vc = 0; $best = 1
    foreach ($c in @($count.Keys)) { if ($count[$c] -gt $best) { $best = $count[$c]; $vc = [int]$c } }
    $vc
}

# Split the text into typed blocks: Heading, SubHeading, Table, KeyValue, Checks, Bullets, Para,
# Banner, Footnote, Meta.
function ConvertTo-ResultBlocks([string]$Text) {
    $blocks = New-Object 'System.Collections.Generic.List[object]'
    if ([string]::IsNullOrWhiteSpace($Text)) { return $blocks.ToArray() }
    $lines = [string[]]@(($Text -replace '[\x00-\x08\x0B\x0C\x0E-\x1F]', '') -split "`r?`n" | ForEach-Object { $_.TrimEnd() })
    $n = $lines.Count; $i = 0
    while ($i -lt $n) {
        $l = $lines[$i]
        if ([string]::IsNullOrWhiteSpace($l)) { $i++; continue }
        $special = Get-ResultSpecialType $l
        if ($special) { $blocks.Add(@{ Type = $special; Text = $l.Trim() }); $i++; continue }
        $next = $(if ($i + 1 -lt $n) { $lines[$i + 1] } else { '' })
        # Table: header line + dashes line. Several dash runs give the columns...
        if ($next -match '^\s*-{2,}(\s+-{2,})+\s*$') {
            $runs = @([regex]::Matches($next, '-{2,}'))
            $body = New-Object 'System.Collections.Generic.List[string]'
            $j = $i + 2
            while ($j -lt $n -and -not [string]::IsNullOrWhiteSpace($lines[$j])) { $body.Add($lines[$j]); $j++ }
            $bounds = Get-ResultColumnBounds ([string[]](@($l) + $body.ToArray())) $runs
            $rows = New-Object 'System.Collections.Generic.List[object]'
            foreach ($r in $body) { $rows.Add((Split-ResultRow $r $bounds)) }
            $blocks.Add(@{ Type = 'Table'; Headers = (Split-ResultRow $l $bounds); Rows = $rows.ToArray() }); $i = $j; continue
        }
        # ...winget prints one long dash line: use where the header words start (2+ spaces apart).
        if ($next -match '^\s*-{20,}\s*$' -and ([regex]::Matches($l, '(?<=^|\s{2})\S')).Count -ge 2) {
            $bounds = [int[]]@([regex]::Matches($l, '(?<=^|\s{2})\S') | ForEach-Object { $_.Index }); $bounds[0] = 0
            $rows = New-Object 'System.Collections.Generic.List[object]'
            $j = $i + 2
            # winget ends with a sentence ("4 upgrades available.", "2 package(s) have version numbers ..."):
            # nothing past the first column, or a full stop with no column gap. That is not a row.
            while ($j -lt $n -and -not [string]::IsNullOrWhiteSpace($lines[$j]) -and $lines[$j].Length -gt $bounds[1] -and -not ($lines[$j] -notmatch '\S\s{2,}\S' -and $lines[$j].EndsWith('.'))) { $rows.Add((Split-ResultRow $lines[$j] $bounds)); $j++ }
            $blocks.Add(@{ Type = 'Table'; Headers = (Split-ResultRow $l $bounds); Rows = $rows.ToArray() }); $i = $j; continue
        }
        # Headings: underlined, "== Title ==" or "--- STDERR (review) ---".
        if ($next -match '^\s*[-=]{3,}\s*$' -and $l.Trim().Length -le 90) { $blocks.Add(@{ Type = 'Heading'; Text = $l.Trim() }); $i += 2; continue }
        if ($l -match '^\s*[-=]{3,}\s*$') { $i++; continue }
        if ($l -match '^\s*={2,}\s*(\S.*?)\s*={2,}\s*$') { $blocks.Add(@{ Type = 'Heading'; Text = $Matches[1] }); $i++; continue }
        if ($l -match '^\s*---+\s*(\S.*?)\s*---+\s*$') { $blocks.Add(@{ Type = 'Heading'; Text = $Matches[1] }); $i++; continue }
        # Short line ending in a colon: sub-heading.
        if ($l -match '^\s*(\p{L}[^:]{0,60}):\s*$') { $blocks.Add(@{ Type = 'SubHeading'; Text = $Matches[1] }); $i++; continue }
        # Status lines: [OK] / [TIP] / [Warning] ... text.
        if ((Get-ResultStatusMatch $l).Success) {
            $items = New-Object 'System.Collections.Generic.List[object]'
            while ($i -lt $n) { $m = Get-ResultStatusMatch $lines[$i]; if (-not $m.Success) { break }; $items.Add(@{ Tag = $m.Groups[1].Value.Trim(); Text = $m.Groups[2].Value.Trim() }); $i++ }
            $blocks.Add(@{ Type = 'Checks'; Items = $items.ToArray() }); continue
        }
        # Bullets.
        if (Test-ResultBullet $l) {
            $items = New-Object 'System.Collections.Generic.List[object]'
            while ($i -lt $n -and $lines[$i] -match '^\s*([-*x!])\s+(\S.*)$') { $kind = $(switch ($Matches[1]) { 'x' { 'bad' } '!' { 'warn' } default { '' } }); $items.Add(@{ Text = $Matches[2]; Kind = $kind }); $i++ }
            $blocks.Add(@{ Type = 'Bullets'; Items = $items.ToArray() }); continue
        }
        # Label: value lines. Lines indented deeper than the label belong to the value above them
        # (systeminfo: "Processor(s): 1 installed" followed by "    [01]: AMD64 ...").
        $first = Split-ResultPair $l
        if ($first) {
            $base = $first.Indent
            $items = New-Object 'System.Collections.Generic.List[object]'
            $j = $i
            while ($j -lt $n) {
                $x = $lines[$j]
                if ([string]::IsNullOrWhiteSpace($x) -or ($j -gt $i -and (Get-ResultSpecialType $x))) { break }
                $ind = $x.Length - $x.TrimStart().Length
                if ($items.Count -and $ind -gt $base) { $items[$items.Count - 1].Kids.Add(@{ Text = $x.Trim(); Indent = $ind }); $j++; continue }
                $p = $(if ($ind -eq $base) { Split-ResultPair $x } else { $null })
                if (-not $p) { break }
                $items.Add(@{ Line = $x; Pair = $p; Kids = (New-Object 'System.Collections.Generic.List[object]') }); $j++
            }
            $vc = Get-ResultValueColumn ([string[]]@($items | ForEach-Object { $_.Line }))
            $pairs = New-Object 'System.Collections.Generic.List[object]'
            foreach ($it in $items) {
                $key = $it.Pair.Key; $val = $it.Pair.Value; $x = $it.Line
                # Aligned block: split at the value column, so "Virtual Memory: Max Size:   36 982 MB" keeps its whole label.
                if ($vc -gt 0 -and $x.Length -gt $vc -and [char]::IsWhiteSpace($x[$vc - 1]) -and -not [char]::IsWhiteSpace($x[$vc])) {
                    $head = $x.Substring(0, $vc).TrimEnd()
                    if ($head.EndsWith(':') -and $head.Trim().Length -gt 1) { $key = Get-CleanKey ($head.Substring(0, $head.Length - 1)); $val = $x.Substring($vc).Trim() }
                }
                $pairs.Add(@{ Key = $key; Value = $val; Children = (ConvertTo-ResultTree $it.Kids) })
            }
            if ($pairs.Count -ge 2 -or $pairs[0].Children.Count) { $blocks.Add(@{ Type = 'KeyValue'; Pairs = $pairs.ToArray() }) }
            else { $blocks.Add(@{ Type = 'Para'; Lines = @("$($pairs[0].Key): $($pairs[0].Value)"); Bold = $pairs[0].Key }) }
            $i = $j; continue
        }
        # Paragraph: consecutive plain lines, up to the next table, list, label or heading.
        $para = New-Object 'System.Collections.Generic.List[string]'
        $para.Add($l.Trim()); $i++
        while ($i -lt $n -and -not [string]::IsNullOrWhiteSpace($lines[$i]) -and -not (Test-ResultBlockStart $lines $i)) { $para.Add($lines[$i].Trim()); $i++ }
        $blocks.Add(@{ Type = 'Para'; Lines = $para.ToArray() })
    }
    $blocks.ToArray()
}

# Words in a table cell that deserve a coloured chip.
function Get-CellKind([string]$v) {
    switch -Regex ($v.Trim()) {
        '^(OK|Pass(ed)?|Good|Healthy|Safe|Verified|Succeeded|Found( on PATH)?|On|Connected|Complete|Clean)$' { return 'good' }
        '^(Warning|Note|Tip|Review|Limited|Changes|Unfinished)$' { return 'warn' }
        '^(Attention|Failed|Error|Bad|Missing|Not found.*|Off|Disconnected|Incomplete)$' { return 'bad' }
    }
    ''
}
function ConvertTo-ResultValueHtml([string]$v) {
    $ck = Get-CellKind $v; $h = ConvertTo-HtmlText $v
    if ($ck) { return '<span class="chip ' + $ck + '">' + $h + '</span>' }
    $h
}
# Nested details: "[01]" items become a list, "Label: value" lines a small table, the rest lines.
function ConvertTo-ResultNodesHtml($Nodes) {
    $sb = New-Object System.Text.StringBuilder
    $k = 0; $n = $Nodes.Count
    while ($k -lt $n) {
        $kind = Get-ResultNodeKind $Nodes[$k].Text
        if ($kind -eq 'item') {
            [void]$sb.Append('<ul class="sub">')
            while ($k -lt $n -and (Get-ResultNodeKind $Nodes[$k].Text) -eq 'item') {
                $nd = $Nodes[$k]
                [void]$sb.Append('<li>' + (ConvertTo-ResultValueHtml (Get-ResultItemText $nd.Text)))
                if ($nd.Children.Count) { [void]$sb.Append((ConvertTo-ResultNodesHtml $nd.Children)) }
                [void]$sb.Append('</li>'); $k++
            }
            [void]$sb.Append('</ul>')
        } elseif ($kind -eq 'pair' -or $kind -eq 'label' -or $Nodes[$k].Children.Count) {
            [void]$sb.Append('<table class="mini">')
            while ($k -lt $n) {
                $nd = $Nodes[$k]; $kk = Get-ResultNodeKind $nd.Text
                if ($kk -eq 'item' -or ($kk -eq 'text' -and -not $nd.Children.Count)) { break }
                if ($kk -eq 'pair') { $p = Split-ResultPair $nd.Text; $key = $p.Key; $val = ConvertTo-ResultValueHtml $p.Value }
                else { $key = ($nd.Text -replace ':$', ''); $val = '' }
                if ($nd.Children.Count) {
                    $leaves = @($nd.Children | Where-Object { $_.Children.Count -eq 0 -and (Get-ResultNodeKind $_.Text) -in 'item', 'text' }).Count -eq $nd.Children.Count
                    $sub = $(if ($leaves) { (@($nd.Children | ForEach-Object { ConvertTo-ResultValueHtml (Get-ResultItemText $_.Text) }) -join '<br>') } else { ConvertTo-ResultNodesHtml $nd.Children })
                    $val = $(if ($val) { '<div>' + $val + '</div>' + $sub } else { $sub })
                }
                if (-not $val) { $val = '<span class="none">-</span>' }
                [void]$sb.Append('<tr><td class="k">' + (ConvertTo-HtmlText $key) + '</td><td>' + $val + '</td></tr>'); $k++
            }
            [void]$sb.Append('</table>')
        } else {
            [void]$sb.Append('<div>' + (ConvertTo-ResultValueHtml $Nodes[$k].Text) + '</div>'); $k++
        }
    }
    $sb.ToString()
}

# $Palette: Bg, Surface, Ink, Muted, Border, Accent, Good, Warn, Bad as '#rrggbb' strings.
function ConvertTo-ResultHtml([string]$Title, [string]$Text, [string]$Status = '', [string]$Verdict = '', $Palette = $null) {
    $p = @{ Bg = '#f5f7fa'; Surface = '#ffffff'; Ink = '#1b2433'; Muted = '#5b6577'; Border = '#dde2ea'; Accent = '#2563eb'; Good = '#15803d'; Warn = '#b45309'; Bad = '#b91c1c' }
    if ($Palette) { foreach ($k in @($p.Keys)) { if ($Palette.ContainsKey($k) -and $Palette[$k]) { $p[$k] = [string]$Palette[$k] } } }
    $E = { param($s) ConvertTo-HtmlText ([string]$s) }
    $blocks = @(ConvertTo-ResultBlocks $Text)
    $sb = New-Object System.Text.StringBuilder
    $css = @"
body{margin:0;padding:22px 28px 40px;background:$($p.Bg);color:$($p.Ink);font-family:'Segoe UI',Arial,sans-serif;font-size:14px;line-height:1.5}
h1{font-size:24px;font-weight:600;margin:0 0 14px}
h2{font-size:17px;font-weight:600;margin:26px 0 8px}
h3{font-size:14px;font-weight:600;margin:18px 0 6px;color:$($p.Muted);text-transform:uppercase;letter-spacing:.04em}
.banner{padding:12px 16px;margin:0 0 18px;border-left:5px solid $($p.Accent);background:$($p.Surface);border:1px solid $($p.Border);border-left-width:5px;font-weight:600}
.good{border-left-color:$($p.Good)} .warn{border-left-color:$($p.Warn)} .bad{border-left-color:$($p.Bad)}
.card{background:$($p.Surface);border:1px solid $($p.Border);padding:4px 0;margin:8px 0 16px}
table{border-collapse:collapse;width:100%}
th{text-align:left;font-size:11px;text-transform:uppercase;letter-spacing:.05em;color:$($p.Muted);padding:10px 14px;border-bottom:1px solid $($p.Border);background:$($p.Surface)}
td{padding:9px 14px;border-bottom:1px solid $($p.Border);vertical-align:top;word-wrap:break-word}
tr:last-child td{border-bottom:0}
tr:hover td{background:$($p.Bg)}
td.k{width:30%;color:$($p.Muted)}
td.st{width:1%;white-space:nowrap}
table.mini{width:auto;margin:6px 0 2px}
table.mini td{padding:2px 18px 2px 0;border:0;background:transparent}
table.mini td.k{width:auto;white-space:nowrap}
table.mini tr:hover td{background:transparent}
ul.sub{margin:6px 0 2px;padding-left:20px}
.none{color:$($p.Muted)}
.chip{display:inline-block;padding:1px 10px;border-radius:10px;font-size:12px;font-weight:600;border:1px solid $($p.Border)}
.chip.good{color:$($p.Good);border-color:$($p.Good)} .chip.warn{color:$($p.Warn);border-color:$($p.Warn)} .chip.bad{color:$($p.Bad);border-color:$($p.Bad)}
ul{margin:6px 0 14px;padding-left:22px} li{margin:3px 0} li.warn{color:$($p.Warn)} li.bad{color:$($p.Bad)}
p{margin:6px 0 12px}
.meta{color:$($p.Muted);font-size:13px;margin:0 0 12px}
.meta code{font-family:Consolas,monospace;font-size:12px}
.foot{color:$($p.Muted);font-size:12px;margin-top:22px;word-wrap:break-word}
.empty{color:$($p.Muted);padding:30px 0;text-align:center}
.raw{margin-top:26px}
.rawbtn{background:$($p.Surface);color:$($p.Ink);border:1px solid $($p.Border);padding:6px 14px;font-family:inherit;font-size:13px;cursor:pointer}
pre{display:none;background:$($p.Surface);border:1px solid $($p.Border);padding:12px;font-family:Consolas,monospace;font-size:12px;white-space:pre-wrap;word-wrap:break-word;margin-top:8px}
"@
    [void]$sb.Append('<!DOCTYPE html><html><head><meta http-equiv="X-UA-Compatible" content="IE=edge"><meta charset="utf-8"><title>')
    [void]$sb.Append((& $E $Title)); [void]$sb.Append('</title><style>'); [void]$sb.Append($css); [void]$sb.Append('</style></head><body>')
    if ($Title) { [void]$sb.Append('<h1>' + (& $E $Title) + '</h1>') }
    $cls = $(switch ($Status) { 'good' { 'good' } 'bad' { 'bad' } 'warn' { 'warn' } default { '' } })
    if ($Verdict) { [void]$sb.Append('<div class="banner ' + $cls + '">' + (& $E $Verdict) + '</div>') }
    if (-not $blocks.Count) { [void]$sb.Append('<div class="empty">The run produced no output.</div>') }
    $index = 0
    foreach ($b in $blocks) {
        $index++
        switch ($b.Type) {
            'Banner' {
                $k = $(if ($b.Text -match '^SUCCEEDED') { 'good' } elseif ($b.Text -match '^FAILED') { 'bad' } else { 'warn' })
                [void]$sb.Append('<div class="banner ' + $k + '">' + (& $E $b.Text) + '</div>')
            }
            'Heading' {
                # A script's own "== Name (ReadOnly) ==" line repeats the page title: leave it out.
                if ($index -eq 1 -and $Title -and ($b.Text -replace '\s*\([^()]*\)\s*$', '') -eq $Title) { break }
                [void]$sb.Append('<h2>' + (& $E $b.Text) + '</h2>')
            }
            'SubHeading' { [void]$sb.Append('<h3>' + (& $E $b.Text) + '</h3>') }
            'Footnote' { [void]$sb.Append('<div class="foot">' + (& $E $b.Text) + '</div>') }
            'Meta' { $mt = $b.Text -replace '^Command:\s*', ''; [void]$sb.Append('<div class="meta">Command: <code>' + (& $E $mt) + '</code></div>') }
            'Para' {
                $t = (@($b.Lines | ForEach-Object { & $E $_ }) -join '<br>')
                if ($b.ContainsKey('Bold') -and $b.Bold) { $bk = & $E $b.Bold; if ($t.StartsWith($bk + ':')) { $t = '<b>' + $bk + ':</b>' + $t.Substring($bk.Length + 1) } }
                [void]$sb.Append('<p>' + $t + '</p>')
            }
            'Bullets' {
                [void]$sb.Append('<ul>')
                foreach ($it in $b.Items) { [void]$sb.Append('<li' + $(if ($it.Kind) { ' class="' + $it.Kind + '"' } else { '' }) + '>' + (& $E $it.Text) + '</li>') }
                [void]$sb.Append('</ul>')
            }
            'Checks' {
                [void]$sb.Append('<div class="card"><table>')
                foreach ($it in $b.Items) {
                    $m = [regex]::Match($it.Text, '^([^:]{1,50}):\s+(\S.*)$')
                    $tx = $(if ($m.Success) { '<b>' + (& $E $m.Groups[1].Value) + ':</b> ' + (& $E $m.Groups[2].Value) } else { & $E $it.Text })
                    [void]$sb.Append('<tr><td class="st"><span class="chip ' + (Get-CellKind $it.Tag) + '">' + (& $E $it.Tag) + '</span></td><td>' + $tx + '</td></tr>')
                }
                [void]$sb.Append('</table></div>')
            }
            'KeyValue' {
                [void]$sb.Append('<div class="card"><table>')
                foreach ($pr in $b.Pairs) {
                    $val = ConvertTo-ResultValueHtml $pr.Value
                    if ($pr.Children.Count) { $val = '<div>' + $val + '</div>' + (ConvertTo-ResultNodesHtml $pr.Children) }
                    [void]$sb.Append('<tr><td class="k">' + (& $E $pr.Key) + '</td><td>' + $val + '</td></tr>')
                }
                [void]$sb.Append('</table></div>')
            }
            'Table' {
                [void]$sb.Append('<div class="card"><table><tr>')
                foreach ($h in $b.Headers) { [void]$sb.Append('<th>' + (& $E $h) + '</th>') }
                [void]$sb.Append('</tr>')
                foreach ($r in $b.Rows) {
                    [void]$sb.Append('<tr>')
                    foreach ($c in $r) { [void]$sb.Append('<td>' + (ConvertTo-ResultValueHtml $c) + '</td>') }
                    [void]$sb.Append('</tr>')
                }
                [void]$sb.Append('</table></div>')
            }
        }
    }
    if ($Text) {
        [void]$sb.Append('<div class="raw"><button class="rawbtn" onclick="var p=document.getElementById(''rawtext'');if(p.style.display===''block''){p.style.display=''none'';this.innerHTML=''Show raw text output''}else{p.style.display=''block'';this.innerHTML=''Hide raw text output''}">Show raw text output</button><pre id="rawtext">')
        [void]$sb.Append((& $E $Text)); [void]$sb.Append('</pre></div>')
    }
    [void]$sb.Append('</body></html>')
    $sb.ToString()
}
