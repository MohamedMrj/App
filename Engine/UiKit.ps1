# UI toolkit for the dashboard (Windows PowerShell 5.1, Windows Forms + GDI+).
# Theme palettes, themed controls, cards, KPI tiles and lightweight charts
# drawn with anti-aliased GDI+. No external chart library or framework.
# Keep this file ASCII-only (PS 5.1 reads BOM-less scripts as ANSI).

function RGB([int]$r,[int]$g,[int]$b) { [Drawing.Color]::FromArgb($r,$g,$b) }
$script:Themes = @{
    Light = @{
        Bg=(RGB 243 245 249); Surface=(RGB 255 255 255); Surface2=(RGB 247 249 252); Border=(RGB 226 231 239)
        Ink=(RGB 27 36 48); Muted=(RGB 102 112 133); Accent=(RGB 47 111 237); AccentInk=(RGB 255 255 255); AccentSoft=(RGB 232 240 254)
        Good=(RGB 18 161 80); Warn=(RGB 217 145 0); Bad=(RGB 214 69 69); Track=(RGB 230 234 241)
        Sidebar=(RGB 17 24 39); SidebarMuted=(RGB 120 134 158); SidebarInk=(RGB 203 213 225); SidebarActive=(RGB 37 49 72); SidebarAccent=(RGB 96 165 250)
        Series=@((RGB 47 111 237),(RGB 139 92 246),(RGB 20 184 166),(RGB 245 158 11),(RGB 236 72 153),(RGB 100 116 139))
    }
    Dark = @{
        Bg=(RGB 15 17 21); Surface=(RGB 24 27 34); Surface2=(RGB 30 34 43); Border=(RGB 44 49 60)
        Ink=(RGB 230 232 238); Muted=(RGB 154 163 178); Accent=(RGB 76 141 255); AccentInk=(RGB 255 255 255); AccentSoft=(RGB 33 47 77)
        Good=(RGB 52 199 120); Warn=(RGB 240 180 41); Bad=(RGB 240 98 98); Track=(RGB 44 49 60)
        Sidebar=(RGB 10 12 16); SidebarMuted=(RGB 110 122 142); SidebarInk=(RGB 170 180 196); SidebarActive=(RGB 30 38 56); SidebarAccent=(RGB 96 165 250)
        Series=@((RGB 76 141 255),(RGB 167 139 250),(RGB 45 212 191),(RGB 251 191 36),(RGB 244 114 182),(RGB 148 163 184))
    }
}
$script:T = $script:Themes.Light
$script:ThemeName = 'Light'

# Rounded single-line text box and drop-down list. They paint their own border
# (and chevron) over the native control, so everything else about them (Text,
# Items, events, sizing) is standard WinForms. Colours come from PCC.UiField,
# which Set-UiTheme keeps in step with the active theme.
if (-not ('PCC.UiCombo' -as [type])) {
    Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using System.Windows.Forms;
namespace PCC {
    public static class UiField {
        public static Color Border = Color.Gray, Focus = Color.RoyalBlue, Surface = Color.White, Ink = Color.Black, Muted = Color.Gray, SoftAccent = Color.AliceBlue;
        [DllImport("user32.dll")] public static extern IntPtr GetWindowDC(IntPtr h);
        [DllImport("user32.dll")] public static extern int ReleaseDC(IntPtr h, IntPtr dc);
        public static GraphicsPath Round(RectangleF r, float rad) {
            GraphicsPath p = new GraphicsPath(); float d = Math.Min(rad * 2, Math.Min(r.Width, r.Height));
            if (d <= 0) { p.AddRectangle(r); return p; }
            p.AddArc(r.X, r.Y, d, d, 180, 90); p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
            p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90); p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
            p.CloseFigure(); return p;
        }
        public static void Frame(Graphics g, int w, int h, Color fill, Color page, Color line, float lineWidth) {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            using (SolidBrush pb = new SolidBrush(page)) g.FillRectangle(pb, 0, 0, w, h);
            using (GraphicsPath p = Round(new RectangleF(0.5f, 0.5f, w - 2, h - 2), 7))
            using (SolidBrush fb = new SolidBrush(fill))
            using (Pen pen = new Pen(line, lineWidth)) { g.FillPath(fb, p); g.DrawPath(pen, p); }
        }
    }
    public class UiTextBox : TextBox {
        const int WM_PAINT = 0xF, WM_NCPAINT = 0x85;
        public UiTextBox() { BorderStyle = BorderStyle.FixedSingle; }
        protected override void OnSizeChanged(EventArgs e) {
            base.OnSizeChanged(e);
            if (Width < 10 || Height < 10 || Multiline) return;
            using (GraphicsPath p = UiField.Round(new RectangleF(0, 0, Width, Height), 7)) {
                Region old = Region; Region = new Region(p); if (old != null) old.Dispose();
            }
        }
        protected override void OnGotFocus(EventArgs e) { base.OnGotFocus(e); Edge(); }
        protected override void OnLostFocus(EventArgs e) { base.OnLostFocus(e); Edge(); }
        protected override void WndProc(ref Message m) {
            base.WndProc(ref m);
            if (m.Msg == WM_NCPAINT || m.Msg == WM_PAINT) Edge();
        }
        void Edge() {
            if (!IsHandleCreated || Multiline || Width < 10 || Height < 10) return;
            IntPtr dc = UiField.GetWindowDC(Handle);
            try {
                using (Graphics g = Graphics.FromHdc(dc)) {
                    g.SmoothingMode = SmoothingMode.AntiAlias;
                    Color page = Parent != null ? Parent.BackColor : SystemColors.Control;
                    using (GraphicsPath p = UiField.Round(new RectangleF(0.5f, 0.5f, Width - 2, Height - 2), 7))
                    using (Pen outer = new Pen(Focused ? UiField.Focus : UiField.Border, Focused ? 2f : 1f))
                    using (Pen cover = new Pen(page, 3f)) {
                        // cover the square native border, then draw the rounded one
                        g.DrawRectangle(cover, 0, 0, Width - 1, Height - 1);
                        g.DrawPath(outer, p);
                    }
                }
            } finally { UiField.ReleaseDC(Handle, dc); }
        }
    }
    public class UiCombo : ComboBox {
        const int WM_PAINT = 0xF;
        public UiCombo() { FlatStyle = FlatStyle.Flat; ItemHeight = 22; DrawMode = DrawMode.OwnerDrawFixed; }
        bool ListStyle { get { return DropDownStyle == ComboBoxStyle.DropDownList; } }
        protected override void OnDropDownStyleChanged(EventArgs e) {
            base.OnDropDownStyleChanged(e);
            DrawMode = ListStyle ? DrawMode.OwnerDrawFixed : DrawMode.Normal;
        }
        protected override void OnDrawItem(DrawItemEventArgs e) {
            if (e.Index < 0) return;
            bool sel = (e.State & DrawItemState.Selected) != 0 && (e.State & DrawItemState.ComboBoxEdit) == 0;
            using (SolidBrush b = new SolidBrush(sel ? UiField.SoftAccent : UiField.Surface)) e.Graphics.FillRectangle(b, e.Bounds);
            Rectangle r = new Rectangle(e.Bounds.X + 8, e.Bounds.Y, e.Bounds.Width - 12, e.Bounds.Height);
            TextRenderer.DrawText(e.Graphics, GetItemText(Items[e.Index]), Font, r, UiField.Ink, TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
        }
        protected override void OnSizeChanged(EventArgs e) {
            base.OnSizeChanged(e);
            if (Width < 10 || Height < 10) return;
            using (GraphicsPath p = UiField.Round(new RectangleF(0, 0, Width, Height), 7)) {
                Region old = Region; Region = new Region(p); if (old != null) old.Dispose();
            }
        }
        protected override void OnGotFocus(EventArgs e) { base.OnGotFocus(e); Invalidate(); }
        protected override void OnLostFocus(EventArgs e) { base.OnLostFocus(e); Invalidate(); }
        protected override void WndProc(ref Message m) {
            base.WndProc(ref m);
            if (m.Msg == WM_PAINT && ListStyle && IsHandleCreated && Width > 10 && Height > 10) Face();
        }
        void Face() {
            IntPtr dc = UiField.GetWindowDC(Handle);
            try {
                using (Graphics g = Graphics.FromHdc(dc)) {
                    Color page = Parent != null ? Parent.BackColor : SystemColors.Control;
                    Color fill = Enabled ? BackColor : UiField.SoftAccent;
                    UiField.Frame(g, Width, Height, fill, page, Focused ? UiField.Focus : UiField.Border, Focused ? 2f : 1f);
                    Color ink = Enabled ? ForeColor : UiField.Muted;
                    Rectangle tr = new Rectangle(10, 0, Width - 34, Height);
                    TextRenderer.DrawText(g, SelectedItem == null ? Text : GetItemText(SelectedItem), Font, tr, ink, TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
                    float cx = Width - 16, cy = Height / 2f;
                    using (Pen pen = new Pen(UiField.Muted, 1.8f)) {
                        pen.StartCap = LineCap.Round; pen.EndCap = LineCap.Round; pen.LineJoin = LineJoin.Round;
                        g.DrawLines(pen, new PointF[] { new PointF(cx - 4, cy - 2), new PointF(cx, cy + 2), new PointF(cx + 4, cy - 2) });
                    }
                }
            } finally { UiField.ReleaseDC(Handle, dc); }
        }
    }
    // Themed vertical scrollbar drawn over the native one. The native bar keeps
    // doing the real scrolling; this reads its state, paints a slim thumb in the
    // app colours and translates drags / track clicks back into scroll positions.
    public class UiScrollBar : Control {
        [StructLayout(LayoutKind.Sequential)] struct SCROLLINFO { public int cbSize, fMask, nMin, nMax, nPage, nPos, nTrackPos; }
        [DllImport("user32.dll")] static extern bool GetScrollInfo(IntPtr h, int bar, ref SCROLLINFO si);
        [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h, int msg, IntPtr w, IntPtr l);
        Control target; Timer tick;
        int lo, hi, large, val;           // WinForms convention: max value = hi - large + 1
        bool dragging, hover; int dragOff;
        public UiScrollBar(Control t) {
            target = t;
            SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.Selectable, true);
            SetStyle(ControlStyles.Selectable, false); TabStop = false; Visible = false;
            tick = new Timer(); tick.Interval = 60; tick.Tick += delegate { Sync(); }; tick.Start();
            t.Disposed += delegate { tick.Stop(); tick.Dispose(); Dispose(); };
        }
        int MaxVal { get { return Math.Max(lo, hi - large + 1); } }
        bool Read(out Rectangle bar) {
            bar = Rectangle.Empty;
            Control p = target.Parent; if (p == null) return false;
            DataGridView dgv = target as DataGridView;
            if (dgv != null) {
                foreach (Control c in dgv.Controls) {
                    VScrollBar vs = c as VScrollBar;
                    if (vs != null && vs.Visible) {
                        lo = vs.Minimum; hi = vs.Maximum; large = Math.Max(1, vs.LargeChange); val = vs.Value;
                        Point o = p.PointToClient(dgv.PointToScreen(vs.Location));
                        bar = new Rectangle(o.X, o.Y, vs.Width, vs.Height); return true;
                    }
                }
                return false;
            }
            int sbw = SystemInformation.VerticalScrollBarWidth;
            Point org = p.PointToClient(target.PointToScreen(Point.Empty));
            ScrollableControl sc = target as ScrollableControl;
            if (sc != null) {
                if (!sc.VerticalScroll.Visible) return false;
                lo = sc.VerticalScroll.Minimum; hi = sc.VerticalScroll.Maximum; large = Math.Max(1, sc.VerticalScroll.LargeChange); val = sc.VerticalScroll.Value;
            } else {
                SCROLLINFO si = new SCROLLINFO(); si.cbSize = Marshal.SizeOf(typeof(SCROLLINFO)); si.fMask = 0x17;
                if (!target.IsHandleCreated || !GetScrollInfo(target.Handle, 1, ref si)) return false;
                if (si.nMax - si.nMin + 1 <= si.nPage) return false;
                lo = si.nMin; hi = si.nMax; large = Math.Max(1, si.nPage); val = si.nPos;
            }
            bar = new Rectangle(org.X + target.ClientSize.Width, org.Y, sbw, target.ClientSize.Height);
            return bar.Width > 2 && bar.Height > 10;
        }
        void Sync() {
            if (target.IsDisposed || !target.Visible || target.Parent == null || !target.IsHandleCreated) { if (Visible) Visible = false; return; }
            if (Parent != target.Parent) { Parent = target.Parent; }
            if (dragging) { return; }
            Rectangle r;
            if (!Read(out r)) { if (Visible) Visible = false; return; }
            bool changed = Bounds != r;
            if (changed) Bounds = r;
            if (!Visible) { Visible = true; changed = true; }
            if (Parent.Controls.GetChildIndex(this) != 0) BringToFront();
            Invalidate();
        }
        void Thumb(out int top, out int h) {
            int pad = 3; int track = Height - 2 * pad;
            int span = hi - lo + 1;
            h = Math.Max(26, (int)((long)track * large / Math.Max(1, span))); if (h > track) h = track;
            int mv = MaxVal - lo;
            top = pad + (mv <= 0 ? 0 : (int)((long)(track - h) * (val - lo) / mv));
        }
        void Scroll(int pos) {
            pos = Math.Max(lo, Math.Min(MaxVal, pos));
            DataGridView dgv = target as DataGridView;
            if (dgv != null) { if (dgv.RowCount > 0) { try { dgv.FirstDisplayedScrollingRowIndex = Math.Max(0, Math.Min(dgv.RowCount - 1, pos)); } catch { } } }
            else if (target is ScrollableControl) { ScrollableControl sc = (ScrollableControl)target; sc.AutoScrollPosition = new Point(sc.HorizontalScroll.Value, pos); }
            else { SendMessage(target.Handle, 0x115, (IntPtr)((pos << 16) | 5), IntPtr.Zero); SendMessage(target.Handle, 0x115, (IntPtr)8, IntPtr.Zero); }
            val = pos; Invalidate();
        }
        protected override void OnPaint(PaintEventArgs e) {
            Graphics g = e.Graphics;
            Color bg = target.BackColor; if (bg.A < 255 && target.Parent != null) bg = target.Parent.BackColor;
            g.Clear(bg);
            int top, h; Thumb(out top, out h);
            int w = (hover || dragging) ? 8 : 6;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            Color c = (hover || dragging) ? UiField.Focus : Color.FromArgb(150, UiField.Muted);
            using (GraphicsPath p = UiField.Round(new RectangleF((Width - w) / 2f, top, w, h), w / 2f))
            using (SolidBrush b = new SolidBrush(c)) g.FillPath(b, p);
        }
        protected override void OnMouseEnter(EventArgs e) { base.OnMouseEnter(e); hover = true; Invalidate(); }
        protected override void OnMouseLeave(EventArgs e) { base.OnMouseLeave(e); hover = false; Invalidate(); }
        protected override void OnMouseDown(MouseEventArgs e) {
            base.OnMouseDown(e);
            if (e.Button != MouseButtons.Left) return;
            int top, h; Thumb(out top, out h);
            if (e.Y >= top && e.Y <= top + h) { dragging = true; dragOff = e.Y - top; Capture = true; }
            else Scroll(val + (e.Y < top ? -large : large));
        }
        protected override void OnMouseMove(MouseEventArgs e) {
            base.OnMouseMove(e);
            if (!dragging) return;
            int top, h; Thumb(out top, out h);
            int track = Height - 6 - h; int mv = MaxVal - lo;
            if (track <= 0 || mv <= 0) return;
            int nt = e.Y - dragOff - 3;
            Scroll(lo + (int)((long)Math.Max(0, Math.Min(track, nt)) * mv / track));
        }
        protected override void OnMouseUp(MouseEventArgs e) { base.OnMouseUp(e); dragging = false; Capture = false; Sync(); }
        protected override void OnMouseWheel(MouseEventArgs e) {
            base.OnMouseWheel(e);
            DataGridView dgv = target as DataGridView;
            int step = dgv != null ? 3 : Math.Max(40, large / 6);
            Scroll(val - Math.Sign(e.Delta) * step);
        }
    }
}
'@
}
function Set-UiTheme([string]$Name) {
    if (-not $script:Themes.ContainsKey($Name)) { $Name = 'Light' }; $script:ThemeName = $Name; $script:T = $script:Themes[$Name]
    [PCC.UiField]::Border = $script:T.Border; [PCC.UiField]::Focus = $script:T.Accent; [PCC.UiField]::Surface = $script:T.Surface
    [PCC.UiField]::Ink = $script:T.Ink; [PCC.UiField]::Muted = $script:T.Muted; [PCC.UiField]::SoftAccent = $script:T.AccentSoft
}
Set-UiTheme 'Light'

$script:IconFont = $null
function Get-IconFontName {
    if ($null -eq $script:IconFont) {
        $fams = @([Drawing.FontFamily]::Families | ForEach-Object { $_.Name })
        $script:IconFont = if ($fams -contains 'Segoe Fluent Icons') { 'Segoe Fluent Icons' } elseif ($fams -contains 'Segoe MDL2 Assets') { 'Segoe MDL2 Assets' } else { '' }
    }
    $script:IconFont
}
# Render one icon glyph (code point) to a bitmap for buttons.
function New-GlyphBitmap([int]$Code,[Drawing.Color]$Color,[int]$Size=18) {
    $bmp = New-Object Drawing.Bitmap ($Size + 4), ($Size + 4)
    $fontName = Get-IconFontName
    if (-not $fontName) { return $bmp }
    $g = [Drawing.Graphics]::FromImage($bmp)
    try {
        $g.TextRenderingHint = 'AntiAliasGridFit'
        $f = New-Object Drawing.Font($fontName, ($Size * 0.75), [Drawing.FontStyle]::Regular, [Drawing.GraphicsUnit]::Point)
        $br = New-Object Drawing.SolidBrush $Color
        $sf = New-Object Drawing.StringFormat; $sf.Alignment = 'Center'; $sf.LineAlignment = 'Center'
        $g.DrawString([string][char]$Code, $f, $br, (New-Object Drawing.RectangleF(0, 0, ($Size + 4), ($Size + 4))), $sf)
        $f.Dispose(); $br.Dispose()
    } finally { $g.Dispose() }
    $bmp
}

# Icon on a soft tinted rounded badge (KPI tiles, status banner).
function New-BadgeBitmap([int]$Code,[Drawing.Color]$Color,[int]$Size=40,[bool]$Round=$false) {
    $bmp = New-Object Drawing.Bitmap $Size, $Size
    $g = [Drawing.Graphics]::FromImage($bmp)
    try {
        $g.SmoothingMode = 'AntiAlias'
        $tint = [Drawing.Color]::FromArgb($(if ($script:ThemeName -eq 'Dark') { 46 } else { 30 }), $Color)
        $br = New-Object Drawing.SolidBrush $tint
        if ($Round) { $g.FillEllipse($br, 0, 0, ($Size - 1), ($Size - 1)) }
        else { $p = New-RoundedPath (New-Object Drawing.RectangleF(0, 0, ($Size - 1), ($Size - 1))) ($Size * 0.28); $g.FillPath($br, $p); $p.Dispose() }
        $br.Dispose()
        $glyphSize = [int]($Size * 0.5)
        $glyph = New-GlyphBitmap $Code $Color $glyphSize
        $g.DrawImage($glyph, [int](($Size - $glyph.Width) / 2), [int](($Size - $glyph.Height) / 2))
        $glyph.Dispose()
    } finally { $g.Dispose() }
    $bmp
}

# Match the window caption to the theme (Windows 11 DWM; silently ignored elsewhere).
function Set-TitleBarTheme($Form) {
    try {
        if (-not ('PccDwm' -as [type])) {
            Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class PccDwm { [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size); }'
        }
        $h = $Form.Handle
        $dark = if ($script:ThemeName -eq 'Dark') { 1 } else { 0 }
        [void][PccDwm]::DwmSetWindowAttribute($h, 20, [ref]$dark, 4)
        $bgc = $script:T.Bg; $cap = $bgc.R + ($bgc.G * 256) + ($bgc.B * 65536)
        [void][PccDwm]::DwmSetWindowAttribute($h, 35, [ref]$cap, 4)
        $ink = $script:T.Ink; $txt = $ink.R + ($ink.G * 256) + ($ink.B * 65536)
        [void][PccDwm]::DwmSetWindowAttribute($h, 36, [ref]$txt, 4)
    } catch { }
}

# Optional field of a hashtable or object. Under StrictMode, reading a missing
# hashtable key or property as $x.Name throws, so chart data uses this.
function Opt($Obj,[string]$Key) {
    if ($null -eq $Obj) { return $null }
    if ($Obj -is [Collections.IDictionary]) { if ($Obj.Contains($Key)) { return $Obj[$Key] } else { return $null } }
    if ($Obj.PSObject.Properties[$Key]) { return $Obj.$Key }
    $null
}
function Enable-DoubleBuffer($Control) {
    $prop = [Windows.Forms.Control].GetProperty('DoubleBuffered', [Reflection.BindingFlags]'NonPublic,Instance')
    $prop.SetValue($Control, $true, $null)
}

function New-RoundedPath([Drawing.RectangleF]$R,[float]$Radius) {
    $p = New-Object Drawing.Drawing2D.GraphicsPath
    $d = [Math]::Min($Radius * 2, [Math]::Min($R.Width, $R.Height))
    if ($d -le 0) { $p.AddRectangle($R); return $p }
    $p.AddArc($R.X, $R.Y, $d, $d, 180, 90)
    $p.AddArc($R.Right - $d, $R.Y, $d, $d, 270, 90)
    $p.AddArc($R.Right - $d, $R.Bottom - $d, $d, $d, 0, 90)
    $p.AddArc($R.X, $R.Bottom - $d, $d, $d, 90, 90)
    $p.CloseFigure(); $p
}

# A card: rounded surface with an optional title and a content panel.
# Returns the outer panel; .Tag.Body is where content goes.
function New-Card([string]$Title='',[string]$Subtitle='') {
    $card = New-Object Windows.Forms.Panel
    $card.Name = 'card'; $card.Padding = New-Object Windows.Forms.Padding(16,12,16,12); $card.Margin = New-Object Windows.Forms.Padding(8)
    $card.Dock = 'Fill'
    Enable-DoubleBuffer $card
    $body = New-Object Windows.Forms.Panel; $body.Dock = 'Fill'; $body.Name = 'cardbody'
    $card.Controls.Add($body)
    if ($Subtitle) { $s = New-Object Windows.Forms.Label; $s.Text = $Subtitle; $s.Dock = 'Top'; $s.Height = 22; $s.Name = 'muted'; $s.Font = New-Object Drawing.Font('Segoe UI', 9); $card.Controls.Add($s) }
    if ($Title) { $t = New-Object Windows.Forms.Label; $t.Text = $Title; $t.Dock = 'Top'; $t.Height = 28; $t.Name = 'cardtitle'; $t.Font = New-Object Drawing.Font('Segoe UI Semibold', 12); $card.Controls.Add($t) }
    $card.Tag = @{ Body = $body }
    $card.Add_Resize({ param($s,$e) Update-CardRegion $s })
    $card.Add_Paint({ param($s,$e)
        try {
            $e.Graphics.SmoothingMode = 'AntiAlias'
            $r = New-Object Drawing.RectangleF(0.5, 0.5, ($s.Width - 1.5), ($s.Height - 1.5))
            $path = New-RoundedPath $r 10
            $pen = New-Object Drawing.Pen $script:T.Border
            $e.Graphics.DrawPath($pen, $path); $pen.Dispose(); $path.Dispose()
            # Optional status stripe on the left edge (Tag.Accent = colour).
            $accent = Opt $s.Tag 'Accent'
            if ($accent) {
                $bar = New-RoundedPath (New-Object Drawing.RectangleF(0, 14, 5, ($s.Height - 28))) 2.5
                $ab = New-Object Drawing.SolidBrush $accent; $e.Graphics.FillPath($ab, $bar); $ab.Dispose(); $bar.Dispose()
            }
        } catch { }
    })
    $card
}
function Update-CardRegion($Card) {
    if ($Card.Width -lt 4 -or $Card.Height -lt 4) { return }
    $path = New-RoundedPath (New-Object Drawing.RectangleF(0, 0, $Card.Width, $Card.Height)) 10
    $old = $Card.Region; $Card.Region = New-Object Drawing.Region $path; if ($old) { $old.Dispose() }
    $path.Dispose(); $Card.Invalidate()
}

# KPI tile: small caption, large value, coloured sub-line, optional icon.
function New-Kpi([string]$Caption,[int]$Icon=0) {
    $card = New-Card
    $card.Padding = New-Object Windows.Forms.Padding(18,14,18,12)
    $body = $card.Tag.Body
    $sub = New-Object Windows.Forms.Label; $sub.Dock = 'Top'; $sub.Height = 22; $sub.Name = 'muted'; $sub.Font = New-Object Drawing.Font('Segoe UI', 9); $sub.AutoEllipsis = $true
    $val = New-Object Windows.Forms.Label; $val.Dock = 'Top'; $val.Height = 46; $val.Name = 'kpivalue'; $val.Font = New-Object Drawing.Font('Segoe UI Semibold', 22); $val.Text = '-'; $val.AutoEllipsis = $true
    $cap = New-Object Windows.Forms.Label; $cap.Dock = 'Top'; $cap.Height = 22; $cap.Name = 'muted'; $cap.Font = New-Object Drawing.Font('Segoe UI Semibold', 9.5); $cap.Text = $Caption.ToUpperInvariant()
    $body.Controls.Add($sub); $body.Controls.Add($val); $body.Controls.Add($cap)
    if ($Icon) {
        $pic = New-Object Windows.Forms.PictureBox; $pic.Size = New-Object Drawing.Size(40,40); $pic.Anchor = 'Top,Right'; $pic.Name = 'kpiicon'; $pic.Tag = $Icon
        $pic.Location = New-Object Drawing.Point(($body.Width - 42), 0)
        $body.Controls.Add($pic); $pic.BringToFront()
    }
    $card.Tag.Value = $val; $card.Tag.Sub = $sub; $card.Tag.Caption = $cap
    $card
}
# Status colour for KPI sub-lines: 'good' | 'warn' | 'bad' | '' (muted).
function Set-Kpi($Kpi,[string]$Value,[string]$Sub,[string]$State='') {
    $Kpi.Tag.Value.Text = $Value; $Kpi.Tag.Sub.Text = $Sub
    $Kpi.Tag.Sub.Tag = $State
    $Kpi.Tag.Sub.ForeColor = switch ($State) { 'good' { $script:T.Good } 'warn' { $script:T.Warn } 'bad' { $script:T.Bad } default { $script:T.Muted } }
}

# A chart: a double-buffered panel that calls $Draw (g, width, height, data).
function New-Chart([scriptblock]$Draw) {
    $p = New-Object Windows.Forms.Panel; $p.Dock = 'Fill'; $p.Name = 'chart'
    Enable-DoubleBuffer $p
    $p.Tag = @{ Draw = $Draw; Data = $null }
    $p.Add_Paint({ param($s,$e)
        try {
            $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'ClearTypeGridFit'
            & $s.Tag.Draw $g $s.ClientSize.Width $s.ClientSize.Height $s.Tag.Data
        } catch {
            try { $e.Graphics.DrawString("Chart unavailable: $($_.Exception.Message)", (New-Object Drawing.Font('Segoe UI', 9)), (New-Object Drawing.SolidBrush $script:T.Muted), 4, 4) } catch { }
        }
    })
    $p.Add_Resize({ param($s,$e) $s.Invalidate() })
    $p
}
function Set-ChartData($Chart,$Data) { $Chart.Tag.Data = $Data; $Chart.Invalidate() }

function Draw-Text($g,[string]$Text,[float]$Size,[Drawing.Color]$Color,[float]$X,[float]$Y,[string]$Align='Near',[bool]$Bold=$false,[float]$Width=0) {
    $f = New-Object Drawing.Font($(if ($Bold) { 'Segoe UI Semibold' } else { 'Segoe UI' }), $Size)
    $b = New-Object Drawing.SolidBrush $Color
    $sf = New-Object Drawing.StringFormat; $sf.Alignment = $Align; $sf.Trimming = 'EllipsisCharacter'; $sf.FormatFlags = 'NoWrap'
    if ($Width -gt 0) {
        $rx = switch ($Align) { 'Center' { $X - $Width / 2 } 'Far' { $X - $Width } default { $X } }
        $g.DrawString($Text, $f, $b, (New-Object Drawing.RectangleF($rx, $Y, $Width, ($Size * 2))), $sf)
    } else { $g.DrawString($Text, $f, $b, $X, $Y, $sf) }
    $f.Dispose(); $b.Dispose(); $sf.Dispose()
}

# Donut: Data = @{ Fraction (0..1 or $null = offline); Center; Sub; Title; Color }
function Draw-Donut($g,[float]$X,[float]$Y,[float]$D,$Data) {
    $thick = [Math]::Max(10, $D * 0.13)
    $r = New-Object Drawing.RectangleF(($X + $thick / 2), ($Y + $thick / 2), ($D - $thick), ($D - $thick))
    $track = New-Object Drawing.Pen($script:T.Track, $thick)
    $g.DrawArc($track, $r, 0, 360); $track.Dispose()
    if ($null -ne $Data.Fraction) {
        $col = if (Opt $Data Color) { Opt $Data Color } else { $script:T.Accent }
        $pen = New-Object Drawing.Pen($col, $thick); $pen.StartCap = 'Round'; $pen.EndCap = 'Round'
        $sweep = [float]([Math]::Max(0.5, [Math]::Min(359.9, 360 * $Data.Fraction)))
        $g.DrawArc($pen, $r, -90, $sweep); $pen.Dispose()
    }
    $cx = $X + $D / 2
    Draw-Text $g $Data.Center ([Math]::Max(11, $D * 0.12)) $script:T.Ink $cx ($Y + $D / 2 - $D * 0.14) 'Center' $true ($D - 2 * $thick)
    Draw-Text $g $Data.Sub 9 $script:T.Muted $cx ($Y + $D / 2 + $D * 0.04) 'Center' $false ($D - 2 * $thick)
}

# Horizontal bars: Data = @{ Items = @(@{Label; Value; Display; Color?}); Note }
function Draw-HBars($g,[float]$W,[float]$H,$Data) {
    $items = @($Data.Items)
    if (-not $items.Count) { Draw-Text $g $(if (Opt $Data Empty) { Opt $Data Empty } else { 'No data yet.' }) 10 $script:T.Muted 4 8; return }
    $labelW = [Math]::Min(220, $W * 0.34); $valueW = 86
    $note = 0; if (Opt $Data Note) { $note = 22 }
    $rowH = [Math]::Min(34, ($H - $note) / $items.Count)
    $max = 0.0; foreach ($i in $items) { if ([double]$i.Value -gt $max) { $max = [double]$i.Value } }
    if ($max -le 0) { $max = 1 }
    $barX = $labelW + 8; $barW = [Math]::Max(20, $W - $barX - $valueW - 6)
    $n = 0
    foreach ($i in $items) {
        $y = $n * $rowH
        $col = if (Opt $i Color) { Opt $i Color } else { $script:T.Series[$n % $script:T.Series.Count] }
        Draw-Text $g $i.Label 9.5 $script:T.Ink 0 ($y + $rowH / 2 - 9) 'Near' $false $labelW
        $bh = [Math]::Max(6, [Math]::Min(14, $rowH * 0.45))
        $track = New-Object Drawing.RectangleF($barX, ($y + ($rowH - $bh) / 2), $barW, $bh)
        $tp = New-RoundedPath $track ($bh / 2); $tb = New-Object Drawing.SolidBrush $script:T.Track; $g.FillPath($tb, $tp); $tb.Dispose(); $tp.Dispose()
        $len = [float]([Math]::Max($bh, $barW * ([double]$i.Value / $max)))
        $bar = New-Object Drawing.RectangleF($barX, ($y + ($rowH - $bh) / 2), $len, $bh)
        $bp = New-RoundedPath $bar ($bh / 2); $bb = New-Object Drawing.SolidBrush $col; $g.FillPath($bb, $bp); $bb.Dispose(); $bp.Dispose()
        Draw-Text $g $i.Display 9.5 $script:T.Muted ($W - 2) ($y + $rowH / 2 - 9) 'Far' $true $valueW
        $n++
    }
    if (Opt $Data Note) { Draw-Text $g (Opt $Data Note) 8.5 $script:T.Muted 0 ($H - 18) 'Near' $false $W }
}

# Stacked horizontal bars: Data = @{ Items = @(@{Label; Parts=@(values); Display}); Legend=@(names) }
function Draw-StackedBars($g,[float]$W,[float]$H,$Data) {
    $items = @($Data.Items)
    if (-not $items.Count) { Draw-Text $g $(if (Opt $Data Empty) { Opt $Data Empty } else { 'No data yet.' }) 10 $script:T.Muted 4 8; return }
    $legendH = 24
    $x = 0.0
    $legend = @(Opt $Data Legend)
    for ($k = 0; $k -lt $legend.Count; $k++) {
        $b = New-Object Drawing.SolidBrush $script:T.Series[$k]; $g.FillEllipse($b, $x, 5, 10, 10); $b.Dispose()
        Draw-Text $g $legend[$k] 9 $script:T.Muted ($x + 14) 1
        $x += 24 + ($legend[$k].Length * 7)
    }
    $labelW = [Math]::Min(200, $W * 0.3); $valueW = 80
    $rowH = [Math]::Min(30, ($H - $legendH) / $items.Count)
    $max = 0.0; foreach ($i in $items) { $s = 0.0; foreach ($v in $i.Parts) { $s += [double]$v }; if ($s -gt $max) { $max = $s } }
    if ($max -le 0) { $max = 1 }
    $barX = $labelW + 8; $barW = [Math]::Max(20, $W - $barX - $valueW - 6)
    $n = 0
    foreach ($i in $items) {
        $y = $legendH + $n * $rowH
        Draw-Text $g $i.Label 9.5 $script:T.Ink 0 ($y + $rowH / 2 - 9) 'Near' $false $labelW
        $bh = [Math]::Max(6, [Math]::Min(14, $rowH * 0.5)); $bx = $barX
        $k = 0
        foreach ($v in $i.Parts) {
            $len = [float]($barW * ([double]$v / $max))
            if ($len -ge 0.5) { $b = New-Object Drawing.SolidBrush $script:T.Series[$k]; $g.FillRectangle($b, $bx, ($y + ($rowH - $bh) / 2), $len, $bh); $b.Dispose(); $bx += $len }
            $k++
        }
        Draw-Text $g $i.Display 9.5 $script:T.Muted ($W - 2) ($y + $rowH / 2 - 9) 'Far' $true $valueW
        $n++
    }
}

# Line chart: Data = @{ Series = @(@{Name; Color?; Points=@(@{X=[datetime]; Y=[double]})}); Unit='GB' }
function Draw-LineChart($g,[float]$W,[float]$H,$Data) {
    $series = @($Data.Series | Where-Object { @($_.Points).Count -gt 0 })
    if (-not $series.Count) { Draw-Text $g $(if (Opt $Data Empty) { Opt $Data Empty } else { 'No history yet.' }) 10 $script:T.Muted 4 8; return }
    $minX = [DateTime]::MaxValue; $maxX = [DateTime]::MinValue; $minY = [double]::MaxValue; $maxY = [double]::MinValue
    foreach ($s in $series) { foreach ($p in $s.Points) {
        if ($p.X -lt $minX) { $minX = $p.X }; if ($p.X -gt $maxX) { $maxX = $p.X }
        if ($p.Y -lt $minY) { $minY = $p.Y }; if ($p.Y -gt $maxY) { $maxY = $p.Y } } }
    $pad = [Math]::Max(1.0, ($maxY - $minY) * 0.15)
    $minY = [Math]::Max(0, [Math]::Floor($minY - $pad)); $maxY = [Math]::Ceiling($maxY + $pad)
    if ($null -ne (Opt $Data MinY)) { $minY = [double](Opt $Data MinY) }; if ($null -ne (Opt $Data MaxY)) { $maxY = [double](Opt $Data MaxY) }
    $left = 48; $bottom = 40; $top = 26; $right = 12
    $pw = $W - $left - $right; $ph = $H - $top - $bottom
    if ($pw -lt 20 -or $ph -lt 20) { return }
    $span = ($maxX - $minX).TotalSeconds; if ($span -le 0) { $span = 1 }
    $grid = New-Object Drawing.Pen $script:T.Border
    $grid.DashStyle = 'Dash'; $grid.DashPattern = [float[]]@(3, 4)
    for ($i = 0; $i -le 4; $i++) {
        $yv = $minY + ($maxY - $minY) * $i / 4; $yy = $top + $ph - $ph * $i / 4
        $g.DrawLine($grid, $left, $yy, ($left + $pw), $yy)
        Draw-Text $g ('{0:N0}' -f $yv) 8.5 $script:T.Muted ($left - 6) ($yy - 8) 'Far' $false 44
    }
    $grid.Dispose()
    Draw-Text $g ([string](Opt $Data Unit)) 8.5 $script:T.Muted 0 0
    $sameDay = ($minX.Date -eq $maxX.Date)
    $fmt = if ($sameDay) { 'HH:mm' } else { 'd MMM' }
    if (Opt $Data TimeFormat) { $fmt = [string](Opt $Data TimeFormat) }
    $labels = 4; for ($i = 0; $i -le $labels; $i++) {
        $t = $minX.AddSeconds($span * $i / $labels); $xx = $left + $pw * $i / $labels
        Draw-Text $g $t.ToString($fmt, [Globalization.CultureInfo]::InvariantCulture) 8.5 $script:T.Muted $xx ($top + $ph + 6) 'Center' $false 70
    }
    $lx = $left
    $k = 0
    foreach ($s in $series) {
        $col = if (Opt $s Color) { Opt $s Color } else { $script:T.Series[$k % $script:T.Series.Count] }
        $pts = New-Object 'System.Collections.Generic.List[Drawing.PointF]'
        foreach ($p in @($s.Points | Sort-Object { $_.X })) {
            $xx = $left + $pw * (($p.X - $minX).TotalSeconds / $span)
            $yy = $top + $ph - $ph * (($p.Y - $minY) / [Math]::Max(0.0001, ($maxY - $minY)))
            $pts.Add((New-Object Drawing.PointF([float]$xx, [float]$yy)))
        }
        $pen = New-Object Drawing.Pen($col, 2.5); $pen.LineJoin = 'Round'
        if ($pts.Count -gt 1) {
            # Soft area under the line, fading to transparent at the baseline.
            $arr = $pts.ToArray(); $baseY = [float]($top + $ph)
            $poly = New-Object 'System.Collections.Generic.List[Drawing.PointF]'
            $poly.Add((New-Object Drawing.PointF($arr[0].X, $baseY))); foreach ($pt in $arr) { $poly.Add($pt) }; $poly.Add((New-Object Drawing.PointF($arr[$arr.Length - 1].X, $baseY)))
            $areaRect = New-Object Drawing.RectangleF($left, $top, $pw, ($ph + 1))
            $fill = New-Object Drawing.Drawing2D.LinearGradientBrush($areaRect, [Drawing.Color]::FromArgb(70, $col), [Drawing.Color]::FromArgb(0, $col), 90.0)
            $g.FillPolygon($fill, $poly.ToArray()); $fill.Dispose()
            $g.DrawLines($pen, $arr)
        }
        # Marker on the latest point only.
        if ($pts.Count -gt 0) {
            $lp = $pts[$pts.Count - 1]
            $halo = New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb(50, $col)); $g.FillEllipse($halo, ($lp.X - 7), ($lp.Y - 7), 14, 14); $halo.Dispose()
            $core = New-Object Drawing.SolidBrush $script:T.Surface; $g.FillEllipse($core, ($lp.X - 4.5), ($lp.Y - 4.5), 9, 9); $core.Dispose()
            $ring = New-Object Drawing.Pen($col, 2.5); $g.DrawEllipse($ring, ($lp.X - 4.5), ($lp.Y - 4.5), 9, 9); $ring.Dispose()
        }
        $pen.Dispose()
        $lb = New-Object Drawing.SolidBrush $col; $g.FillEllipse($lb, ($lx), ($H - 14), 10, 10); $lb.Dispose()
        Draw-Text $g $s.Name 9 $script:T.Muted ($lx + 14) ($H - 18)
        $lx += 30 + $s.Name.Length * 7
        $k++
    }
}

# Grid cell painter for a column named 'Share': value is a percentage (invariant
# culture string, 0-100) drawn as a bar with the number beside it.
function Paint-ShareCell($Grid,$e) {
    if ($e.RowIndex -lt 0 -or $e.ColumnIndex -lt 0) { return }
    if ($Grid.Columns[$e.ColumnIndex].Name -ne 'Share') { return }
    $e.Handled = $true
    $e.PaintBackground($e.ClipBounds, $true)
    $pct = 0.0
    [void][double]::TryParse([string]$e.Value, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$pct)
    $pct = [Math]::Max(0.0, [Math]::Min(100.0, $pct))
    $r = $e.CellBounds
    $textW = 46; $barH = 8
    $barW = [float]([Math]::Max(10, $r.Width - 20 - $textW))
    $x = [float]($r.X + 8); $y = [float]($r.Y + ($r.Height - $barH) / 2)
    $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
    $track = New-RoundedPath (New-Object Drawing.RectangleF($x, $y, $barW, $barH)) ($barH / 2)
    $tb = New-Object Drawing.SolidBrush $script:T.Track; $g.FillPath($tb, $track); $tb.Dispose(); $track.Dispose()
    if ($pct -gt 0) {
        $len = [float]([Math]::Max($barH, $barW * $pct / 100.0))
        $col = if ($pct -ge 50) { $script:T.Warn } else { $script:T.Accent }
        $fp = New-RoundedPath (New-Object Drawing.RectangleF($x, $y, $len, $barH)) ($barH / 2)
        $fb = New-Object Drawing.SolidBrush $col; $g.FillPath($fb, $fp); $fb.Dispose(); $fp.Dispose()
    }
    $f = New-Object Drawing.Font('Segoe UI', 9)
    $br = New-Object Drawing.SolidBrush $script:T.Muted
    $sf = New-Object Drawing.StringFormat; $sf.Alignment = 'Far'; $sf.LineAlignment = 'Center'
    $g.DrawString(('{0:N0}%' -f $pct), $f, $br, (New-Object Drawing.RectangleF(($r.Right - $textW - 6), $r.Y, $textW, $r.Height)), $sf)
    $f.Dispose(); $br.Dispose(); $sf.Dispose()
}
# Sort key of two grid cells: a numeric Tag (e.g. bytes behind a "1.2 GB" label)
# wins, then invariant numbers, otherwise the caller falls back to text order.
function Compare-GridCells($Grid,$e) {
    $a = 0.0; $b = 0.0; $inv = [Globalization.CultureInfo]::InvariantCulture; $st = [Globalization.NumberStyles]::Float
    $t1 = $Grid.Rows[$e.RowIndex1].Cells[$e.Column.Index].Tag; $t2 = $Grid.Rows[$e.RowIndex2].Cells[$e.Column.Index].Tag
    if ($null -ne $t1 -and $null -ne $t2 -and $t1 -is [ValueType] -and $t2 -is [ValueType]) { $e.SortResult = ([double]$t1).CompareTo([double]$t2); $e.Handled = $true; return }
    if ([double]::TryParse([string]$e.CellValue1, $st, $inv, [ref]$a) -and [double]::TryParse([string]$e.CellValue2, $st, $inv, [ref]$b)) { $e.SortResult = $a.CompareTo($b); $e.Handled = $true }
}
# Buttons are rounded (Region) with an anti-aliased border / active marker
# painted on top. Handlers are attached once per button.
$script:BtnRadius = 8
$script:BtnResize = { param($s,$e)
    if ($s.Width -lt 4 -or $s.Height -lt 4) { return }
    $path = New-RoundedPath (New-Object Drawing.RectangleF(0, 0, $s.Width, $s.Height)) $script:BtnRadius
    $old = $s.Region; $s.Region = New-Object Drawing.Region $path; if ($old) { $old.Dispose() }
    $path.Dispose()
}
$script:BtnPaint = { param($s,$e)
    try {
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'; $role = [string]$s.Name
        if ($role -eq 'navactive') {
            $bar = New-RoundedPath (New-Object Drawing.RectangleF(3, ($s.Height * 0.25), 3.5, ($s.Height * 0.5))) 1.75
            $br = New-Object Drawing.SolidBrush $script:T.SidebarAccent; $g.FillPath($br, $bar); $br.Dispose(); $bar.Dispose()
        } elseif ($role -ne 'primary' -and $role -ne 'danger' -and $role -ne 'change' -and $role -ne 'nav') {
            $p = New-RoundedPath (New-Object Drawing.RectangleF(0.5, 0.5, ($s.Width - 2), ($s.Height - 2))) $script:BtnRadius
            $pen = New-Object Drawing.Pen $script:T.Border; $g.DrawPath($pen, $p); $pen.Dispose(); $p.Dispose()
        }
    } catch { }
}
function Set-ButtonRole($b,[string]$Role) {
    $b.Name = $Role
    $b.FlatStyle = 'Flat'; $b.Cursor = [Windows.Forms.Cursors]::Hand
    if ($b.AccessibleDescription -ne 'rounded') {
        $b.AccessibleDescription = 'rounded'
        $b.Add_Resize($script:BtnResize); $b.Add_Paint($script:BtnPaint)
        if ($b.Width -ge 4) { & $script:BtnResize $b $null }
    }
    $b.FlatAppearance.BorderSize = 0
    $T = $script:T
    switch ($Role) {
        'primary' { $b.BackColor = $T.Accent; $b.ForeColor = $T.AccentInk; $b.FlatAppearance.MouseOverBackColor = [Windows.Forms.ControlPaint]::Light($T.Accent, 0.15); $b.FlatAppearance.MouseDownBackColor = [Windows.Forms.ControlPaint]::Dark($T.Accent, 0.1); $b.Font = New-Object Drawing.Font('Segoe UI Semibold', 10) }
        'danger'  { $b.BackColor = $T.Bad; $b.ForeColor = (RGB 255 255 255); $b.FlatAppearance.MouseOverBackColor = [Windows.Forms.ControlPaint]::Light($T.Bad, 0.15); $b.FlatAppearance.MouseDownBackColor = [Windows.Forms.ControlPaint]::Dark($T.Bad, 0.1) }
        'change'  { $b.BackColor = $T.Warn; $b.ForeColor = (RGB 255 255 255); $b.FlatAppearance.MouseOverBackColor = [Windows.Forms.ControlPaint]::Light($T.Warn, 0.15); $b.FlatAppearance.MouseDownBackColor = [Windows.Forms.ControlPaint]::Dark($T.Warn, 0.1); $b.Font = New-Object Drawing.Font('Segoe UI Semibold', 10) }
        'nav'     { $b.BackColor = $T.Sidebar; $b.ForeColor = $T.SidebarInk; $b.FlatAppearance.MouseOverBackColor = $T.SidebarActive; $b.FlatAppearance.MouseDownBackColor = $T.SidebarActive }
        'navactive' { $b.BackColor = $T.SidebarActive; $b.ForeColor = (RGB 255 255 255); $b.FlatAppearance.MouseOverBackColor = $T.SidebarActive; $b.FlatAppearance.MouseDownBackColor = $T.SidebarActive }
        'tile'    { $b.BackColor = $T.Surface; $b.ForeColor = $T.Ink; $b.FlatAppearance.MouseOverBackColor = $T.AccentSoft; $b.FlatAppearance.MouseDownBackColor = $T.AccentSoft; $b.Font = New-Object Drawing.Font('Segoe UI Semibold', 10.5) }
        default   { $b.BackColor = $T.Surface; $b.ForeColor = $T.Ink; $b.FlatAppearance.MouseOverBackColor = $T.AccentSoft; $b.FlatAppearance.MouseDownBackColor = $T.AccentSoft }
    }
    $b.Invalidate()
}
# Grid header: flat caption in small muted caps, a hairline underneath and a
# sort arrow. Painted by hand so it matches the card look in both themes.
function Paint-GridHeader($Grid,$e) {
    if ($e.RowIndex -ne -1 -or $e.ColumnIndex -lt 0) { return }
    $e.Handled = $true
    $g = $e.Graphics; $r = $e.CellBounds
    $bg = New-Object Drawing.SolidBrush $script:T.Surface2; $g.FillRectangle($bg, $r); $bg.Dispose()
    $pen = New-Object Drawing.Pen $script:T.Border; $g.DrawLine($pen, $r.X, ($r.Bottom - 1), $r.Right, ($r.Bottom - 1)); $pen.Dispose()
    $col = $Grid.Columns[$e.ColumnIndex]
    $f = New-Object Drawing.Font('Segoe UI Semibold', 8.5); $br = New-Object Drawing.SolidBrush $script:T.Muted
    $sf = New-Object Drawing.StringFormat; $sf.LineAlignment = 'Center'; $sf.Trimming = 'EllipsisCharacter'; $sf.FormatFlags = 'NoWrap'
    $textRect = New-Object Drawing.RectangleF(($r.X + 12), $r.Y, [Math]::Max(1, ($r.Width - 32)), $r.Height)
    $g.TextRenderingHint = 'ClearTypeGridFit'
    $g.DrawString(([string]$e.Value).ToUpperInvariant(), $f, $br, $textRect, $sf)
    if ($Grid.SortedColumn -and $Grid.SortedColumn.Index -eq $e.ColumnIndex) {
        $cx = $r.Right - 14; $cy = $r.Y + $r.Height / 2
        $pts = if ($Grid.SortOrder -eq 'Ascending') {
            [Drawing.PointF[]]@((New-Object Drawing.PointF(($cx - 4), ($cy + 2))), (New-Object Drawing.PointF(($cx + 4), ($cy + 2))), (New-Object Drawing.PointF($cx, ($cy - 3))))
        } else {
            [Drawing.PointF[]]@((New-Object Drawing.PointF(($cx - 4), ($cy - 2))), (New-Object Drawing.PointF(($cx + 4), ($cy - 2))), (New-Object Drawing.PointF($cx, ($cy + 3))))
        }
        $g.SmoothingMode = 'AntiAlias'; $ab = New-Object Drawing.SolidBrush $script:T.Accent; $g.FillPolygon($ab, $pts); $ab.Dispose()
    }
    $f.Dispose(); $br.Dispose(); $sf.Dispose()
}
# Themed replacement for MessageBox. $Confirm: Yes/No question (default No,
# Esc = No, returns $true for Yes); otherwise an OK notice (returns $true).
function Show-Message([string]$Text,[string]$Title='PC Control Center',[string]$Kind='info',[bool]$Confirm=$false) {
    $T = $script:T
    $d = New-Object Windows.Forms.Form
    $d.Text = $Title; $d.FormBorderStyle = 'FixedDialog'; $d.MaximizeBox = $false; $d.MinimizeBox = $false; $d.ShowInTaskbar = $false
    $d.StartPosition = 'CenterParent'; $d.Font = New-Object Drawing.Font('Segoe UI', 10); $d.AutoScaleMode = 'Dpi'
    $textW = 360
    $measured = [Windows.Forms.TextRenderer]::MeasureText($Text, $d.Font, (New-Object Drawing.Size($textW, 0)), [Windows.Forms.TextFormatFlags]'WordBreak')
    $bodyH = [Math]::Min(340, [Math]::Max(48, $measured.Height + 4))
    $body = New-Object Windows.Forms.Panel; $body.Name = 'surface'; $body.Dock = 'Top'; $body.Height = $bodyH + 52; $body.Padding = New-Object Windows.Forms.Padding(0)
    $glyph = switch ($Kind) { 'warn' { 0xE7BA } 'bad' { 0xE783 } default { 0xE946 } }
    $col = switch ($Kind) { 'warn' { $T.Warn } 'bad' { $T.Bad } default { $T.Accent } }
    $pic = New-Object Windows.Forms.PictureBox; $pic.Location = New-Object Drawing.Point(26, 26); $pic.Size = New-Object Drawing.Size(48, 48); $pic.Image = New-BadgeBitmap $glyph $col 48 $true
    $scroll = New-Object Windows.Forms.Panel; $scroll.Name = 'surface'; $scroll.AutoScroll = $true; $scroll.Location = New-Object Drawing.Point(94, 26); $scroll.Size = New-Object Drawing.Size(($textW + 20), $bodyH)
    $lbl = New-Object Windows.Forms.Label; $lbl.AutoSize = $true; $lbl.MaximumSize = New-Object Drawing.Size($textW, 0); $lbl.Text = $Text; $lbl.Location = New-Object Drawing.Point(0, 0)
    $scroll.Controls.Add($lbl); $body.Controls.Add($pic); $body.Controls.Add($scroll)
    $bar = New-Object Windows.Forms.FlowLayoutPanel; $bar.Dock = 'Fill'; $bar.FlowDirection = 'RightToLeft'; $bar.Padding = New-Object Windows.Forms.Padding(16, 14, 16, 0)
    $mk = {
        param([string]$Txt,[string]$Role,$Result)
        $b = New-Object Windows.Forms.Button; $b.Text = $Txt; $b.Size = New-Object Drawing.Size(110, 36); $b.Margin = New-Object Windows.Forms.Padding(8, 0, 0, 0)
        $b.DialogResult = $Result; $b.Name = $Role; $b
    }
    if ($Confirm) {
        $no = & $mk 'No' 'primary' 'No'; $yes = & $mk 'Yes' 'secondary' 'Yes'
        $bar.Controls.Add($no); $bar.Controls.Add($yes); $d.CancelButton = $no; $d.AcceptButton = $no
        $no.Tag = 'default'; $d.Add_Shown({ param($s,$e) foreach ($c in $s.Controls) { foreach ($b in $c.Controls) { if ($b.Tag -eq 'default') { [void]$b.Focus() } } } })
    } else {
        $ok = & $mk 'OK' 'primary' 'OK'; $bar.Controls.Add($ok); $d.AcceptButton = $ok; $d.CancelButton = $ok
    }
    $d.Controls.Add($bar); $d.Controls.Add($body)
    $d.ClientSize = New-Object Drawing.Size(($textW + 94 + 46), ($body.Height + 66))
    Apply-Theme $d; Set-TitleBarTheme $d
    try {
        $owner = [Windows.Forms.Form]::ActiveForm
        $res = if ($owner) { $d.ShowDialog($owner) } else { $d.ShowDialog() }
        return ($res -eq [Windows.Forms.DialogResult]::Yes -or $res -eq [Windows.Forms.DialogResult]::OK)
    } finally { $d.Dispose() }
}

# Subtle row highlight under the mouse (selection colour still wins).
function Add-GridHover($g) {
    $g.Add_CellMouseEnter({ param($s,$e) if ($e.RowIndex -ge 0 -and $e.RowIndex -lt $s.Rows.Count) { $s.Rows[$e.RowIndex].DefaultCellStyle.BackColor = $(if ($script:ThemeName -eq 'Dark') { $script:T.Surface2 } else { $script:T.Bg }) } })
    $g.Add_CellMouseLeave({ param($s,$e) if ($e.RowIndex -ge 0 -and $e.RowIndex -lt $s.Rows.Count) { $s.Rows[$e.RowIndex].DefaultCellStyle.BackColor = [Drawing.Color]::Empty } })
}
function Set-GridTheme($g) {
    $T = $script:T
    $g.EnableHeadersVisualStyles = $false
    $g.BackgroundColor = $T.Surface; $g.GridColor = $T.Border; $g.BorderStyle = 'None'
    $g.CellBorderStyle = 'SingleHorizontal'; $g.ColumnHeadersBorderStyle = 'None'
    $g.ColumnHeadersHeightSizeMode = 'DisableResizing'; $g.ColumnHeadersHeight = 40; $g.RowTemplate.Height = 36
    foreach ($row in $g.Rows) { if ($row.Height -ne 36) { $row.Height = 36 } }
    $h = $g.ColumnHeadersDefaultCellStyle; $h.BackColor = $T.Surface2; $h.ForeColor = $T.Muted; $h.Font = New-Object Drawing.Font('Segoe UI Semibold', 8.5); $h.SelectionBackColor = $T.Surface2; $h.SelectionForeColor = $T.Muted; $h.Padding = New-Object Windows.Forms.Padding(6,0,6,0)
    $c = $g.DefaultCellStyle; $c.BackColor = $T.Surface; $c.ForeColor = $T.Ink; $c.SelectionBackColor = $T.AccentSoft; $c.SelectionForeColor = $T.Ink; $c.Padding = New-Object Windows.Forms.Padding(6,0,6,0)
    $g.AlternatingRowsDefaultCellStyle.BackColor = $T.Surface
    foreach ($row in $g.Rows) { if ($row.DefaultCellStyle.BackColor -ne [Drawing.Color]::Empty -and $row.DefaultCellStyle.BackColor -ne $T.Surface) { $row.DefaultCellStyle.BackColor = [Drawing.Color]::Empty } }
    foreach ($row in $g.Rows) { foreach ($cell in $row.Cells) { if ($cell.Style.ForeColor -eq $script:LastInk) { $cell.Style.ForeColor = $T.Ink } } }
}
$script:LastInk = $script:T.Ink
function Apply-Theme($Control) {
    $T = $script:T
    # Frames carry whether the control sits on a card (surface) or the page.
    $stack = New-Object 'System.Collections.Generic.Stack[object]'; $stack.Push(@{ C = $Control; OnSurface = $false })
    while ($stack.Count) {
        $frame = $stack.Pop(); $c = $frame.C; $onSurface = $frame.OnSurface
        $name = [string]$c.Name
        if ($name -eq 'card' -or $name -eq 'surface') { $onSurface = $true }
        if ($c -is [Windows.Forms.Form]) { $c.BackColor = $T.Bg; $c.ForeColor = $T.Ink }
        elseif ($c -is [Windows.Forms.DataGridView]) { Set-GridTheme $c }
        elseif ($c -is [Windows.Forms.Button]) { Set-ButtonRole $c $(if ($name) { $name } else { 'secondary' }) }
        elseif ($c -is [Windows.Forms.TextBox] -or $c -is [Windows.Forms.RichTextBox] -or $c -is [Windows.Forms.ListBox]) { $c.BackColor = $T.Surface; $c.ForeColor = $T.Ink; if ($c -is [Windows.Forms.TextBox] -and -not $c.Multiline) { $c.BorderStyle = 'FixedSingle' } }
        elseif ($c -is [Windows.Forms.ComboBox]) { $c.FlatStyle = 'Flat'; $c.BackColor = $T.Surface; $c.ForeColor = $T.Ink; $c.Invalidate() }
        elseif ($c -is [Windows.Forms.CheckBox] -or $c -is [Windows.Forms.RadioButton]) { $c.ForeColor = $T.Ink; $c.BackColor = [Drawing.Color]::Transparent }
        elseif ($c -is [Windows.Forms.Label]) {
            $c.BackColor = [Drawing.Color]::Transparent
            switch -Regex ($name) {
                '^muted$' { if ($c.Tag -is [string] -and $c.Tag) { } else { $c.ForeColor = $T.Muted } }
                '^sidesection$' { $c.ForeColor = $T.SidebarMuted }
                '^side' { $c.ForeColor = $T.SidebarInk }
                '^sidetitle$' { $c.ForeColor = (RGB 255 255 255) }
                default { $c.ForeColor = $T.Ink }
            }
            if ($name -eq 'muted' -and $c.Tag -is [string]) { $c.ForeColor = switch ($c.Tag) { 'good' { $T.Good } 'warn' { $T.Warn } 'bad' { $T.Bad } default { $T.Muted } } }
        }
        elseif ($c -is [Windows.Forms.PictureBox] -and $name -eq 'kpiicon') { $old = $c.Image; $c.Image = New-BadgeBitmap ([int]$c.Tag) $T.Accent 40; if ($old) { $old.Dispose() } }
        elseif ($c -is [Windows.Forms.TabPage]) { $c.BackColor = $T.Bg; $c.ForeColor = $T.Ink }
        elseif ($c -is [Windows.Forms.Panel] -or $c -is [Windows.Forms.SplitContainer] -or $c -is [Windows.Forms.TableLayoutPanel] -or $c -is [Windows.Forms.FlowLayoutPanel]) {
            if ($name -like 'side*') { $c.BackColor = $T.Sidebar }
            elseif ($onSurface -or $name -eq 'chart' -or $name -eq 'cardbody') { $c.BackColor = $T.Surface }
            else { $c.BackColor = $T.Bg }
            if ($name -eq 'card') { $c.Invalidate() }
            if ($name -eq 'chart') { $c.Invalidate() }
            if ($c -is [Windows.Forms.SplitContainer]) { $c.BackColor = $T.Border; $c.Panel1.BackColor = $T.Bg; $c.Panel2.BackColor = $T.Surface }
        }
        foreach ($child in $c.Controls) { $stack.Push(@{ C = $child; OnSurface = $onSurface }) }
    }
    # Labels inside cards sit on the card surface.
    $script:LastInk = $T.Ink
    Install-UiScroll $Control
}

# Give every vertically scrolling surface (grids, AutoScroll panels, multiline
# text boxes) a themed scrollbar. Idempotent; bars are overlays, so layout is
# untouched. Flow/table parents are skipped because an extra child would join
# their layout.
$script:ScrollBars = New-Object 'System.Collections.Generic.HashSet[int]'
function Install-UiScroll($Root) {
    $stack = New-Object 'System.Collections.Generic.Stack[object]'; $stack.Push($Root)
    while ($stack.Count) {
        $c = $stack.Pop()
        foreach ($child in $c.Controls) { if ($child -isnot [PCC.UiScrollBar]) { $stack.Push($child) } }
        if ($c -is [Windows.Forms.Form] -or $c -is [Windows.Forms.TabPage] -or $c -is [Windows.Forms.SplitContainer] -or $c -is [Windows.Forms.TabControl]) { continue }
        $wants = ($c -is [Windows.Forms.DataGridView]) -or
            (($c -is [Windows.Forms.ScrollableControl]) -and $c.AutoScroll -and $c -isnot [Windows.Forms.RichTextBox]) -or
            (($c -is [Windows.Forms.TextBoxBase]) -and $c.Multiline -and ([string]$c.ScrollBars -in @('Vertical','Both')))
        if (-not $wants) { continue }
        $p = $c.Parent
        if ($null -eq $p -or $p -is [Windows.Forms.FlowLayoutPanel] -or $p -is [Windows.Forms.TableLayoutPanel]) { continue }
        if (-not $script:ScrollBars.Add([Runtime.CompilerServices.RuntimeHelpers]::GetHashCode($c))) { continue }
        $bar = New-Object PCC.UiScrollBar $c
        $p.Controls.Add($bar); $bar.BringToFront()
    }
}
