#requires -Version 5.1
# Turns the plain text a tool printed (tables, "Label: value" lines, bullet lists, headings) into a
# friendly HTML page for the in-app results view. Pure functions: no files, no UI, ASCII only.
# Everything from the tool is HTML-encoded, so output text can never run as markup or script.

function ConvertTo-HtmlText([string]$s) { [System.Net.WebUtility]::HtmlEncode($s) }

# Split the text into typed blocks: Heading, SubHeading, Table, KeyValue, Bullets, Para, Banner, Footnote.
function ConvertTo-ResultBlocks([string]$Text) {
    $blocks = New-Object 'System.Collections.Generic.List[object]'
    if ([string]::IsNullOrWhiteSpace($Text)) { return $blocks.ToArray() }
    $lines = @(($Text -replace '[\x00-\x08\x0B\x0C\x0E-\x1F]', '') -split "`r?`n" | ForEach-Object { $_.TrimEnd() })
    $n = $lines.Count; $i = 0
    $kvRe = '^\s*([A-Za-z][A-Za-z0-9 /().#_-]{0,40}?):\s+(\S.*)$'
    $bulRe = '^\s*(?:[-*]|[x!])\s+(\S.*)$'
    while ($i -lt $n) {
        $l = $lines[$i]
        if ([string]::IsNullOrWhiteSpace($l)) { $i++; continue }
        if ($l -match '^(SUCCEEDED|FAILED|CANCELLED|Operation ended)') { $blocks.Add(@{ Type = 'Banner'; Text = $l.Trim() }); $i++; continue }
        if ($l -match '^(Records|Report):\s') { $blocks.Add(@{ Type = 'Footnote'; Text = $l.Trim() }); $i++; continue }
        $next = $(if ($i + 1 -lt $n) { $lines[$i + 1] } else { '' })
        # Table: header line + dashes line. Several dash runs give the column positions...
        if ($next -match '^\s*-{2,}(\s+-{2,})+\s*$') {
            $starts = @([regex]::Matches($next, '-{2,}') | ForEach-Object { $_.Index })
            $hdr = New-Object 'System.Collections.Generic.List[string]'
            for ($k = 0; $k -lt $starts.Count; $k++) {
                $e = $(if ($k + 1 -lt $starts.Count) { $starts[$k + 1] } else { [math]::Max($l.Length, $starts[$k]) })
                $hdr.Add($(if ($starts[$k] -lt $l.Length) { $l.Substring($starts[$k], [math]::Min($e, $l.Length) - $starts[$k]).Trim() } else { '' }))
            }
            $i += 2; $rows = New-Object 'System.Collections.Generic.List[object]'
            while ($i -lt $n -and -not [string]::IsNullOrWhiteSpace($lines[$i])) {
                $r = $lines[$i]; $cells = New-Object 'System.Collections.Generic.List[string]'
                for ($k = 0; $k -lt $starts.Count; $k++) {
                    if ($starts[$k] -ge $r.Length) { $cells.Add(''); continue }
                    $e = $(if ($k + 1 -lt $starts.Count) { [math]::Min($starts[$k + 1], $r.Length) } else { $r.Length })
                    $cells.Add($r.Substring($starts[$k], $e - $starts[$k]).Trim())
                }
                $rows.Add($cells.ToArray()); $i++
            }
            $blocks.Add(@{ Type = 'Table'; Headers = $hdr.ToArray(); Rows = $rows.ToArray() }); continue
        }
        # ...winget prints one long dash line: use where the header words start (2+ spaces apart).
        if ($next -match '^\s*-{20,}\s*$' -and ([regex]::Matches($l, '(?<=^|\s{2})\S')).Count -ge 2) {
            $starts = @([regex]::Matches($l, '(?<=^|\s{2})\S') | ForEach-Object { $_.Index })
            $hdr = @(for ($k = 0; $k -lt $starts.Count; $k++) { $e = $(if ($k + 1 -lt $starts.Count) { $starts[$k + 1] } else { $l.Length }); $l.Substring($starts[$k], $e - $starts[$k]).Trim() })
            $i += 2; $rows = New-Object 'System.Collections.Generic.List[object]'
            while ($i -lt $n -and -not [string]::IsNullOrWhiteSpace($lines[$i])) {
                $r = $lines[$i]; $cells = New-Object 'System.Collections.Generic.List[string]'
                for ($k = 0; $k -lt $starts.Count; $k++) {
                    if ($starts[$k] -ge $r.Length) { $cells.Add(''); continue }
                    $e = $(if ($k + 1 -lt $starts.Count) { [math]::Min($starts[$k + 1], $r.Length) } else { $r.Length })
                    $cells.Add($r.Substring($starts[$k], $e - $starts[$k]).Trim())
                }
                $rows.Add($cells.ToArray()); $i++
            }
            $blocks.Add(@{ Type = 'Table'; Headers = $hdr; Rows = $rows.ToArray() }); continue
        }
        # Heading with an underline of dashes or equals signs.
        if ($next -match '^\s*[-=]{3,}\s*$' -and $l.Trim().Length -le 90) { $blocks.Add(@{ Type = 'Heading'; Text = $l.Trim() }); $i += 2; continue }
        if ($l -match '^\s*[-=]{3,}\s*$') { $i++; continue }
        # "--- STDERR (review) ---" style separators.
        if ($l -match '^\s*---+\s*(.+?)\s*---+\s*$') { $blocks.Add(@{ Type = 'Heading'; Text = $Matches[1] }); $i++; continue }
        # Short line ending in a colon: sub-heading.
        if ($l -match '^\s*([A-Za-z][^:]{0,60}):\s*$') { $blocks.Add(@{ Type = 'SubHeading'; Text = $Matches[1] }); $i++; continue }
        # Bullets.
        if ($l -match $bulRe) {
            $items = New-Object 'System.Collections.Generic.List[object]'
            while ($i -lt $n -and $lines[$i] -match $bulRe) { $kind = $(if ($lines[$i].TrimStart()[0] -eq 'x') { 'bad' } elseif ($lines[$i].TrimStart()[0] -eq '!') { 'warn' } else { '' }); $items.Add(@{ Text = $Matches[1]; Kind = $kind }); $i++ }
            $blocks.Add(@{ Type = 'Bullets'; Items = $items.ToArray() }); continue
        }
        # Label: value lines.
        if ($l -match $kvRe) {
            $pairs = New-Object 'System.Collections.Generic.List[object]'
            while ($i -lt $n -and $lines[$i] -match $kvRe) { $pairs.Add(@{ Key = $Matches[1].Trim(); Value = $Matches[2].Trim() }); $i++ }
            if ($pairs.Count -ge 2) { $blocks.Add(@{ Type = 'KeyValue'; Pairs = $pairs.ToArray() }) }
            else { $blocks.Add(@{ Type = 'Para'; Lines = @("$($pairs[0].Key): $($pairs[0].Value)"); Bold = $pairs[0].Key }) }
            continue
        }
        # Paragraph: consecutive plain lines.
        $para = New-Object 'System.Collections.Generic.List[string]'
        while ($i -lt $n -and -not [string]::IsNullOrWhiteSpace($lines[$i]) -and $lines[$i] -notmatch $bulRe -and $lines[$i] -notmatch '^(SUCCEEDED|FAILED|CANCELLED|Operation ended|Records:|Report:)') {
            if ($i + 1 -lt $n -and $lines[$i + 1] -match '^\s*-{2,}(\s+-{2,})*\s*$' -and $para.Count) { break }
            $para.Add($lines[$i].Trim()); $i++
        }
        if ($para.Count) { $blocks.Add(@{ Type = 'Para'; Lines = $para.ToArray() }) } else { $i++ }
    }
    $blocks.ToArray()
}

# Words in a table cell that deserve a coloured chip.
function Get-CellKind([string]$v) {
    switch -Regex ($v.Trim()) {
        '^(OK|Good|Healthy|Safe|Verified|Succeeded|Found( on PATH)?|On|Connected|Complete|Clean)$' { return 'good' }
        '^(Warning|Note|Review|Limited|Changes|Unfinished)$' { return 'warn' }
        '^(Attention|Failed|Error|Bad|Missing|Not found.*|Off|Disconnected|Incomplete)$' { return 'bad' }
    }
    ''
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
.chip{display:inline-block;padding:1px 10px;border-radius:10px;font-size:12px;font-weight:600;border:1px solid $($p.Border)}
.chip.good{color:$($p.Good);border-color:$($p.Good)} .chip.warn{color:$($p.Warn);border-color:$($p.Warn)} .chip.bad{color:$($p.Bad);border-color:$($p.Bad)}
ul{margin:6px 0 14px;padding-left:22px} li{margin:3px 0} li.warn{color:$($p.Warn)} li.bad{color:$($p.Bad)}
p{margin:6px 0 12px}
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
    foreach ($b in $blocks) {
        switch ($b.Type) {
            'Banner' {
                $k = $(if ($b.Text -match '^SUCCEEDED') { 'good' } elseif ($b.Text -match '^FAILED') { 'bad' } else { 'warn' })
                [void]$sb.Append('<div class="banner ' + $k + '">' + (& $E $b.Text) + '</div>')
            }
            'Heading' { [void]$sb.Append('<h2>' + (& $E $b.Text) + '</h2>') }
            'SubHeading' { [void]$sb.Append('<h3>' + (& $E $b.Text) + '</h3>') }
            'Footnote' { [void]$sb.Append('<div class="foot">' + (& $E $b.Text) + '</div>') }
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
            'KeyValue' {
                [void]$sb.Append('<div class="card"><table>')
                foreach ($pr in $b.Pairs) { $ck = Get-CellKind $pr.Value; $val = & $E $pr.Value; if ($ck) { $val = '<span class="chip ' + $ck + '">' + $val + '</span>' }; [void]$sb.Append('<tr><td class="k">' + (& $E $pr.Key) + '</td><td>' + $val + '</td></tr>') }
                [void]$sb.Append('</table></div>')
            }
            'Table' {
                [void]$sb.Append('<div class="card"><table><tr>')
                foreach ($h in $b.Headers) { [void]$sb.Append('<th>' + (& $E $h) + '</th>') }
                [void]$sb.Append('</tr>')
                foreach ($r in $b.Rows) {
                    [void]$sb.Append('<tr>')
                    foreach ($c in $r) { $ck = Get-CellKind $c; $val = & $E $c; if ($ck) { $val = '<span class="chip ' + $ck + '">' + $val + '</span>' }; [void]$sb.Append('<td>' + $val + '</td>') }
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
