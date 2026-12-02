#requires -Version 5.1
# Builds "PC Control Center.exe" (no console window) next to Dashboard.ps1,
# with an icon drawn here. Uses only the .NET Framework compiler that ships
# with Windows; nothing is downloaded or installed. Re-run after changing
# Launcher.cs. The .exe is a build output and is not committed to Git.
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -ne 'Desktop') { throw 'Run with Windows PowerShell 5.1 (powershell.exe).' }
Add-Type -AssemblyName System.Drawing
$app = Split-Path -Parent $PSScriptRoot
$exe = Join-Path $app 'PC Control Center.exe'
$ico = Join-Path $PSScriptRoot 'app.ico'

# --- Icon: rounded accent tile with a small bar chart ---
# Classic 32-bit DIB entries: the .NET Framework compiler rejects PNG icons.
function New-IconDib([int]$s) {
    $bmp = New-IconBitmap $s
    try {
        $data = $bmp.LockBits((New-Object Drawing.Rectangle(0, 0, $s, $s)), 'ReadOnly', [Drawing.Imaging.PixelFormat]::Format32bppArgb)
        $px = New-Object byte[] ($data.Stride * $s)
        [Runtime.InteropServices.Marshal]::Copy($data.Scan0, $px, 0, $px.Length); $bmp.UnlockBits($data)
        $ms = New-Object IO.MemoryStream; $w = New-Object IO.BinaryWriter $ms
        $w.Write([uint32]40); $w.Write([int32]$s); $w.Write([int32](2 * $s)); $w.Write([uint16]1); $w.Write([uint16]32)
        $w.Write([uint32]0); $w.Write([uint32]0); $w.Write([int32]0); $w.Write([int32]0); $w.Write([uint32]0); $w.Write([uint32]0)
        for ($y = $s - 1; $y -ge 0; $y--) { $w.Write($px, $y * $data.Stride, $s * 4) }   # bottom-up BGRA rows
        $maskRow = [int]([Math]::Ceiling($s / 32.0) * 4)
        $w.Write((New-Object byte[] ($maskRow * $s)))   # AND mask unused (alpha channel)
        $w.Flush(); , $ms.ToArray()   # comma: return the byte[] intact, not unrolled
    } finally { $bmp.Dispose() }
}
function New-IconBitmap([int]$s) {
    $bmp = New-Object Drawing.Bitmap $s, $s
    $g = [Drawing.Graphics]::FromImage($bmp)
    try {
        $g.SmoothingMode = 'AntiAlias'; $g.Clear([Drawing.Color]::Transparent)
        $r = [single]($s * 0.2); $m = [single]($s * 0.04); $w = [single]($s - 2 * $m)
        $path = New-Object Drawing.Drawing2D.GraphicsPath
        $path.AddArc($m, $m, 2 * $r, 2 * $r, 180, 90); $path.AddArc($m + $w - 2 * $r, $m, 2 * $r, 2 * $r, 270, 90)
        $path.AddArc($m + $w - 2 * $r, $m + $w - 2 * $r, 2 * $r, 2 * $r, 0, 90); $path.AddArc($m, $m + $w - 2 * $r, 2 * $r, 2 * $r, 90, 90); $path.CloseFigure()
        $brush = New-Object Drawing.Drawing2D.LinearGradientBrush((New-Object Drawing.PointF(0, 0)), (New-Object Drawing.PointF($s, $s)), [Drawing.Color]::FromArgb(76, 141, 255), [Drawing.Color]::FromArgb(37, 84, 214))
        $g.FillPath($brush, $path)
        $white = New-Object Drawing.SolidBrush ([Drawing.Color]::White)
        $bw = $s * 0.13; $gap = $s * 0.06; $base = $s * 0.76; $x = $s * 0.22
        foreach ($h in @(0.22, 0.38, 0.30, 0.50)) { $g.FillRectangle($white, [single]$x, [single]($base - $s * $h), [single]$bw, [single]($s * $h)); $x += $bw + $gap }
    } finally { $g.Dispose() }
    $bmp
}
$sizes = @(16, 24, 32, 48, 64, 128)
$images = @(foreach ($s in $sizes) { , [byte[]](New-IconDib $s) })
$fs = [IO.File]::Create($ico); $bw = New-Object IO.BinaryWriter $fs
try {
    $bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
    $offset = 6 + 16 * $sizes.Count
    for ($i = 0; $i -lt $sizes.Count; $i++) {
        $d = if ($sizes[$i] -ge 256) { 0 } else { $sizes[$i] }
        $bw.Write([byte]$d); $bw.Write([byte]$d); $bw.Write([byte]0); $bw.Write([byte]0)
        $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$images[$i].Length); $bw.Write([uint32]$offset)
        $offset += $images[$i].Length
    }
    foreach ($img in $images) { $bw.Write([byte[]]$img) }
} finally { $bw.Dispose() }

# --- Compile (GUI subsystem: no console) into a temporary file, then replace ---
$tmp = Join-Path $env:TEMP ('pcc-launcher-' + [guid]::NewGuid().ToString('N') + '.exe')
$cp = New-Object CodeDom.Compiler.CompilerParameters
$cp.GenerateExecutable = $true; $cp.OutputAssembly = $tmp
$cp.CompilerOptions = "/target:winexe /optimize+ /win32icon:`"$ico`""
[void]$cp.ReferencedAssemblies.AddRange(@('System.dll', 'System.Windows.Forms.dll'))
$provider = New-Object Microsoft.CSharp.CSharpCodeProvider
$result = $provider.CompileAssemblyFromFile($cp, (Join-Path $PSScriptRoot 'Launcher.cs'))
if ($result.Errors.HasErrors) { throw ("Launcher build failed:`n" + (($result.Errors | ForEach-Object { $_.ToString() }) -join "`n")) }
Move-Item -LiteralPath $tmp -Destination $exe -Force
Write-Host "Built $exe ($([int]((Get-Item $exe).Length / 1KB)) KB)"
