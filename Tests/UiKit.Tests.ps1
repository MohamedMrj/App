# UI toolkit tests: charts must draw without errors for full, empty and
# partial data in both themes (StrictMode is active via Common.ps1).
$engine = Join-Path (Split-Path -Parent $PSScriptRoot) 'Engine'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing

Describe 'UI toolkit' {
    $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"; . "$engine\UiKit.ps1"
    function Invoke-Draw([scriptblock]$draw) {
        $bmp = New-Object Drawing.Bitmap 600, 300; $g = [Drawing.Graphics]::FromImage($bmp)
        try { $g.SmoothingMode = 'AntiAlias'; & $draw $g } finally { $g.Dispose(); $bmp.Dispose() }
    }
    It 'Opt reads present and missing keys/properties without throwing' {
        Opt @{ A = 1 } 'A' | Should Be 1
        Opt @{ A = 1 } 'B' | Should BeNullOrEmpty
        Opt ([pscustomobject]@{ A = 2 }) 'A' | Should Be 2
        Opt ([pscustomobject]@{ A = 2 }) 'B' | Should BeNullOrEmpty
        Opt $null 'A' | Should BeNullOrEmpty
    }
    foreach ($theme in @('Light','Dark')) {
        It "draws every chart type in the $theme theme" {
            Set-UiTheme $theme
            $t0 = Get-Date
            { Invoke-Draw { param($g) Draw-Donut $g 10 10 200 @{ Fraction = 0.42; Center = '42%'; Sub = 'used'; Color = $null } } } | Should Not Throw
            { Invoke-Draw { param($g) Draw-Donut $g 10 10 200 @{ Fraction = $null; Center = 'Offline'; Sub = 'x' } } } | Should Not Throw
            { Invoke-Draw { param($g) Draw-HBars $g 600 300 @{ Items = @(@{ Label = 'C:\Windows'; Value = 3e10; Display = '30 GB' }, @{ Label = 'C:\Users'; Value = 1e9; Display = '1 GB' }) } } } | Should Not Throw
            { Invoke-Draw { param($g) Draw-HBars $g 600 300 @{ Items = @() } } } | Should Not Throw
            { Invoke-Draw { param($g) Draw-StackedBars $g 600 300 @{ Items = @(@{ Label = 'p'; Parts = @(1.0, 2.0, 0.0); Display = '3' }); Legend = @('a','b','c') } } } | Should Not Throw
            { Invoke-Draw { param($g) Draw-StackedBars $g 600 300 @{ Items = @() } } } | Should Not Throw
            $pts = @(@{ X = $t0.AddHours(-2); Y = 50.0 }, @{ X = $t0; Y = 60.0 }, @{ X = $t0.AddHours(-1); Y = 55.0 })
            { Invoke-Draw { param($g) Draw-LineChart $g 600 300 @{ Series = @(@{ Name = 'C:'; Points = $pts }); Unit = 'GB' } } } | Should Not Throw
            { Invoke-Draw { param($g) Draw-LineChart $g 600 300 @{ Series = @() } } } | Should Not Throw
            { Invoke-Draw { param($g) Draw-LineChart $g 600 300 @{ Series = @(@{ Name = 'one'; Points = @(@{ X = $t0; Y = 1.0 }) }) } } } | Should Not Throw
        }
    }
    It 'applies both themes to a form with every control role' {
        $f = New-Object Windows.Forms.Form
        $card = New-Card 'Title' 'Sub'; $f.Controls.Add($card)
        $kpi = New-Kpi 'Caption' 0xE80F; $f.Controls.Add($kpi)
        $b = New-Object Windows.Forms.Button; $b.Name = 'primary'; $card.Tag.Body.Controls.Add($b)
        $grid = New-Object Windows.Forms.DataGridView; $f.Controls.Add($grid)
        foreach ($theme in @('Dark','Light')) {
            Set-UiTheme $theme
            { Apply-Theme $f } | Should Not Throw
            $b.BackColor | Should Be $script:T.Accent
            $card.BackColor | Should Be $script:T.Surface
            $f.BackColor | Should Be $script:T.Bg
        }
        $f.Dispose()
    }
    It 'sets KPI state colours' {
        $k = New-Kpi 'x'
        Set-Kpi $k '10 GB' 'low' 'bad'
        $k.Tag.Value.Text | Should Be '10 GB'
        $k.Tag.Sub.ForeColor | Should Be $script:T.Bad
    }
}

Describe 'Grid sorting and share bars' {
    $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"; . "$engine\UiKit.ps1"
    function New-SortGrid {
        $g = New-Object Windows.Forms.DataGridView
        [void]$g.Columns.Add('Size', 'Size'); [void]$g.Columns.Add('Share', 'Share')
        foreach ($row in @(@('9 MB', 9MB), @('1.2 GB', 1.2GB), @('500 KB', 500KB))) {
            $i = $g.Rows.Add(); $g.Rows[$i].Cells['Size'].Value = $row[0]; $g.Rows[$i].Cells['Size'].Tag = [double]$row[1]
        }
        $g
    }
    It 'sorts a friendly size label by its numeric tag, not by text' {
        $g = New-SortGrid
        $e = New-Object Windows.Forms.DataGridViewSortCompareEventArgs $g.Columns['Size'], '1.2 GB', '9 MB', 1, 0
        Compare-GridCells $g $e
        $e.Handled | Should Be $true
        $e.SortResult -gt 0 | Should Be $true      # 1.2 GB > 9 MB although '1' < '9' as text
        $e2 = New-Object Windows.Forms.DataGridViewSortCompareEventArgs $g.Columns['Size'], '500 KB', '9 MB', 2, 0
        Compare-GridCells $g $e2
        $e2.SortResult -lt 0 | Should Be $true
    }
    It 'sorts invariant-culture numbers numerically and leaves text alone' {
        $g = New-Object Windows.Forms.DataGridView
        [void]$g.Columns.Add('N', 'N'); [void]$g.Rows.Add('10.5'); [void]$g.Rows.Add('9.25'); [void]$g.Rows.Add('abc'); [void]$g.Rows.Add('abd')
        $e = New-Object Windows.Forms.DataGridViewSortCompareEventArgs $g.Columns['N'], '10.5', '9.25', 0, 1
        Compare-GridCells $g $e
        $e.SortResult -gt 0 | Should Be $true
        $t = New-Object Windows.Forms.DataGridViewSortCompareEventArgs $g.Columns['N'], 'abc', 'abd', 2, 3
        Compare-GridCells $g $t
        $t.Handled | Should Be $false
    }
}

Describe 'Rounded buttons, badges and grid chrome' {
    $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"; . "$engine\UiKit.ps1"
    foreach ($theme in @('Light','Dark')) {
        It "rounds buttons once and keeps roles in the $theme theme" {
            Set-UiTheme $theme
            $b = New-Object Windows.Forms.Button; $b.Size = New-Object Drawing.Size(120, 36)
            Set-ButtonRole $b 'primary'; Set-ButtonRole $b 'secondary'; Set-ButtonRole $b 'navactive'
            $b.Name | Should Be 'navactive'
            $b.AccessibleDescription | Should Be 'rounded'
            ($null -ne $b.Region) | Should Be $true
            $b.FlatAppearance.BorderSize | Should Be 0
            $b.Dispose()
        }
        It "draws icon badges, header chrome and sort arrows in the $theme theme" {
            Set-UiTheme $theme
            $bmp = New-BadgeBitmap 0xE80F $script:T.Accent 40
            $bmp.Width | Should Be 40
            $bmp.Dispose()
            $round = New-BadgeBitmap 0xE73E $script:T.Good 52 $true
            $round.Height | Should Be 52
            $round.Dispose()
            $g = New-Object Windows.Forms.DataGridView
            Set-GridTheme $g
            $g.RowTemplate.Height | Should Be 36
            $g.ColumnHeadersHeight | Should Be 40
            $g.Dispose()
        }
    }
    It 'title bar theming never throws, even before a handle exists elsewhere' {
        $f = New-Object Windows.Forms.Form
        { Set-TitleBarTheme $f } | Should Not Throw
        $f.Dispose()
    }
}

Describe 'Themed scrollbars' {
    $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"; . "$engine\UiKit.ps1"
    It 'adds one overlay bar per scrolling surface, once, and skips flow-layout parents' {
        $host1 = New-Object Windows.Forms.Panel; $host1.Size = New-Object Drawing.Size(300, 300)
        $grid = New-Object Windows.Forms.DataGridView; $grid.Dock = 'Fill'
        $host1.Controls.Add($grid)
        $flowParent = New-Object Windows.Forms.FlowLayoutPanel
        $inner = New-Object Windows.Forms.Panel; $inner.AutoScroll = $true; $flowParent.Controls.Add($inner)
        $plain = New-Object Windows.Forms.Panel
        $host1.Controls.Add($flowParent); $host1.Controls.Add($plain)
        Install-UiScroll $host1; Install-UiScroll $host1
        @($host1.Controls | Where-Object { $_ -is [PCC.UiScrollBar] }).Count | Should Be 1
        @($flowParent.Controls | Where-Object { $_ -is [PCC.UiScrollBar] }).Count | Should Be 0
        $host1.Dispose()
    }
    It 'stays hidden while the target does not need to scroll' {
        $host1 = New-Object Windows.Forms.Panel; $host1.Size = New-Object Drawing.Size(300, 300)
        $p = New-Object Windows.Forms.Panel; $p.AutoScroll = $true; $p.Size = New-Object Drawing.Size(200, 200)
        $host1.Controls.Add($p); Install-UiScroll $host1
        $bar = @($host1.Controls | Where-Object { $_ -is [PCC.UiScrollBar] })[0]
        $bar.Visible | Should Be $false
        $host1.Dispose()
    }
}
