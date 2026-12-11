#requires -Version 5.1
[CmdletBinding()]
param(
    [switch]$SelfTest
)

# ============================================================================
#  Halo  —  premium launcher for the Asus ZenBook 14
#  Hotkey: Alt + Space  |  Esc / click-away to dismiss  |  tray icon to quit
#  Features: app search, recommendations, math, LIVE currency, web providers.
# ============================================================================

$ErrorActionPreference = 'Stop'
$script:AppName   = 'Halo'
$script:AppFolder = Split-Path -Parent $MyInvocation.MyCommand.Path
$script:UsageFile = Join-Path $script:AppFolder 'usage.json'
$script:PinFile   = Join-Path $script:AppFolder 'pins.json'
$script:ConfigFile = Join-Path $script:AppFolder 'config.json'
$script:ClipHistory = @()   # in-memory clipboard history (this session only)

# ---- Settings (config.json) ------------------------------------------------
$script:DefaultConfig = [ordered]@{
    Placeholder      = 'Search Halo'
    EnableApps       = $true
    EnableFiles      = $true
    EnableSettings   = $true
    EnableContacts   = $true
    EnableWeb        = $true
    EnableCalculator = $true
    EnableFinance    = $true   # currency / crypto / stocks
    EnableWeather    = $true
    EnableTranslate  = $true
    EnableDictionary = $true
    EnableClipboard  = $true
    MaxFiles         = 6
    TranslateTo      = 'en'
    Theme            = 'auto'  # auto (follows Windows) | light | dark
    EnableNotes      = $true
    ShowPreview      = $false   # Tab toggles the preview panel next to the results
    NotesFolder      = ''      # empty = Documents\Halo Notes
    NotesWindow      = ''      # remembered position/size of the notes window
}
function Load-Config {
    $cfg = @{}
    foreach ($k in $script:DefaultConfig.Keys) { $cfg[$k] = $script:DefaultConfig[$k] }
    if (Test-Path $script:ConfigFile) {
        try {
            $j = Get-Content $script:ConfigFile -Raw | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) { if ($cfg.ContainsKey($p.Name)) { $cfg[$p.Name] = $p.Value } }
        } catch {}
    }
    return $cfg
}
function Save-Config {
    try { [System.IO.File]::WriteAllText($script:ConfigFile, ($script:Config | ConvertTo-Json), [System.Text.UTF8Encoding]::new($false)) } catch {}
}
$script:Config = Load-Config

# Log any unhandled terminating error so the app never dies silently.
trap {
    try { "$(Get-Date -Format o)`n$($_ | Out-String)`n$($_.ScriptStackTrace)`n" | Add-Content -Path (Join-Path $script:AppFolder 'crash.log') } catch {}
    if ($SelfTest) { break }   # the self-test must fail loudly, never limp on
    continue
}

# ---- Assemblies ------------------------------------------------------------
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms

# ---- Native interop (hotkey, foreground, acrylic blur) ---------------------
if (-not ('SpotNative' -as [type])) {
Add-Type -Namespace '' -Name 'SpotNative' -MemberDefinition @'
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    public static extern bool RegisterHotKey(System.IntPtr hWnd, int id, uint fsModifiers, uint vk);

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    public static extern bool UnregisterHotKey(System.IntPtr hWnd, int id);

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    public static extern bool SetForegroundWindow(System.IntPtr hWnd);
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    public static extern System.IntPtr GetForegroundWindow();

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    public static extern bool AddClipboardFormatListener(System.IntPtr hwnd);
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    public static extern bool RemoveClipboardFormatListener(System.IntPtr hwnd);

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    public static extern int GetWindowLong(System.IntPtr hWnd, int nIndex);
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    public static extern int SetWindowLong(System.IntPtr hWnd, int nIndex, int dwNewLong);
    // Mark as a tool window so the always-present overlay never shows in Alt+Tab.
    public static void MakeToolWindow(System.IntPtr hwnd) {
        int ex = GetWindowLong(hwnd, -20);            // GWL_EXSTYLE
        SetWindowLong(hwnd, -20, ex | 0x80);          // WS_EX_TOOLWINDOW
    }

    public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    public static extern bool GetWindowRect(System.IntPtr hWnd, out RECT rect);

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    public static extern bool SetProcessDpiAwarenessContext(System.IntPtr value);
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    public static extern bool SetProcessDPIAware();
    // Make the process per-monitor DPI aware so WPF renders crisp on scaled (e.g. 150%) displays.
    public static void EnableDpiAwareness() {
        try { if (SetProcessDpiAwarenessContext(new System.IntPtr(-4))) return; } catch {}   // PER_MONITOR_AWARE_V2
        try { if (SetProcessDpiAwarenessContext(new System.IntPtr(-3))) return; } catch {}   // PER_MONITOR_AWARE
        try { SetProcessDPIAware(); } catch {}                                                // system DPI aware (fallback)
    }

    public struct AccentPolicy { public int AccentState; public int AccentFlags; public int GradientColor; public int AnimationId; }
    public struct WinCompAttrData { public int Attribute; public System.IntPtr Data; public int SizeOfData; }

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    public static extern int SetWindowCompositionAttribute(System.IntPtr hwnd, ref WinCompAttrData data);

    public static void EnableAcrylic(System.IntPtr hwnd, uint gradientColor) {
        AccentPolicy accent = new AccentPolicy();
        accent.AccentState = 4;          // ACCENT_ENABLE_ACRYLICBLURBEHIND
        accent.AccentFlags = 2;
        accent.GradientColor = unchecked((int)gradientColor);
        int size = System.Runtime.InteropServices.Marshal.SizeOf(accent);
        System.IntPtr ptr = System.Runtime.InteropServices.Marshal.AllocHGlobal(size);
        System.Runtime.InteropServices.Marshal.StructureToPtr(accent, ptr, false);
        WinCompAttrData data = new WinCompAttrData();
        data.Attribute = 19;             // WCA_ACCENT_POLICY
        data.SizeOfData = size;
        data.Data = ptr;
        SetWindowCompositionAttribute(hwnd, ref data);
        System.Runtime.InteropServices.Marshal.FreeHGlobal(ptr);
    }
'@
}

# Go DPI-aware BEFORE any window is created, so WPF renders at native resolution (sharp).
try { [SpotNative]::EnableDpiAwareness() } catch {}
$script:DpiScale = 1.0
try { $g0 = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero); $script:DpiScale = $g0.DpiX / 96.0; $g0.Dispose() } catch {}

# ---- Compiled helpers: result item, shell images, backdrop, search, launch, memory ----
# Everything hot (ranking, image loading, launching) runs here in compiled C#: it is
# far faster than PowerShell and never blocks the UI thread while animations run.
if (-not ('SpotItem' -as [type])) {
Add-Type -ReferencedAssemblies System.Drawing, PresentationCore, PresentationFramework, WindowsBase, System.Xaml -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Media.Imaging;
using WMedia = System.Windows.Media;

// Result row. Icon raises PropertyChanged so a sharper icon loaded in the
// background can replace the placeholder in place (WPF marshals it to the UI).
public class SpotItem : INotifyPropertyChanged {
    public event PropertyChangedEventHandler PropertyChanged;
    private WMedia.ImageSource icon;
    private string name, subtitle, target;
    private void On(string p) { PropertyChangedEventHandler h = PropertyChanged; if (h != null) h(this, new PropertyChangedEventArgs(p)); }
    public string Name { get { return name; } set { if (name != value) { name = value; On("Name"); } } }
    public string Subtitle { get { return subtitle; } set { if (subtitle != value) { subtitle = value; On("Subtitle"); } } }
    public string Target { get { return target; } set { target = value; } }   // path / url / value / AUMID
    public string Kind { get; set; }     // app | web | math | conv | info | file | contact
    public string Launch { get; set; }   // exe | appsfolder | uri | halo-settings
    public WMedia.ImageSource Icon {
        get { return icon; }
        set { icon = value; PropertyChangedEventHandler h = PropertyChanged; if (h != null) h(this, new PropertyChangedEventArgs("Icon")); }
    }
}

// Key / value row for the preview panel's metadata list.
public class MetaRow {
    public string Key { get; set; }
    public string Value { get; set; }
    public MetaRow(string k, string v) { Key = k; Value = v; }
}

// Real Explorer thumbnails and crisp icons via IShellItemImageFactory.
// Two long-lived STA worker threads (icons / thumbnails) instead of a thread per
// image, and a byte-capped LRU cache so memory stays bounded.
public static class HaloShell {
    [ComImport, Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IShellItemImageFactory {
        [PreserveSig] int GetImage(NSIZE size, int flags, out IntPtr phbm);
    }
    [StructLayout(LayoutKind.Sequential)] private struct NSIZE { public int cx; public int cy; }
    [StructLayout(LayoutKind.Sequential)] private struct BITMAP {
        public int bmType; public int bmWidth; public int bmHeight; public int bmWidthBytes;
        public short bmPlanes; public short bmBitsPixel; public IntPtr bmBits;
    }
    [StructLayout(LayoutKind.Sequential)] private struct BITMAPINFOHEADER {
        public int biSize; public int biWidth; public int biHeight; public short biPlanes; public short biBitCount;
        public int biCompression; public int biSizeImage; public int biXPelsPerMeter; public int biYPelsPerMeter;
        public int biClrUsed; public int biClrImportant;
    }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
    private static extern void SHCreateItemFromParsingName(string pszPath, IntPtr pbc,
        [MarshalAs(UnmanagedType.LPStruct)] Guid riid,
        [MarshalAs(UnmanagedType.Interface, IidParameterIndex = 2)] out IShellItemImageFactory ppv);
    [DllImport("gdi32.dll")] private static extern bool DeleteObject(IntPtr h);
    [DllImport("gdi32.dll")] private static extern int GetObject(IntPtr h, int c, ref BITMAP bm);
    [DllImport("gdi32.dll")] private static extern int GetDIBits(IntPtr hdc, IntPtr hbm, uint start, uint lines, [Out] byte[] bits, ref BITMAPINFOHEADER bi, uint usage);
    [DllImport("user32.dll")] private static extern IntPtr GetDC(IntPtr h);
    [DllImport("user32.dll")] private static extern int ReleaseDC(IntPtr h, IntPtr dc);

    public const int ICONONLY = 4;
    public const int THUMBNAILONLY = 8;

    private class Job {
        public string Key, Name; public int Size, Flags;
        public List<SpotItem> Targets = new List<SpotItem>();
        public ManualResetEvent Done = new ManualResetEvent(false);
        public LinkedListNode<Job> Node; public Worker Owner;
    }
    private class Worker {
        public readonly LinkedList<Job> Queue = new LinkedList<Job>();
        public Thread Thread;
    }

    private static readonly object gate = new object();
    private static readonly Dictionary<string, LinkedListNode<KeyValuePair<string, BitmapSource>>> cache =
        new Dictionary<string, LinkedListNode<KeyValuePair<string, BitmapSource>>>();
    private static readonly LinkedList<KeyValuePair<string, BitmapSource>> lru = new LinkedList<KeyValuePair<string, BitmapSource>>();
    private static readonly Dictionary<string, Job> pending = new Dictionary<string, Job>();
    private static long cacheBytes = 0;
    public static long MaxCacheBytes = 24L * 1024 * 1024;
    private static Worker iconWorker, thumbWorker;

    public static string Key(string name, int size, int flags) { return name + "|" + size + "|" + flags; }
    public static long CacheBytes { get { lock (gate) { return cacheBytes; } } }
    public static int CacheCount { get { lock (gate) { return cache.Count; } } }

    public static bool IsReady(string key) { lock (gate) { return cache.ContainsKey(key); } }
    public static BitmapSource Get(string key) {
        lock (gate) {
            LinkedListNode<KeyValuePair<string, BitmapSource>> n;
            if (!cache.TryGetValue(key, out n)) return null;
            lru.Remove(n); lru.AddFirst(n);                     // mark as recently used
            return n.Value.Value;
        }
    }

    private static long SizeOf(BitmapSource b) { return b == null ? 64 : (long)b.PixelWidth * b.PixelHeight * 4; }
    private static void Put(string key, BitmapSource b) {   // caller holds gate
        LinkedListNode<KeyValuePair<string, BitmapSource>> old;
        if (cache.TryGetValue(key, out old)) { cacheBytes -= SizeOf(old.Value.Value); lru.Remove(old); cache.Remove(key); }
        LinkedListNode<KeyValuePair<string, BitmapSource>> n = lru.AddFirst(new KeyValuePair<string, BitmapSource>(key, b));
        cache[key] = n; cacheBytes += SizeOf(b);
        while (cacheBytes > MaxCacheBytes && lru.Count > 1) {
            LinkedListNode<KeyValuePair<string, BitmapSource>> last = lru.Last;
            lru.RemoveLast(); cache.Remove(last.Value.Key); cacheBytes -= SizeOf(last.Value.Value);
        }
    }
    // Drop big thumbnails (keep the small icons) — used when Halo goes idle.
    public static void TrimLarge() {
        lock (gate) {
            List<string> drop = new List<string>();
            foreach (KeyValuePair<string, BitmapSource> kv in lru) if (SizeOf(kv.Value) > 128 * 1024) drop.Add(kv.Key);
            foreach (string k in drop) { LinkedListNode<KeyValuePair<string, BitmapSource>> n = cache[k]; cacheBytes -= SizeOf(n.Value.Value); lru.Remove(n); cache.Remove(k); }
        }
    }

    private static Worker EnsureWorker(bool thumb) {
        Worker w = thumb ? thumbWorker : iconWorker;
        if (w != null) return w;
        w = new Worker();
        Worker captured = w;
        w.Thread = new Thread(delegate () { Loop(captured); });
        w.Thread.IsBackground = true;
        w.Thread.Name = thumb ? "Halo thumbnails" : "Halo icons";
        w.Thread.SetApartmentState(ApartmentState.STA);
        w.Thread.Start();
        if (thumb) thumbWorker = w; else iconWorker = w;
        return w;
    }
    private static void Loop(Worker w) {
        while (true) {
            Job j;
            lock (gate) {
                while (w.Queue.Count == 0) Monitor.Wait(gate);
                j = w.Queue.First.Value; w.Queue.RemoveFirst();
            }
            BitmapSource b = null;
            try { b = Load(j.Name, j.Size, j.Flags); } catch { b = null; }
            SpotItem[] targets;
            lock (gate) { Put(j.Key, b); pending.Remove(j.Key); targets = j.Targets.ToArray(); }
            if (b != null) foreach (SpotItem t in targets) { try { t.Icon = b; } catch { } }
            j.Done.Set();
        }
    }
    private static Job Enqueue(string name, int size, int flags, bool urgent, SpotItem target) {
        string key = Key(name, size, flags);
        lock (gate) {
            Job j;
            if (pending.TryGetValue(key, out j)) {
                if (target != null) j.Targets.Add(target);
                if (urgent && j.Node != null && j.Node.List != null && j.Owner != null) {   // already queued: jump the queue
                    j.Owner.Queue.Remove(j.Node); j.Owner.Queue.AddFirst(j.Node);
                }
                return j;
            }
            j = new Job(); j.Key = key; j.Name = name; j.Size = size; j.Flags = flags;
            if (target != null) j.Targets.Add(target);
            pending[key] = j;
            Worker w = EnsureWorker((flags & ICONONLY) == 0);
            j.Owner = w;
            j.Node = urgent ? w.Queue.AddFirst(j) : w.Queue.AddLast(j);
            Monitor.PulseAll(gate);
            return j;
        }
    }

    // Load (once) and wait up to waitMs so cached / quick images appear in the same frame.
    public static bool Request(string name, int size, int flags, int waitMs) {
        if (IsReady(Key(name, size, flags))) return true;
        Job j = Enqueue(name, size, flags, waitMs > 0, null);
        if (waitMs > 0) j.Done.WaitOne(waitMs);
        return IsReady(j.Key);
    }
    // Background-load an icon and put it into item.Icon when it arrives.
    public static void IconInto(SpotItem item, string name, int size) {
        if (item == null || string.IsNullOrEmpty(name)) return;
        BitmapSource b = Get(Key(name, size, ICONONLY));
        if (b != null) { item.Icon = b; return; }
        if (IsReady(Key(name, size, ICONONLY))) return;     // known to have no image
        Enqueue(name, size, ICONONLY, false, item);
    }
    public static void Prefetch(string name, int size) {
        if (string.IsNullOrEmpty(name) || IsReady(Key(name, size, ICONONLY))) return;
        Enqueue(name, size, ICONONLY, false, null);
    }

    private static BitmapSource Load(string name, int size, int flags) {
        IShellItemImageFactory f = null;
        IntPtr hbm = IntPtr.Zero;
        try {
            SHCreateItemFromParsingName(name, IntPtr.Zero, typeof(IShellItemImageFactory).GUID, out f);
            NSIZE sz; sz.cx = size; sz.cy = size;
            if (f.GetImage(sz, flags, out hbm) != 0 || hbm == IntPtr.Zero) return null;
            return FromHBitmap(hbm);
        } finally {
            if (hbm != IntPtr.Zero) DeleteObject(hbm);
            if (f != null) Marshal.ReleaseComObject(f);
        }
    }
    private static BitmapSource FromHBitmap(IntPtr hbm) {
        BITMAP bm = new BITMAP();
        if (GetObject(hbm, Marshal.SizeOf(typeof(BITMAP)), ref bm) == 0) return null;
        int w = bm.bmWidth, h = Math.Abs(bm.bmHeight);
        if (w <= 0 || h <= 0) return null;
        BITMAPINFOHEADER bi = new BITMAPINFOHEADER();
        bi.biSize = Marshal.SizeOf(typeof(BITMAPINFOHEADER));
        bi.biWidth = w; bi.biHeight = -h; bi.biPlanes = 1; bi.biBitCount = 32; bi.biCompression = 0;
        byte[] px = new byte[w * h * 4];
        IntPtr dc = GetDC(IntPtr.Zero);
        try { if (GetDIBits(dc, hbm, 0, (uint)h, px, ref bi, 0) == 0) return null; }
        finally { ReleaseDC(IntPtr.Zero, dc); }
        // Alpha may be absent (opaque thumbnail), premultiplied, or "straight" — some icons
        // come back straight, and treating those as premultiplied gives bright fringes on edges.
        bool hasAlpha = false, straight = false;
        for (int i = 3; i < px.Length; i += 4) {
            byte a = px[i];
            if (a != 0) hasAlpha = true;
            if (!straight && a < 255 && (px[i - 1] > a || px[i - 2] > a || px[i - 3] > a)) straight = true;
        }
        WMedia.PixelFormat fmt = !hasAlpha ? WMedia.PixelFormats.Bgr32
                               : (straight ? WMedia.PixelFormats.Bgra32 : WMedia.PixelFormats.Pbgra32);
        BitmapSource src = BitmapSource.Create(w, h, 96, 96, fmt, null, px, w * 4);
        src.Freeze();
        return src;
    }
}

// Snapshot of the screen behind the card, blurred (down- then up-sample) and
// colour-adjusted (saturation boost + brightness pull) => macOS-style vibrancy.
public static class HaloBackdrop {
    private static Thread worker;
    private static BitmapSource result;
    // Capture on a background thread so it overlaps with preparing the results.
    public static void BeginCapture(int x, int y, int w, int h, int down, float sat, float scale, float offset) {
        result = null;
        worker = new Thread(delegate () {
            try { result = Capture(x, y, w, h, down, sat, scale, offset); } catch { result = null; }
        });
        worker.IsBackground = true;
        worker.Start();
    }
    public static BitmapSource EndCapture(int timeoutMs) {
        Thread t = worker;
        worker = null;
        if (t == null || !t.Join(timeoutMs)) return null;
        return result;
    }
    public static BitmapSource Capture(int x, int y, int w, int h, int down, float sat, float scale, float offset) {
        if (w < 16 || h < 16) return null;
        using (Bitmap full = new Bitmap(w, h, PixelFormat.Format32bppRgb)) {
            using (Graphics g = Graphics.FromImage(full)) {
                g.CopyFromScreen(x, y, 0, 0, new Size(w, h), CopyPixelOperation.SourceCopy);
            }
            int sw = Math.Max(2, w / down), sh = Math.Max(2, h / down);
            using (Bitmap small = new Bitmap(sw, sh, PixelFormat.Format32bppRgb)) {
                using (Graphics g = Graphics.FromImage(small))
                using (ImageAttributes ia = new ImageAttributes()) {
                    ia.SetWrapMode(WrapMode.TileFlipXY);
                    ia.SetColorMatrix(Matrix(sat, scale, offset));
                    g.InterpolationMode = InterpolationMode.HighQualityBilinear;
                    g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                    g.DrawImage(full, new Rectangle(0, 0, sw, sh), 0, 0, w, h, GraphicsUnit.Pixel, ia);
                }
                int mw = Math.Max(2, w / 3), mh = Math.Max(2, h / 3);
                using (Bitmap mid = new Bitmap(mw, mh, PixelFormat.Format32bppRgb)) {
                    using (Graphics g = Graphics.FromImage(mid))
                    using (ImageAttributes ia = new ImageAttributes()) {
                        ia.SetWrapMode(WrapMode.TileFlipXY);
                        g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                        g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                        g.DrawImage(small, new Rectangle(0, 0, mw, mh), 0, 0, sw, sh, GraphicsUnit.Pixel, ia);
                    }
                    return ToSource(mid);
                }
            }
        }
    }
    private static ColorMatrix Matrix(float s, float k, float o) {
        float lr = 0.3086f, lg = 0.6094f, lb = 0.0820f;
        float sr = (1 - s) * lr, sg = (1 - s) * lg, sb = (1 - s) * lb;
        return new ColorMatrix(new float[][] {
            new float[] { (sr + s) * k, sr * k, sr * k, 0, 0 },
            new float[] { sg * k, (sg + s) * k, sg * k, 0, 0 },
            new float[] { sb * k, sb * k, (sb + s) * k, 0, 0 },
            new float[] { 0, 0, 0, 1, 0 },
            new float[] { o, o, o, 0, 1 } });
    }
    private static BitmapSource ToSource(Bitmap bmp) {
        BitmapData d = bmp.LockBits(new Rectangle(0, 0, bmp.Width, bmp.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppRgb);
        try {
            BitmapSource src = BitmapSource.Create(bmp.Width, bmp.Height, 96, 96, WMedia.PixelFormats.Bgr32, null,
                d.Scan0, d.Stride * bmp.Height, d.Stride);
            src.Freeze();
            return src;
        } finally { bmp.UnlockBits(d); }
    }
}

// Damped-spring easing (the "liquid" motion): fast start, a soft overshoot, settles exactly.
// Damping 1 = no overshoot; lower = more bounce. Stiffness ~ how many wobbles fit in the duration.
public class SpringEase : System.Windows.Media.Animation.EasingFunctionBase {
    public static readonly System.Windows.DependencyProperty DampingProperty =
        System.Windows.DependencyProperty.Register("Damping", typeof(double), typeof(SpringEase), new System.Windows.PropertyMetadata(0.72));
    public static readonly System.Windows.DependencyProperty StiffnessProperty =
        System.Windows.DependencyProperty.Register("Stiffness", typeof(double), typeof(SpringEase), new System.Windows.PropertyMetadata(11.0));
    public double Damping { get { return (double)GetValue(DampingProperty); } set { SetValue(DampingProperty, value); } }
    public double Stiffness { get { return (double)GetValue(StiffnessProperty); } set { SetValue(StiffnessProperty, value); } }
    public SpringEase() { EasingMode = System.Windows.Media.Animation.EasingMode.EaseIn; }   // EaseInCore is used as-is
    private double Raw(double t) {
        double z = Math.Min(Damping, 0.9999), w = Stiffness, wd = w * Math.Sqrt(1 - z * z);
        return 1 - Math.Exp(-z * w * t) * (Math.Cos(wd * t) + (z * w / wd) * Math.Sin(wd * t));
    }
    protected override double EaseInCore(double t) { return Raw(t) + (1 - Raw(1)) * t; }   // land exactly on 1
    protected override System.Windows.Freezable CreateInstanceCore() { return new SpringEase(); }
}

// Fuzzy / abbreviation ranking over the app index (same rules as before, ~100x faster).
// Score: 0 prefix, 1 word start, 2 substring, 3 initials or 1 typo, 4 subsequence, -1 pinned.
public static class HaloSearch {
    private static string[] names = new string[0];
    private static string[] inis = new string[0];
    private static string[] display = new string[0];

    public static void SetIndex(string[] namesLower, string[] initials, string[] displayNames) {
        names = namesLower; inis = initials; display = displayNames;
    }
    public static int Count { get { return names.Length; } }

    private static bool IsSubsequence(string needle, string hay) {
        int i = 0;
        for (int k = 0; k < hay.Length && i < needle.Length; k++) if (hay[k] == needle[i]) i++;
        return i == needle.Length;
    }
    private static int Lev(string a, string b) {
        int la = a.Length, lb = b.Length;
        if (la == 0) return lb; if (lb == 0) return la;
        int[] prev = new int[lb + 1], cur = new int[lb + 1];
        for (int j = 0; j <= lb; j++) prev[j] = j;
        for (int i = 1; i <= la; i++) {
            cur[0] = i;
            for (int j = 1; j <= lb; j++) {
                int cost = a[i - 1] == b[j - 1] ? 0 : 1;
                cur[j] = Math.Min(Math.Min(cur[j - 1] + 1, prev[j] + 1), prev[j - 1] + cost);
            }
            int[] t = prev; prev = cur; cur = t;
        }
        return prev[lb];
    }
    public static int Score(string nl, string ini, string ql) {
        int idx = nl.IndexOf(ql, StringComparison.Ordinal);
        if (idx == 0) return 0;
        if (idx > 0) return nl[idx - 1] == ' ' ? 1 : 2;
        if (!string.IsNullOrEmpty(ini) && ini.StartsWith(ql, StringComparison.Ordinal)) return 3;
        if (ql.Length >= 4 && Math.Abs(nl.Length - ql.Length) <= 1 && Lev(ql, nl) <= 1) return 3;
        if (ql.Length >= 2 && IsSubsequence(ql, nl)) return 4;
        return int.MaxValue;
    }
    // Returns flattened pairs [index, score, index, score, ...] of the best `max` matches.
    public static int[] Rank(string ql, string[] pinnedLower, int max) {
        HashSet<string> pins = new HashSet<string>(pinnedLower ?? new string[0], StringComparer.Ordinal);
        List<int[]> hits = new List<int[]>();
        for (int i = 0; i < names.Length; i++) {
            int s = Score(names[i], inis[i], ql);
            if (s == int.MaxValue) continue;
            if (pins.Contains(names[i])) s = -1;
            hits.Add(new int[] { i, s });
        }
        hits.Sort(delegate (int[] a, int[] b) {
            int c = a[1].CompareTo(b[1]); if (c != 0) return c;
            c = display[a[0]].Length.CompareTo(display[b[0]].Length); if (c != 0) return c;
            return string.Compare(display[a[0]], display[b[0]], StringComparison.CurrentCultureIgnoreCase);
        });
        int n = Math.Min(max, hits.Count);
        int[] r = new int[n * 2];
        for (int k = 0; k < n; k++) { r[2 * k] = hits[k][0]; r[2 * k + 1] = hits[k][1]; }
        return r;
    }
    public static bool AnyPrefix(string ql) {
        for (int i = 0; i < names.Length; i++) if (names[i].StartsWith(ql, StringComparison.Ordinal)) return true;
        return false;
    }
}

// Launch apps / files / URIs on a background STA thread so the closing animation
// never waits for process creation.
public static class HaloLauncher {
    public static void Start(string file, string args) {
        Thread t = new Thread(delegate () {
            try {
                ProcessStartInfo psi = new ProcessStartInfo(file);
                if (!string.IsNullOrEmpty(args)) psi.Arguments = args;
                psi.UseShellExecute = true;
                using (Process p = Process.Start(psi)) { }
            } catch (Exception e) {
                try { System.Windows.MessageBox.Show("Couldn't open: " + file + "\n" + e.Message, "Halo",
                        System.Windows.MessageBoxButton.OK, System.Windows.MessageBoxImage.Warning); } catch { }
            }
        });
        t.IsBackground = true;
        t.SetApartmentState(ApartmentState.STA);
        t.Start();
    }
}

// Give memory back when Halo sits idle.
public static class HaloMem {
    [DllImport("psapi.dll")] private static extern bool EmptyWorkingSet(IntPtr hProcess);
    public static void Compact(bool trimWorkingSet) {
        GCSettings.LargeObjectHeapCompactionMode = GCLargeObjectHeapCompactionMode.CompactOnce;
        GC.Collect(2, GCCollectionMode.Forced, true, true);
        GC.WaitForPendingFinalizers();
        GC.Collect(2, GCCollectionMode.Forced, true, true);
        if (trimWorkingSet) { using (Process p = Process.GetCurrentProcess()) EmptyWorkingSet(p.Handle); }
    }
}
'@
}

# ---- Single-instance guard (skip during self-test) -------------------------
if (-not $SelfTest) {
    $createdNew = $false
    $script:Mutex = New-Object System.Threading.Mutex($true, 'Global\Halo_ZenBook_Launcher', [ref]$createdNew)
    if (-not $createdNew) { return }   # another instance already owns the hotkey
}

# ---- Theme (light / dark, follows Windows unless config.json says otherwise) ----
$script:IsDark = $false
switch ([string]$script:Config.Theme) {
    'dark'  { $script:IsDark = $true }
    'light' { $script:IsDark = $false }
    default {
        try { $script:IsDark = ((Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -ErrorAction Stop).AppsUseLightTheme -eq 0) } catch {}
    }
}
# Backdrop blur follows Windows "Transparency effects" (Settings > Personalization > Colors).
$script:UseBackdrop = $true
try { $script:UseBackdrop = ((Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -ErrorAction Stop).EnableTransparency -ne 0) } catch {}

# Liquid-glass palette. With the backdrop on, the blurred + saturated snapshot of what is
# behind Halo shows through Tint (so wallpaper colours glow through, like Spotlight);
# CardTop/CardBottom are only the fallback when transparency effects are off.
$script:Theme = if ($script:IsDark) { @{
    CardTop='#F72E2E33'; CardBottom='#F7232328'; ShadowFill='#FF232328'
    Stroke='#99000000'; RimTop='#59FFFFFF'; RimMid='#14FFFFFF'; Sheen='#14FFFFFF'
    Tint='#A01C1C21'; BdSat='1.9'; BdScale='0.6'; BdOffset='0.0'
    Text='#FFF5F5F7'; Sub='#FFA1A1A8'; Placeholder='#FF8A8A92'; Glyph='#FFB4B4BC'; Caret='#FF0A84FF'
    Sep='#1FFFFFFF'; Hover='#10FFFFFF'; ShadowAmb='0.45'; ShadowKey='0.30'; BtnShadow='0.35'
    SelFill='#2EFFFFFF'; SelRim='#24FFFFFF'; KeyBg='#26FFFFFF'; KeyEdge='#26FFFFFF'; ScrollThumb='#40FFFFFF'
    ChipBg='#14FFFFFF'; ChipOn='#3DFFFFFF'; GhostBg='#2EFFFFFF'
    Accent1='#FF2C84FF'; Accent2='#FF0A68E6'; AccentRim='#4DFFFFFF'; MetaKey='#FF8A8A92'; ImgEdge='#26FFFFFF'
} } else { @{
    CardTop='#F2FBFBFD'; CardBottom='#F2F1F3F7'; ShadowFill='#FFF1F3F7'
    Stroke='#26000000'; RimTop='#FFFFFFFF'; RimMid='#66FFFFFF'; Sheen='#40FFFFFF'
    Tint='#7AF8F9FC'; BdSat='1.8'; BdScale='0.5'; BdOffset='0.5'
    Text='#FF1D1D1F'; Sub='#FF6E6E73'; Placeholder='#FF7C7C82'; Glyph='#FF4A4A50'; Caret='#FF0A84FF'
    Sep='#1A000000'; Hover='#0F000000'; ShadowAmb='0.22'; ShadowKey='0.14'; BtnShadow='0.18'
    SelFill='#1F2F5F9F'; SelRim='#59FFFFFF'; KeyBg='#D9FFFFFF'; KeyEdge='#1F000000'; ScrollThumb='#30000000'
    ChipBg='#73FFFFFF'; ChipOn='#FFFFFFFF'; GhostBg='#262F6FBF'
    Accent1='#FF3A8DFF'; Accent2='#FF0B6FF0'; AccentRim='#55FFFFFF'; MetaKey='#FF8E8E93'; ImgEdge='#1F000000'
} }
# Hairlines are exactly ONE device pixel at the current scaling — crisp edges everywhere.
$script:Hair = [Math]::Round(1.0 / $script:DpiScale, 4)
$script:Theme['Hair'] = $script:Hair.ToString([Globalization.CultureInfo]::InvariantCulture)
$script:Theme['Hair2'] = (2 * $script:Hair).ToString([Globalization.CultureInfo]::InvariantCulture)
$script:Theme['Hair4'] = (4 * $script:Hair).ToString([Globalization.CultureInfo]::InvariantCulture)

# Geometry (DIPs). Idle = glass capsule (BarW x BarH) + four round buttons on its right.
# Typing morphs the capsule into a card FullW wide that grows down with the results.
$script:BarW        = 624
$script:BarH        = 58
$script:FullW       = 900
$script:BtnSize     = 58
$script:BtnGap      = 8
$script:BtnX0       = $script:FullW - 4 * $script:BtnSize - 3 * $script:BtnGap   # 644
$script:RowPitch    = 54           # row 52 + 1 + 1
$script:MaxRows     = 8
$script:ChipsH      = 46
$script:CardMaxH    = $script:BarH + 1 + $script:ChipsH + $script:MaxRows * $script:RowPitch + 14   # 551
$script:CardW       = $script:FullW
$script:HeaderH     = $script:BarH
$script:BodyH       = $script:CardMaxH - $script:BarH - 1
$script:CardMarginL = 40
$script:CardMarginT = 34
$script:Radius      = 29
$script:Theme['BdW'] = "$($script:FullW)"
$script:Theme['BdH'] = "$($script:CardMaxH)"

# One round glass button (generated 4x below). Each shows the same blurred snapshot,
# offset so it lines up with the screen behind it.
$script:DockBtnXaml = @'
      <Grid x:Name="Btn{0}" Width="58" Height="58" Margin="{1},0,0,0" HorizontalAlignment="Left" VerticalAlignment="Top"
            Background="Transparent" Cursor="Hand" ToolTip="{2}  (Ctrl+{3})" UseLayoutRounding="False">
        <Ellipse Fill="%ShadowFill%" IsHitTestVisible="False">
          <Ellipse.Effect><DropShadowEffect BlurRadius="18" ShadowDepth="5" Direction="270" Opacity="%BtnShadow%" Color="#000000"/></Ellipse.Effect>
        </Ellipse>
        <Grid IsHitTestVisible="False">
          <Grid.Clip><EllipseGeometry Center="29,29" RadiusX="29" RadiusY="29"/></Grid.Clip>
          <Border>
            <Border.Background>
              <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
                <GradientStop Offset="0" Color="%CardTop%"/><GradientStop Offset="1" Color="%CardBottom%"/>
              </LinearGradientBrush>
            </Border.Background>
          </Border>
          <Grid x:Name="BtnBd{0}" Visibility="Collapsed">
            <Image x:Name="BtnImg{0}" Stretch="Fill" Width="%BdW%" Height="%BdH%" Margin="-{1},0,0,0"
                   HorizontalAlignment="Left" VerticalAlignment="Top" RenderOptions.BitmapScalingMode="Linear"/>
            <Border Background="%Tint%"/>
          </Grid>
          <Border>
            <Border.Background>
              <LinearGradientBrush StartPoint="0.2,0" EndPoint="0.8,1">
                <GradientStop Offset="0" Color="%Sheen%"/><GradientStop Offset="0.6" Color="#00FFFFFF"/>
              </LinearGradientBrush>
            </Border.Background>
          </Border>
          <Border x:Name="BtnHov{0}" Background="%Hover%" Opacity="0"/>
        </Grid>
        <Ellipse Stroke="%Stroke%" StrokeThickness="%Hair%" IsHitTestVisible="False"/>
        <Ellipse Margin="%Hair%" StrokeThickness="%Hair%" IsHitTestVisible="False">
          <Ellipse.Stroke>
            <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
              <GradientStop Offset="0" Color="%RimTop%"/><GradientStop Offset="0.45" Color="%RimMid%"/><GradientStop Offset="1" Color="#00FFFFFF"/>
            </LinearGradientBrush>
          </Ellipse.Stroke>
        </Ellipse>
        <TextBlock Text="{4}" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="19" Foreground="%Glyph%"
                   HorizontalAlignment="Center" VerticalAlignment="Center" IsHitTestVisible="False"/>
      </Grid>
'@
$script:DockModes = @(
    @{ Mode = 'apps';  Label = 'Apps';      Glyph = '&#xE71D;' },
    @{ Mode = 'files'; Label = 'Files';     Glyph = '&#xE8B7;' },
    @{ Mode = 'notes'; Label = 'Notes';     Glyph = '&#xE70B;' },
    @{ Mode = 'clip';  Label = 'Clipboard'; Glyph = '&#xE77F;' }
)
$dockXaml = ''
for ($i = 0; $i -lt 4; $i++) {
    $m = $script:DockModes[$i]
    $dockXaml += $script:DockBtnXaml.Replace('{0}', "$i").Replace('{1}', "$($script:BtnX0 + $i * ($script:BtnSize + $script:BtnGap))").Replace('{2}', $m.Label).Replace('{3}', "$($i + 1)").Replace('{4}', $m.Glyph)
}

# ============================================================================
#  XAML  —  the window
# ============================================================================
$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        ShowInTaskbar="False" ResizeMode="NoResize" Topmost="True"
        FontFamily="Segoe UI Variable Text, Segoe UI" Width="980" Height="660"
        WindowStartupLocation="Manual" ShowActivated="False" Opacity="0"
        UseLayoutRounding="True" SnapsToDevicePixels="True"
        TextOptions.TextFormattingMode="Display" TextOptions.TextRenderingMode="ClearType"
        RenderOptions.BitmapScalingMode="HighQuality">
  <Window.Resources>
    <!-- Result row: soft glass highlight for the selection (like Spotlight), text stays dark -->
    <Style TargetType="ListBoxItem">
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ListBoxItem">
            <Grid Height="52" Margin="8,1" Background="Transparent">
              <Border x:Name="Hov" CornerRadius="13" Background="%Hover%" Visibility="Collapsed"/>
              <Border x:Name="Sel" CornerRadius="13" Background="%SelFill%" BorderBrush="%SelRim%" BorderThickness="0,%Hair%,0,0" Visibility="Collapsed"/>
              <ContentPresenter Margin="12,0,12,0" VerticalAlignment="Center"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsSelected" Value="True"><Setter TargetName="Sel" Property="Visibility" Value="Visible"/></Trigger>
              <MultiTrigger>
                <MultiTrigger.Conditions>
                  <Condition Property="IsMouseOver" Value="True"/>
                  <Condition Property="IsSelected" Value="False"/>
                </MultiTrigger.Conditions>
                <Setter TargetName="Hov" Property="Visibility" Value="Visible"/>
              </MultiTrigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="5"/>
      <Setter Property="MinWidth" Value="5"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Track x:Name="PART_Track" IsDirectionReversed="True" Orientation="{TemplateBinding Orientation}">
              <Track.Thumb>
                <Thumb>
                  <Thumb.Template>
                    <ControlTemplate TargetType="Thumb"><Border CornerRadius="2.5" Background="%ScrollThumb%" Margin="0,6"/></ControlTemplate>
                  </Thumb.Template>
                </Thumb>
              </Track.Thumb>
            </Track>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Grid x:Name="Root" Width="900" Margin="40,34,40,0" VerticalAlignment="Top" HorizontalAlignment="Left"
        RenderTransformOrigin="0.5,0.08">
    <Grid.RenderTransform>
      <TransformGroup>
        <ScaleTransform x:Name="CardScale" ScaleX="1" ScaleY="1"/>
        <TranslateTransform x:Name="CardShift" X="0" Y="0"/>
      </TransformGroup>
    </Grid.RenderTransform>

    <!-- Soft shadow: rendered ONCE into a bitmap and laid out as a 9-slice (corners fixed,
         edges stretched). The morph just resizes this tiny 3x3 grid — no blur per frame. -->
    <Canvas Name="ShadowLayer" Width="0" Height="0" HorizontalAlignment="Left" VerticalAlignment="Top" IsHitTestVisible="False">
      <Grid Name="ShadowGrid" Canvas.Left="-72" Canvas.Top="-72" Width="768" Height="202"/>
    </Canvas>

    <!-- Round glass buttons (idle only): Apps / Files / Notes / Clipboard -->
    <Grid x:Name="Dock" HorizontalAlignment="Left" VerticalAlignment="Top" UseLayoutRounding="False">
      <Grid.RenderTransform><TranslateTransform x:Name="DockShift"/></Grid.RenderTransform>
%DOCK%
    </Grid>


    <!-- The capsule / card. Laid out ONCE at full size; the capsule <-> card morph only
         animates this rounded clip, so no frame ever needs a layout pass. -->
    <Grid x:Name="Card" Width="%BdW%" Height="%BdH%" HorizontalAlignment="Left" VerticalAlignment="Top">
      <Grid.Clip><RectangleGeometry x:Name="PanelClip" Rect="0,0,624,58" RadiusX="29" RadiusY="29"/></Grid.Clip>
      <Grid Name="PanelInner">
      <Grid Name="Surface" IsHitTestVisible="False">
        <Border>
          <Border.Background>
            <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
              <GradientStop Offset="0" Color="%CardTop%"/><GradientStop Offset="1" Color="%CardBottom%"/>
            </LinearGradientBrush>
          </Border.Background>
        </Border>
        <Grid Name="Backdrop" Visibility="Collapsed">
          <Image Name="BackdropImg" Stretch="Fill" Width="%BdW%" Height="%BdH%"
                 HorizontalAlignment="Left" VerticalAlignment="Top" RenderOptions.BitmapScalingMode="Linear"/>
          <Border Background="%Tint%"/>
        </Grid>
        <!-- liquid-glass sheen: light falling in from the top-left -->
        <Border>
          <Border.Background>
            <LinearGradientBrush StartPoint="0,0" EndPoint="0.35,1">
              <GradientStop Offset="0" Color="%Sheen%"/><GradientStop Offset="0.5" Color="#00FFFFFF"/>
            </LinearGradientBrush>
          </Border.Background>
        </Border>
      </Grid>

      <Grid Name="Chrome">
        <StackPanel>
          <!-- Search field -->
          <Grid Height="58" Margin="21,0,20,0">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>
            <Path Grid.Column="0" Width="20" Height="20" Margin="0,1,13,0" VerticalAlignment="Center"
                  Stroke="%Glyph%" StrokeThickness="1.9" StrokeStartLineCap="Round" StrokeEndLineCap="Round">
              <Path.Data>
                <GeometryGroup>
                  <EllipseGeometry Center="8.2,8.2" RadiusX="6.2" RadiusY="6.2"/>
                  <LineGeometry StartPoint="12.8,12.8" EndPoint="18,18"/>
                </GeometryGroup>
              </Path.Data>
            </Path>
            <Border Grid.Column="1" Name="ScopeChip" Visibility="Collapsed" CornerRadius="9" Background="%ChipOn%"
                    BorderBrush="%KeyEdge%" BorderThickness="%Hair%" Padding="9,3,9,4" Margin="0,0,9,0" VerticalAlignment="Center">
              <TextBlock Name="ScopeText" FontSize="13" FontWeight="SemiBold" Foreground="%Text%"/>
            </Border>
            <Grid Grid.Column="2">
              <TextBlock Name="Hint" Foreground="%Placeholder%" FontSize="22"
                         FontFamily="Segoe UI Variable Display, Segoe UI" VerticalAlignment="Center"
                         IsHitTestVisible="False" Margin="2,0,0,1">
                <TextBlock.RenderTransform><TranslateTransform x:Name="HintShift"/></TextBlock.RenderTransform>
              </TextBlock>
              <!-- inline completion of the top match:  "Send" + [Message] — Open -->
              <Border Name="Ghost" Visibility="Collapsed" IsHitTestVisible="False" HorizontalAlignment="Left" VerticalAlignment="Center"
                      CornerRadius="8" Background="%GhostBg%" Padding="1,1,8,2">
                <StackPanel Orientation="Horizontal">
                  <TextBlock Name="GhostText" FontSize="22" FontFamily="Segoe UI Variable Display, Segoe UI" Foreground="%Text%"/>
                  <TextBlock Name="GhostAction" FontSize="16" Foreground="%Sub%" VerticalAlignment="Center" Margin="10,2,0,0"/>
                </StackPanel>
              </Border>
              <TextBox Name="SearchBox" Background="Transparent" BorderThickness="0" Padding="0"
                       Foreground="%Text%" CaretBrush="%Caret%" SelectionBrush="%Accent1%" SelectionOpacity="0.35"
                       FontSize="22" FontFamily="Segoe UI Variable Display, Segoe UI" FocusVisualStyle="{x:Null}"
                       VerticalAlignment="Center" VerticalContentAlignment="Center"/>
            </Grid>
          </Grid>

          <Border Name="Sep" Height="%Hair%" Margin="18,0" Opacity="0" Background="%Sep%"/>

          <!-- Results (height animates: the card grows / shrinks with them) -->
          <Grid Name="ResultsHost" Height="0" ClipToBounds="True" VerticalAlignment="Top">
            <StackPanel VerticalAlignment="Top">
              <UniformGrid Name="Chips" Rows="1" Margin="14,10,14,4" Height="32"/>
              <Grid Name="Body">
                <Grid.ColumnDefinitions>
                  <ColumnDefinition Width="*"/>
                  <ColumnDefinition Name="DividerCol" Width="0"/>
                  <ColumnDefinition Name="PreviewCol" Width="0"/>
                </Grid.ColumnDefinitions>

                <ListBox Name="Results" Grid.Column="0" Margin="6,2,6,10" Height="0" VerticalAlignment="Top"
                         Background="Transparent" BorderThickness="0" Padding="0" Focusable="False"
                         VirtualizingStackPanel.IsVirtualizing="False"
                         ScrollViewer.CanContentScroll="False"
                         ScrollViewer.HorizontalScrollBarVisibility="Disabled"
                         ScrollViewer.VerticalScrollBarVisibility="Auto">
                  <ListBox.Template>
                    <ControlTemplate TargetType="ListBox">
                      <ScrollViewer Focusable="False" Padding="0"><ItemsPresenter/></ScrollViewer>
                    </ControlTemplate>
                  </ListBox.Template>
                  <ListBox.ItemTemplate>
                    <DataTemplate>
                      <Grid>
                        <Grid.ColumnDefinitions>
                          <ColumnDefinition Width="34"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/>
                        </Grid.ColumnDefinitions>
                        <Image Grid.Column="0" Source="{Binding Icon}" Width="32" Height="32"
                               VerticalAlignment="Center" RenderOptions.BitmapScalingMode="HighQuality"/>
                        <StackPanel Grid.Column="1" VerticalAlignment="Center" Margin="13,0,10,1">
                          <TextBlock Text="{Binding Name}" FontSize="15" FontWeight="Medium" Foreground="%Text%" TextTrimming="CharacterEllipsis"/>
                          <TextBlock Text="{Binding Subtitle}" FontSize="12.5" Margin="0,1,0,0" Foreground="%Sub%" TextTrimming="CharacterEllipsis"/>
                        </StackPanel>
                        <Border x:Name="Ret" Grid.Column="2" CornerRadius="7" Background="%KeyBg%" BorderBrush="%KeyEdge%" BorderThickness="%Hair%"
                                Padding="8,2,7,3" VerticalAlignment="Center" Visibility="Hidden">
                          <StackPanel Orientation="Horizontal">
                            <TextBlock x:Name="RetText" Text="Open" FontSize="11.5" Foreground="%Sub%"/>
                            <TextBlock Text="&#x21B5;" FontSize="11.5" Margin="4,0,0,0" Foreground="%Sub%" FontFamily="Segoe UI Symbol"/>
                          </StackPanel>
                        </Border>
                      </Grid>
                      <DataTemplate.Triggers>
                        <DataTrigger Binding="{Binding Kind}" Value="math"><Setter TargetName="RetText" Property="Text" Value="Copy"/></DataTrigger>
                        <DataTrigger Binding="{Binding Kind}" Value="conv"><Setter TargetName="RetText" Property="Text" Value="Copy"/></DataTrigger>
                        <DataTrigger Binding="{Binding Kind}" Value="web"><Setter TargetName="RetText" Property="Text" Value="Search"/></DataTrigger>
                        <DataTrigger Binding="{Binding Kind}" Value="note-new"><Setter TargetName="RetText" Property="Text" Value="Save"/></DataTrigger>
                        <DataTrigger Binding="{Binding Kind}" Value="contact"><Setter TargetName="RetText" Property="Text" Value="Email"/></DataTrigger>
                        <DataTrigger Binding="{Binding IsSelected, RelativeSource={RelativeSource AncestorType={x:Type ListBoxItem}}}" Value="True">
                          <Setter TargetName="Ret" Property="Visibility" Value="Visible"/>
                        </DataTrigger>
                        <DataTrigger Binding="{Binding Kind}" Value="info"><Setter TargetName="Ret" Property="Visibility" Value="Collapsed"/></DataTrigger>
                      </DataTemplate.Triggers>
                    </DataTemplate>
                  </ListBox.ItemTemplate>
                </ListBox>

                <Border Name="Divider" Grid.Column="1" Background="%Sep%" Margin="0,8,0,18"/>

                <!-- Preview panel (Tab shows / hides it) -->
                <Grid Name="Preview" Grid.Column="2" Margin="24,12,24,18" Visibility="Collapsed">
                  <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/><RowDefinition Height="Auto"/>
                  </Grid.RowDefinitions>
                  <Grid Name="PvVisual" Grid.Row="0" Height="140">
                    <Grid Name="PvFrame" HorizontalAlignment="Center" VerticalAlignment="Center">
                      <Image Name="PvImage" Stretch="Uniform" MaxWidth="320" MaxHeight="140" RenderOptions.BitmapScalingMode="HighQuality"/>
                      <Border Name="PvEdge" CornerRadius="10" BorderThickness="%Hair%" BorderBrush="%ImgEdge%" Visibility="Collapsed" IsHitTestVisible="False"/>
                    </Grid>
                    <Border Name="PvAvatar" Width="92" Height="92" CornerRadius="46" Visibility="Collapsed" HorizontalAlignment="Center" VerticalAlignment="Center">
                      <Border.Background>
                        <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
                          <GradientStop Offset="0" Color="#FFA4A4AD"/><GradientStop Offset="1" Color="#FF75757E"/>
                        </LinearGradientBrush>
                      </Border.Background>
                      <TextBlock Name="PvInitials" FontSize="34" FontWeight="SemiBold" Foreground="#FFFFFFFF" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                    </Border>
                    <TextBlock Name="PvBig" Visibility="Collapsed" Foreground="%Text%" FontSize="38"
                               FontFamily="Segoe UI Variable Display, Segoe UI" FontWeight="Light"
                               TextAlignment="Center" TextWrapping="Wrap" TextTrimming="CharacterEllipsis"
                               HorizontalAlignment="Center" VerticalAlignment="Center" MaxHeight="140"/>
                  </Grid>
                  <TextBlock Name="PvTitle" Grid.Row="1" Margin="0,10,0,0" FontSize="16.5" FontWeight="SemiBold" Foreground="%Text%"
                             TextAlignment="Center" TextWrapping="Wrap" TextTrimming="CharacterEllipsis" MaxHeight="46"/>
                  <TextBlock Name="PvSub" Grid.Row="2" Margin="0,3,0,0" FontSize="12.5" Foreground="%Sub%"
                             TextAlignment="Center" TextWrapping="Wrap" TextTrimming="CharacterEllipsis" MaxHeight="36"/>
                  <TextBlock Name="PvBody" Grid.Row="3" Margin="0,12,0,8" FontSize="13.5" LineHeight="20"
                             Foreground="%Text%" TextWrapping="Wrap" TextTrimming="CharacterEllipsis"/>
                  <StackPanel Name="PvMetaBox" Grid.Row="4" Visibility="Collapsed">
                    <Border Height="%Hair%" Background="%Sep%" Margin="0,0,0,8"/>
                    <ItemsControl Name="PvMeta" Focusable="False">
                      <ItemsControl.ItemTemplate>
                        <DataTemplate>
                          <Grid Margin="0,3">
                            <Grid.ColumnDefinitions><ColumnDefinition Width="84"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                            <TextBlock Grid.Column="0" Text="{Binding Key}" FontSize="12" Foreground="%MetaKey%" TextTrimming="CharacterEllipsis"/>
                            <TextBlock Grid.Column="1" Text="{Binding Value}" FontSize="12" Foreground="%Text%" TextTrimming="CharacterEllipsis"/>
                          </Grid>
                        </DataTemplate>
                      </ItemsControl.ItemTemplate>
                    </ItemsControl>
                  </StackPanel>
                </Grid>
              </Grid>
            </StackPanel>
          </Grid>
        </StackPanel>
      </Grid>
      </Grid>
      <!-- Glass rim + 1-px outline drawn on the very same (animated) geometry as the clip:
           half of each stroke falls outside and is clipped, leaving crisp inner lines. -->
      <Path Name="RimPath" StrokeThickness="%Hair4%" IsHitTestVisible="False">
        <Path.Stroke>
          <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
            <GradientStop Offset="0" Color="%RimTop%"/><GradientStop Offset="0.22" Color="%RimMid%"/><GradientStop Offset="1" Color="#00FFFFFF"/>
          </LinearGradientBrush>
        </Path.Stroke>
      </Path>
      <Path Name="OutlinePath" Stroke="%Stroke%" StrokeThickness="%Hair2%" IsHitTestVisible="False"/>
    </Grid>
  </Grid>
</Window>
'@
$xaml = $xaml.Replace('%DOCK%', $dockXaml)
foreach ($k in $script:Theme.Keys) { $xaml = $xaml.Replace("%$k%", $script:Theme[$k]) }

$reader  = New-Object System.Xml.XmlNodeReader ([xml]$xaml)
$Window  = [Windows.Markup.XamlReader]::Load($reader)
$Search  = $Window.FindName('SearchBox')
$Results = $Window.FindName('Results')
$Hint    = $Window.FindName('Hint')
$script:Card        = $Window.FindName('Root')       # whole group: cached + scaled during open / close
$script:Panel       = $Window.FindName('Card')       # the capsule that morphs into the card
$script:Dock        = $Window.FindName('Dock')
$script:DockShift   = $Window.FindName('DockShift')
$script:CardScale   = $Window.FindName('CardScale')
$script:CardShift   = $Window.FindName('CardShift')
$script:ShadowLayer = $Window.FindName('ShadowLayer')
$script:ShadowGrid  = $Window.FindName('ShadowGrid')
$script:ShadowPad   = 72
# Render the card shadow once (blur is the expensive part) and cut it into a 9-slice.
function Build-ShadowSlices {
    $pad = $script:ShadowPad; $r = $script:Radius; $w = 360; $h = 240
    $dpi = $script:DpiScale
    $rect = New-Object System.Windows.Shapes.Rectangle
    $rect.Width = $w; $rect.Height = $h; $rect.RadiusX = $r; $rect.RadiusY = $r
    $rect.Fill = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($script:Theme.ShadowFill))
    $fx = New-Object System.Windows.Media.Effects.DropShadowEffect
    $fx.BlurRadius = 48; $fx.ShadowDepth = 16; $fx.Direction = 270; $fx.Opacity = [double]$script:Theme.ShadowAmb
    $fx.Color = [System.Windows.Media.Colors]::Black; $fx.RenderingBias = 'Quality'
    $rect.Effect = $fx
    $box = New-Object System.Windows.Controls.Border
    $box.Padding = New-Object System.Windows.Thickness $pad; $box.Child = $rect
    $box.Measure((New-Object System.Windows.Size ([double]::PositiveInfinity), ([double]::PositiveInfinity)))
    $box.Arrange((New-Object System.Windows.Rect 0, 0, ($w + 2 * $pad), ($h + 2 * $pad)))
    $pw = [int][Math]::Round(($w + 2 * $pad) * $dpi); $ph = [int][Math]::Round(($h + 2 * $pad) * $dpi)
    $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap $pw, $ph, (96 * $dpi), (96 * $dpi), ([System.Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($box); $rtb.Freeze()
    $c = $pad + $r                                   # corner slice (DIP): blur margin + corner radius
    $cols = @(@(0, $c), @($c, $w + 2 * $pad - 2 * $c), @($w + 2 * $pad - $c, $c))
    $rows = @(@(0, $c), @($c, $h + 2 * $pad - 2 * $c), @($h + 2 * $pad - $c, $c))
    $g = $script:ShadowGrid
    $g.Children.Clear(); $g.ColumnDefinitions.Clear(); $g.RowDefinitions.Clear()
    foreach ($k in 0..2) {
        $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width  = if ($k -eq 1) { New-Object System.Windows.GridLength 1, 'Star' } else { New-Object System.Windows.GridLength $c }; $g.ColumnDefinitions.Add($cd)
        $rd = New-Object System.Windows.Controls.RowDefinition;    $rd.Height = if ($k -eq 1) { New-Object System.Windows.GridLength 1, 'Star' } else { New-Object System.Windows.GridLength $c }; $g.RowDefinitions.Add($rd)
    }
    foreach ($ri in 0..2) { foreach ($ci in 0..2) {
        $src = New-Object System.Windows.Int32Rect ([int][Math]::Round($cols[$ci][0] * $dpi)), ([int][Math]::Round($rows[$ri][0] * $dpi)), ([int][Math]::Round($cols[$ci][1] * $dpi)), ([int][Math]::Round($rows[$ri][1] * $dpi))
        $crop = New-Object System.Windows.Media.Imaging.CroppedBitmap $rtb, $src; $crop.Freeze()
        $img = New-Object System.Windows.Controls.Image
        $img.Source = $crop; $img.Stretch = 'Fill'
        [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($img, 'Linear')
        [System.Windows.Controls.Grid]::SetRow($img, $ri); [System.Windows.Controls.Grid]::SetColumn($img, $ci)
        [void]$g.Children.Add($img)
    } }
}
try { Build-ShadowSlices } catch {}
$script:PanelClip   = $Window.FindName('PanelClip')
$script:PanelInner  = $Window.FindName('PanelInner')
$Window.FindName('OutlinePath').Data = $script:PanelClip
$Window.FindName('RimPath').Data     = $script:PanelClip

$script:Surface     = $Window.FindName('Surface')
$script:Chrome      = $Window.FindName('Chrome')
$script:Sep         = $Window.FindName('Sep')
$script:ResultsHost = $Window.FindName('ResultsHost')
$script:Chips       = $Window.FindName('Chips')
$script:HintShift   = $Window.FindName('HintShift')
$script:Ghost       = $Window.FindName('Ghost')
$script:GhostText   = $Window.FindName('GhostText')
$script:GhostAction = $Window.FindName('GhostAction')
$script:ScopeChip   = $Window.FindName('ScopeChip')
$script:ScopeText   = $Window.FindName('ScopeText')
$script:Backdrop    = $Window.FindName('Backdrop')
$script:BackdropImg = $Window.FindName('BackdropImg')
$script:Preview     = $Window.FindName('Preview')
$script:DividerCol  = $Window.FindName('DividerCol')
$script:PreviewCol  = $Window.FindName('PreviewCol')
$script:PvFrame     = $Window.FindName('PvFrame')
$script:PvEdge      = $Window.FindName('PvEdge')
$script:PvImage     = $Window.FindName('PvImage')
$script:PvAvatar    = $Window.FindName('PvAvatar')
$script:PvInitials  = $Window.FindName('PvInitials')
$script:PvBig       = $Window.FindName('PvBig')
$script:PvTitle     = $Window.FindName('PvTitle')
$script:PvSub       = $Window.FindName('PvSub')
$script:PvBody      = $Window.FindName('PvBody')
$script:PvMetaBox   = $Window.FindName('PvMetaBox')
$script:PvMeta      = $Window.FindName('PvMeta')
$script:DockBtns = @(); $script:DockBd = @(); $script:DockImg = @(); $script:DockHov = @()
for ($i = 0; $i -lt 4; $i++) {
    $script:DockBtns += $Window.FindName("Btn$i"); $script:DockBd += $Window.FindName("BtnBd$i")
    $script:DockImg  += $Window.FindName("BtnImg$i"); $script:DockHov += $Window.FindName("BtnHov$i")
}
$Hint.Text = $script:Config.Placeholder

# Each moving part is kept as a GPU bitmap (rendered at device resolution, so text stays
# pixel-sharp). Animation frames then only composite bitmaps: clip, scale, opacity, offset.
function New-PixelCache([double]$scale) {
    $bc = New-Object System.Windows.Media.BitmapCache
    $bc.RenderAtScale = $scale; $bc.SnapsToDevicePixels = $true
    return $bc
}
try {
    $script:PanelInner.CacheMode  = New-PixelCache $script:DpiScale

} catch {}
# Per-button transforms for the liquid merge / emerge.
$script:DockSc = @(); $script:DockTr = @()
for ($i = 0; $i -lt 4; $i++) {
    $b = $Window.FindName("Btn$i")
    $sc = New-Object System.Windows.Media.ScaleTransform 1, 1, 29, 29
    $tr = New-Object System.Windows.Media.TranslateTransform 0, 0
    $g = New-Object System.Windows.Media.TransformGroup; $g.Children.Add($sc); $g.Children.Add($tr)
    $b.RenderTransform = $g
    try { $b.CacheMode = New-PixelCache $script:DpiScale } catch {}
    $script:DockSc += $sc; $script:DockTr += $tr
}

# The surface (fill + backdrop) is clipped to exactly the rounded shape the 1-px outline
# is drawn on — a capsule while idle, a rounded card while expanded (radius 29 both ways).
$script:Surface.Add_SizeChanged({
    param($s, $e)
    $r = [Math]::Min($script:Radius, $e.NewSize.Height / 2)
    $s.Clip = New-Object System.Windows.Media.RectangleGeometry ((New-Object System.Windows.Rect 0, 0, $e.NewSize.Width, $e.NewSize.Height), $r, $r)
})
# Thumbnails get rounded corners + a hairline frame (icons are shown as they are).
$script:PvRound = $false
$script:PvImage.Add_SizeChanged({
    param($s, $e)
    $s.Clip = if ($script:PvRound) { New-Object System.Windows.Media.RectangleGeometry ((New-Object System.Windows.Rect 0, 0, $e.NewSize.Width, $e.NewSize.Height), 10, 10) } else { $null }
})

$script:Window    = $Window
$script:Search    = $Search
$script:Results   = $Results
$script:Hint      = $Hint
$script:IconCache   = @{}
$script:GenericIcon = $null
$script:AppxMap     = $null     # built lazily by Get-AppxMap
$script:RecCache    = $null
$script:Suppress    = $false
$script:IsOpen      = $false
$script:PrevForeground = [IntPtr]::Zero

# ---- Live currency state (in-memory only — never written to disk) ----------
$script:Rates           = $null
$script:RatesTime       = [datetime]::MinValue
$script:RatesTTL        = [TimeSpan]::FromMinutes(5)
$script:FetchInProgress = $false
$script:RatesShared     = [hashtable]::Synchronized(@{})
$script:RatesPS         = $null
$script:RatesRunspace   = $null
$script:MathDt          = New-Object System.Data.DataTable   # reused by the calculator

$script:SymMap = @{ '$'='USD'; '€'='EUR'; '£'='GBP'; '¥'='JPY'; 'kč'='CZK'; 'kc'='CZK'; 'zł'='PLN'; 'zl'='PLN' }
$script:KnownCur = New-Object System.Collections.Generic.HashSet[string]
('USD EUR CZK GBP JPY CHF PLN HUF RON CAD AUD NZD CNY HKD SGD INR RUB TRY BRL MXN ' +
 'ZAR SEK NOK DKK ILS AED KRW THB UAH BGN ISK').Split(' ') | ForEach-Object { [void]$script:KnownCur.Add($_) }

# ---- Web search providers --------------------------------------------------
$script:Providers = @(
    [pscustomobject]@{ Key='g';    Name='Google';      Url='https://www.google.com/search?q={0}' }
    [pscustomobject]@{ Key='yt';   Name='YouTube';     Url='https://www.youtube.com/results?search_query={0}' }
    [pscustomobject]@{ Key='wiki'; Name='Wikipedia';   Url='https://en.wikipedia.org/w/index.php?search={0}' }
    [pscustomobject]@{ Key='gh';   Name='GitHub';      Url='https://github.com/search?q={0}' }
    [pscustomobject]@{ Key='maps'; Name='Google Maps'; Url='https://www.google.com/maps/search/{0}' }
    [pscustomobject]@{ Key='ddg';  Name='DuckDuckGo';  Url='https://duckduckgo.com/?q={0}' }
)
$script:DefaultSearch = $script:Providers | Where-Object { $_.Key -in @('g','yt','wiki') }

# ---- Crypto symbols -> CoinGecko ids ---------------------------------------
$script:Crypto = @{
    btc='bitcoin'; eth='ethereum'; sol='solana'; ada='cardano'; xrp='ripple'; doge='dogecoin'
    dot='polkadot'; ltc='litecoin'; bnb='binancecoin'; usdt='tether'; usdc='usd-coin'
    trx='tron'; matic='matic-network'; avax='avalanche-2'; link='chainlink'; xmr='monero'
    bch='bitcoin-cash'; atom='cosmos'; near='near'; shib='shiba-inu'; pepe='pepe'; ton='the-open-network'
}

# ---- Unit categories (factor relative to the category's base unit) ---------
$script:UnitCats = @(
    @{ Name='length';   Units=@{ mm=0.001; cm=0.01; dm=0.1; m=1.0; km=1000.0; 'in'=0.0254; inch=0.0254; palec=0.0254; ft=0.3048; feet=0.3048; stopa=0.3048; yd=0.9144; mi=1609.344; mil=1609.344; mile=1609.344; miles=1609.344; nmi=1852.0 } }
    @{ Name='mass';     Units=@{ mg=0.000001; g=0.001; dkg=0.01; kg=1.0; q=100.0; t=1000.0; oz=0.0283495; lb=0.453592; lbs=0.453592 } }
    @{ Name='data';     Units=@{ b=1.0; kb=1024.0; mb=1048576.0; gb=1073741824.0; tb=1099511627776.0; pb=1125899906842624.0 } }
    @{ Name='speed';    Units=@{ 'm/s'=1.0; mps=1.0; 'km/h'=0.277778; kmh=0.277778; mph=0.44704; knot=0.514444; uzel=0.514444 } }
    @{ Name='volume';   Units=@{ ml=0.001; cl=0.01; dl=0.1; l=1.0; hl=100.0; gal=3.78541; pt=0.473176 } }
)

# ---- Async fetch infrastructure (online features; results cached in RAM) ---
$script:Async     = @{}
$script:AsyncJobs = @()

$script:SbWeather = {
    param($city)
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $g = Invoke-RestMethod ("https://geocoding-api.open-meteo.com/v1/search?count=1&language=en&format=json&name=" + [Uri]::EscapeDataString($city)) -TimeoutSec 8
        if ($g.results) {
            $la = $g.results[0].latitude; $lo = $g.results[0].longitude; $nm = $g.results[0].name
            $w = Invoke-RestMethod ("https://api.open-meteo.com/v1/forecast?current=temperature_2m,weather_code,wind_speed_10m&latitude=$la&longitude=$lo") -TimeoutSec 8
            $t = $w.current.temperature_2m; $code = [int]$w.current.weather_code; $wind = $w.current.wind_speed_10m
            $map = @{ 0='clear';1='mostly clear';2='partly cloudy';3='overcast';45='fog';48='rime fog';51='drizzle';53='drizzle';55='drizzle';61='light rain';63='rain';65='heavy rain';66='freezing rain';67='freezing rain';71='light snow';73='snow';75='heavy snow';77='snow grains';80='showers';81='showers';82='heavy showers';85='snow showers';86='snow showers';95='thunderstorm';96='thunderstorm with hail';99='heavy thunderstorm' }
            $desc = $map[$code]; if (-not $desc) { $desc = '' }
            '{0}: {1} °C, {2}, wind {3} km/h' -f $nm, $t, $desc, $wind
        }
    } catch {}
}
$script:SbTranslate = {
    param($text, $lang)
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $u = "https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&dt=t&tl=$lang&q=" + [Uri]::EscapeDataString($text)
        $r = Invoke-RestMethod $u -TimeoutSec 8
        (($r[0] | ForEach-Object { $_[0] }) -join '')
    } catch {}
}
$script:SbCrypto = {
    param($id, $sym)
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $r = Invoke-RestMethod ("https://api.coingecko.com/api/v3/simple/price?vs_currencies=usd,czk,eur&include_24hr_change=true&ids=$id") -TimeoutSec 8
        $p = $r.$id
        if ($p) {
            $chg = [Math]::Round([double]$p.usd_24h_change, 2)
            '{0}: ${1:N2}  /  {2:N2} CZK  /  {3:N2} EUR   (24h {4} %)' -f $sym.ToUpper(), [double]$p.usd, [double]$p.czk, [double]$p.eur, $chg
        }
    } catch {}
}
$script:SbStock = {
    param($sym)
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $r = Invoke-RestMethod ("https://query1.finance.yahoo.com/v8/finance/chart/" + $sym + "?interval=1d&range=5d") -TimeoutSec 8 -Headers @{ 'User-Agent' = 'Mozilla/5.0' }
        $m = $r.chart.result[0].meta
        if ($m -and $m.regularMarketPrice) {
            $price = [double]$m.regularMarketPrice; $cur = $m.currency; $prev = [double]$m.chartPreviousClose
            $chg = if ($prev) { [Math]::Round((($price - $prev) / $prev) * 100, 2) } else { 0 }
            '{0}: {1:N2} {2}   (24h {3} %)' -f $sym.ToUpper(), $price, $cur, $chg
        }
    } catch {}
}
$script:SbDefine = {
    param($word)
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $r = Invoke-RestMethod ("https://api.dictionaryapi.dev/api/v2/entries/en/" + [Uri]::EscapeDataString($word)) -TimeoutSec 8
        $e = $r[0]
        $parts = New-Object System.Collections.Generic.List[string]
        foreach ($mng in @($e.meanings)) {
            $pos = $mng.partOfSpeech
            $def = @($mng.definitions)[0].definition
            if ($def) { $parts.Add("($pos) $def") }
            if ($parts.Count -ge 2) { break }
        }
        if ($parts.Count -gt 0) {
            $ph = if ($e.phonetic) { "  $($e.phonetic)" } else { '' }
            "$($e.word)$ph  -  " + ($parts -join '  |  ')
        }
    } catch {}
}
# File search via the Windows Search index (fast). Returns "name`tpath" lines.
$script:SbFiles = {
    param($q, $n)
    try {
        $like = $q.Replace("'", "''")
        $cs = "Provider=Search.CollatorDSO;Extended Properties='Application=Windows';"
        $conn = New-Object System.Data.OleDb.OleDbConnection($cs)
        $conn.Open()
        $sql = "SELECT TOP $n System.ItemNameDisplay, System.ItemPathDisplay FROM SYSTEMINDEX " +
               "WHERE System.ItemNameDisplay LIKE '%$like%' AND System.ItemType <> 'Directory' " +
               "ORDER BY System.Search.Rank DESC"
        $cmd = New-Object System.Data.OleDb.OleDbCommand($sql, $conn)
        $rd = $cmd.ExecuteReader()
        $out = New-Object System.Collections.Generic.List[string]
        while ($rd.Read()) {
            $name = [string]$rd.GetValue(0); $path = [string]$rd.GetValue(1)
            if ($path) { $out.Add($name + "`t" + $path) }
        }
        $rd.Close(); $conn.Close()
        $out -join "`n"
    } catch {}
}

# ============================================================================
#  Icon helpers
# ============================================================================
function Get-FileIcon([string]$path) {
    if (-not $path) { return $null }
    if ($script:IconCache.ContainsKey($path)) { return $script:IconCache[$path] }
    $img = $null
    try {
        $ico = [System.Drawing.Icon]::ExtractAssociatedIcon($path)
        if ($ico) {
            $img = [System.Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon(
                       $ico.Handle, [System.Windows.Int32Rect]::Empty,
                       [System.Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
            $img.Freeze()
            $ico.Dispose()
        }
    } catch { $img = $null }
    $script:IconCache[$path] = $img
    return $img
}

function Get-GenericIcon {
    if ($script:GenericIcon) { return $script:GenericIcon }
    try {
        $ico = [System.Drawing.SystemIcons]::Application
        $img = [System.Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon(
                   $ico.Handle, [System.Windows.Int32Rect]::Empty,
                   [System.Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
        $img.Freeze()
        $script:GenericIcon = $img
    } catch { $script:GenericIcon = $null }
    return $script:GenericIcon
}

function Get-AppxMap {
    if ($null -eq $script:AppxMap) {
        $m = @{}
        try { foreach ($p in Get-AppxPackage) { if ($p.PackageFamilyName -and $p.InstallLocation) { $m[$p.PackageFamilyName] = $p.InstallLocation } } } catch {}
        $script:AppxMap = $m
    }
    return $script:AppxMap
}
function Resolve-Browser {
    try {
        $progId = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\https\UserChoice' -ErrorAction Stop).ProgId
        $cmd = (Get-ItemProperty "Registry::HKEY_CLASSES_ROOT\$progId\shell\open\command" -ErrorAction Stop).'(default)'
        if ($cmd -match '"([^"]+\.exe)"') { return $matches[1] }
        if ($cmd -match '([A-Za-z]:\\[^\s]+\.exe)') { return $matches[1] }
    } catch {}
    return "$env:WINDIR\explorer.exe"
}
$script:BrowserExe = Resolve-Browser

# ============================================================================
#  Application index  (Name -> entry hashtable for O(1) lookup)
# ============================================================================
function Build-Index {
    $items  = New-Object System.Collections.Generic.List[object]
    $byName = @{}
    $seen   = @{}

    $add = {
        param($name, $launch, $target, $iconRef, $sub)
        $key = $name.ToLower()
        if (-not $seen.ContainsKey($key)) {
            $seen[$key] = $true
            $words = $key -split '[^\p{L}\p{Nd}]+' | Where-Object { $_ }
            $ini = if (@($words).Count -ge 2) { -join (@($words) | ForEach-Object { $_.Substring(0,1) }) } else { '' }
            $e = [pscustomobject]@{ Name=$name; NameLower=$key; Initials=$ini; Launch=$launch; Target=$target; IconRef=$iconRef; Sub=$sub; Item=$null }
            $items.Add($e)
            $byName[$key] = $e
        }
    }

    # Built-ins first (real exe icons + most reliable launch).
    # Settings must launch via the ms-settings: URI — running SystemSettings.exe
    # directly just flashes and exits, so the window never opens.
    $builtins = @(
        @{ Name='File Explorer';  Launch='exe'; Target="$env:WINDIR\explorer.exe";         Icon="$env:WINDIR\explorer.exe" }
        @{ Name='Task Manager';   Launch='exe'; Target="$env:WINDIR\System32\taskmgr.exe";  Icon="$env:WINDIR\System32\taskmgr.exe" }
        @{ Name='Control Panel';  Launch='exe'; Target="$env:WINDIR\System32\control.exe";  Icon="$env:WINDIR\System32\control.exe" }
        @{ Name='Command Prompt'; Launch='exe'; Target="$env:WINDIR\System32\cmd.exe";      Icon="$env:WINDIR\System32\cmd.exe" }
        @{ Name='Settings';       Launch='uri'; Target='ms-settings:';                      Icon="$env:WINDIR\ImmersiveControlPanel\SystemSettings.exe" }
        @{ Name='Halo Settings';  Launch='halo-settings'; Target='';                        Icon="$env:WINDIR\explorer.exe" }
    )
    foreach ($b in $builtins) {
        if ($b.Launch -in @('uri','halo-settings') -or (Test-Path $b.Target)) { & $add $b.Name $b.Launch $b.Target $b.Icon 'System' }
    }

    # Windows Settings pages (ms-settings:) so "bluetooth", "wi-fi", "display"... jump straight in.
    if ($script:Config.EnableSettings) {
        $settingsIcon = "$env:WINDIR\ImmersiveControlPanel\SystemSettings.exe"
        $pages = @(
            @{ N='Bluetooth';          U='ms-settings:bluetooth' }
            @{ N='Wi-Fi';              U='ms-settings:network-wifi' }
            @{ N='Network & Internet'; U='ms-settings:network-status' }
            @{ N='Airplane Mode';      U='ms-settings:network-airplanemode' }
            @{ N='Display';            U='ms-settings:display' }
            @{ N='Night Light';        U='ms-settings:nightlight' }
            @{ N='Sound';              U='ms-settings:sound' }
            @{ N='Notifications';      U='ms-settings:notifications' }
            @{ N='Power & Battery';    U='ms-settings:powersleep' }
            @{ N='Storage';            U='ms-settings:storagesense' }
            @{ N='Bluetooth & Devices';U='ms-settings:devices' }
            @{ N='Mouse';              U='ms-settings:mousetouchpad' }
            @{ N='Keyboard';           U='ms-settings:keyboard' }
            @{ N='Personalization';    U='ms-settings:personalization' }
            @{ N='Background';         U='ms-settings:personalization-background' }
            @{ N='Themes';             U='ms-settings:themes' }
            @{ N='Taskbar';            U='ms-settings:taskbar' }
            @{ N='Apps & Features';    U='ms-settings:appsfeatures' }
            @{ N='Default Apps';       U='ms-settings:defaultapps' }
            @{ N='Date & Time';        U='ms-settings:dateandtime' }
            @{ N='Language & Region';  U='ms-settings:regionlanguage' }
            @{ N='Accounts';           U='ms-settings:yourinfo' }
            @{ N='Windows Update';     U='ms-settings:windowsupdate' }
            @{ N='Privacy & Security'; U='ms-settings:privacy' }
            @{ N='About This PC';      U='ms-settings:about' }
        )
        foreach ($pg in $pages) { & $add $pg.N 'uri' $pg.U $settingsIcon 'Windows setting' }
    }

    # Map: app name -> Start Menu .lnk (gives real icons & a dependable launch path)
    $lnkByName = @{}
    $roots = @(
        [Environment]::GetFolderPath('Programs')
        [Environment]::GetFolderPath('CommonPrograms')
    ) | Where-Object { $_ -and (Test-Path $_) } | Select-Object -Unique
    foreach ($root in $roots) {
        Get-ChildItem -Path $root -Filter *.lnk -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object {
            $k = [System.IO.Path]::GetFileNameWithoutExtension($_.Name).ToLower()
            if (-not $lnkByName.ContainsKey($k)) { $lnkByName[$k] = $_.FullName }
        }
    }

    # Store-app install folders are only needed for the preview's details; that map is
    # built lazily on first use (Get-AppxMap) instead of at every start.
    $script:AppxMap = $null

    # Master list: Get-StartApps = every app shown in Start (Win32 + UWP + games)
    $startApps = @()
    try { $startApps = Get-StartApps } catch {}

    foreach ($sa in $startApps) {
        $name = $sa.Name; $appid = $sa.AppID
        if ([string]::IsNullOrWhiteSpace($name) -or [string]::IsNullOrWhiteSpace($appid)) { continue }
        if ($name -match '(?i)^\s*uninstall') { continue }
        $key = $name.ToLower()
        if ($seen.ContainsKey($key)) { continue }

        $lnk = $lnkByName[$key]
        if ($lnk) {
            & $add $name 'exe' $lnk $lnk 'Application'
        } elseif (Test-Path -LiteralPath $appid -PathType Leaf) {
            & $add $name 'exe' $appid $appid 'Application'
        } elseif ($appid -match '^[a-zA-Z][\w+.\-]*://') {
            & $add $name 'uri' $appid $null 'Shortcut'
        } else {
            & $add $name 'appsfolder' $appid $appid 'Store app'
        }
    }

    # Any Start Menu .lnk not surfaced by Get-StartApps (safety net)
    foreach ($k in $lnkByName.Keys) {
        if ($seen.ContainsKey($k)) { continue }
        $path = $lnkByName[$k]
        $disp = [System.IO.Path]::GetFileNameWithoutExtension($path)
        if ($disp -match '(?i)uninstall|readme|^help$|website|homepage') { continue }
        & $add $disp 'exe' $path $path 'Application'
    }

    $script:IndexByName = $byName
    return $items
}
# Row icons are requested at the exact device-pixel size of a 30-DIP icon (sharp, no rescale blur).
$script:RowIconPx = 32
foreach ($sz in 32, 48, 64, 96, 128) { $script:RowIconPx = $sz; if ($sz -ge [Math]::Ceiling(30 * $script:DpiScale)) { break } }
$script:Index = Build-Index

# ---- Contacts (Windows Contacts folder: %USERPROFILE%\Contacts\*.contact) ---
function Build-Contacts {
    $list = New-Object System.Collections.Generic.List[object]
    try {
        $dir = Join-Path $env:USERPROFILE 'Contacts'
        if (Test-Path $dir) {
            foreach ($f in (Get-ChildItem $dir -Filter *.contact -File -ErrorAction SilentlyContinue)) {
                try {
                    [xml]$x = Get-Content $f.FullName -Raw
                    $name = $f.BaseName
                    $email = $null
                    foreach ($node in $x.GetElementsByTagName('c:Address')) { if ($node.InnerText -match '@') { $email = $node.InnerText.Trim(); break } }
                    if (-not $email) { foreach ($node in $x.SelectNodes('//*')) { if ($node.InnerText -match '^\s*[^@\s]+@[^@\s]+\.[^@\s]+\s*$') { $email = $node.InnerText.Trim(); break } } }
                    if ($email) { $list.Add([pscustomobject]@{ Name=$name; NameLower=$name.ToLower(); Email=$email }) }
                } catch {}
            }
        }
    } catch {}
    return $list
}
$script:Contacts = if ($script:Config.EnableContacts) { Build-Contacts } else { New-Object System.Collections.Generic.List[object] }

# ============================================================================
#  Item builders
# ============================================================================
# Shell name for an index entry's icon (shell:AppsFolder\<AUMID> for Store apps).
function Get-EntryIconName($entry) {
    switch ($entry.Launch) {
        'appsfolder' { return "shell:AppsFolder\$($entry.Target)" }
        default      { return $entry.IconRef }
    }
}
function New-AppItem($entry) {
    if ($entry.Item) { return $entry.Item }
    $it = New-Object SpotItem
    $it.Name     = $entry.Name
    $it.Subtitle = $entry.Sub
    $it.Target   = $entry.Target
    $it.Launch   = $entry.Launch
    $it.Kind     = 'app'
    $iconName = Get-EntryIconName $entry
    # crisp shell icon at the row's exact pixel size (usually already prefetched)
    $hq = if ($iconName) { [HaloShell]::Get([HaloShell]::Key($iconName, $script:RowIconPx, [HaloShell]::ICONONLY)) } else { $null }
    if ($hq) { $it.Icon = $hq }
    else {
        $icon = switch ($entry.Launch) {
            'exe'        { Get-FileIcon $entry.IconRef }
            'appsfolder' { Get-GenericIcon }
            default      { if ($entry.IconRef) { Get-FileIcon $entry.IconRef } else { $null } }
        }
        if (-not $icon) { $icon = Get-GenericIcon }
        $it.Icon = $icon
        if ($iconName) { [HaloShell]::IconInto($it, $iconName, $script:RowIconPx) }
    }
    $entry.Item  = $it
    return $it
}
# Warm the icon cache for every app in the background (one worker thread, ~4 MB).
function Prefetch-AppIcons {
    foreach ($e in @($script:Index)) {
        $n = Get-EntryIconName $e
        if ($n) { [HaloShell]::Prefetch($n, $script:RowIconPx) }
    }
}
# Small per-extension placeholder icon for file rows (the crisp one loads right after).
$script:ExtIcons = @{}
function Get-ExtIcon([string]$path) {
    $ext = [IO.Path]::GetExtension($path).ToLower()
    if (-not $ext) { $ext = '(none)' }
    if ($script:ExtIcons.ContainsKey($ext)) { return $script:ExtIcons[$ext] }
    $ic = Get-FileIcon $path
    if (-not $ic) { $ic = Get-GenericIcon }
    if ($ext -notin @('.exe', '.lnk', '.ico', '.url')) { $script:ExtIcons[$ext] = $ic }
    return $ic
}
$script:WebItems = @{}
function Get-WebItem([string]$provider, [string]$urlTpl, [string]$q) {
    $it = $script:WebItems[$provider]
    if (-not $it) { $it = New-SearchItem $provider $urlTpl $q; $script:WebItems[$provider] = $it; return $it }
    $it.Subtitle = "`"$q`""
    $it.Target   = ($urlTpl -f [Uri]::EscapeDataString($q))
    return $it
}
function New-SearchItem([string]$provider, [string]$urlTpl, [string]$q) {
    $it = New-Object SpotItem
    $it.Name     = "Search in $provider"
    $it.Subtitle = "`"$q`""
    $it.Target   = ($urlTpl -f [Uri]::EscapeDataString($q))
    $it.Kind     = 'web'
    $it.Icon     = Get-FileIcon $script:BrowserExe
    return $it
}
function New-MathItem([string]$q, $val) {
    $it = New-Object SpotItem
    $it.Name     = "$val"
    $it.Subtitle = "$q  =  $val   (Enter to copy)"
    $it.Target   = "$val"
    $it.Kind     = 'math'
    $it.Icon     = Get-FileIcon "$env:WINDIR\System32\calc.exe"
    return $it
}
function New-ConvItem($amt, [string]$src, $val, [string]$tgt) {
    $it = New-Object SpotItem
    $disp = '{0:N2}' -f $val
    $it.Name     = "$disp $tgt"
    $it.Subtitle = ('{0:N2} {1}  =  {2} {3}    (Enter to copy)' -f $amt, $src, $disp, $tgt)
    $it.Target   = ([Math]::Round([double]$val, 2)).ToString([Globalization.CultureInfo]::InvariantCulture)
    $it.Kind     = 'conv'
    $it.Icon     = Get-FileIcon "$env:WINDIR\System32\calc.exe"
    return $it
}
function New-InfoItem([string]$name, [string]$sub) {
    $it = New-Object SpotItem
    $it.Name = $name; $it.Subtitle = $sub; $it.Kind = 'info'
    $it.Icon = Get-FileIcon "$env:WINDIR\System32\calc.exe"
    return $it
}

function Try-Math([string]$q) {
    $q = $q.Trim()
    if ($q -notmatch '[\+\-\*/%]') { return $null }
    if ($q -notmatch '^[\d\.\,\s\+\-\*/%\(\)]+$') { return $null }
    try {
        $expr = $q.Replace(',', '.')
        $expr = [regex]::Replace($expr, '(?<![\d.])\d+(?![\d.])', '$0.0')   # force float math
        $r  = $script:MathDt.Compute($expr, $null)
        if ($null -eq $r -or $r -is [System.DBNull]) { return $null }
        $num = [double]$r
        if ([double]::IsNaN($num) -or [double]::IsInfinity($num)) { return $null }
        if ([Math]::Abs($num - [Math]::Truncate($num)) -lt 1e-9 -and [Math]::Abs($num) -lt 1e15) {
            return [int64][Math]::Round($num)
        }
        return [Math]::Round($num, 10)
    } catch {}
    return $null
}

# ============================================================================
#  Live currency  (fetched on demand, async, kept only in RAM)
# ============================================================================
function Rates-Fresh {
    return ($null -ne $script:Rates -and ((Get-Date) - $script:RatesTime) -lt $script:RatesTTL)
}
function Norm-Cur([string]$t) {
    $t = $t.Trim().ToLower()
    if ($script:SymMap.ContainsKey($t)) { return $script:SymMap[$t] }
    $u = $t.ToUpper()
    if ($u.Length -eq 3 -and $script:KnownCur.Contains($u)) { return $u }
    return $null
}
function Convert-Cur($amt, [string]$src, [string]$tgt) {
    $r = $script:Rates
    if (-not $r -or -not $r.ContainsKey($src) -or -not $r.ContainsKey($tgt)) { return $null }
    $usd = [double]$amt / [double]$r[$src]      # API base = USD, rate = units per 1 USD
    return $usd * [double]$r[$tgt]
}
function Start-RatesFetch {
    if ($script:FetchInProgress) { return }
    $script:FetchInProgress = $true
    $script:RatesShared['done'] = $false
    $script:RatesShared['ok']   = $false
    try {
        $script:RatesPS = [powershell]::Create()
        $script:RatesPS.RunspacePool = (Get-Pool)
        [void]$script:RatesPS.AddScript({
            param($shared)
            try {
                [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
                $r = Invoke-RestMethod -Uri 'https://open.er-api.com/v6/latest/USD' -TimeoutSec 8
                if ($r.result -eq 'success') {
                    $h = @{}
                    foreach ($p in $r.rates.PSObject.Properties) { $h[$p.Name] = [double]$p.Value }
                    $shared['rates'] = $h
                    $shared['ok'] = $true
                }
            } catch { $shared['ok'] = $false }
            finally { $shared['done'] = $true }
        })
        [void]$script:RatesPS.AddArgument($script:RatesShared)
        [void]$script:RatesPS.BeginInvoke()
        $script:RatesPoll.Start()
    } catch {
        $script:FetchInProgress = $false
    }
}
function Try-Currency([string]$q) {
    $q = $q.Trim()
    if ($q -notmatch '\d') { return $null }
    $m = [regex]::Match($q,
        '^\s*([\d]+(?:[.,]\d{1,6})?)\s*([\p{L}€$£¥]{1,4})(?:\s*(?:to|in|na|do|->|=>)\s*([\p{L}€$£¥]{1,4}))?\s*$',
        [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if (-not $m.Success) { return $null }

    $src = Norm-Cur $m.Groups[2].Value
    if (-not $src) { return $null }
    $tgt = if ($m.Groups[3].Success) { Norm-Cur $m.Groups[3].Value } else { $null }
    if ($m.Groups[3].Success -and -not $tgt) { return $null }
    $amt = [double]($m.Groups[1].Value.Replace(',', '.'))

    if (-not (Rates-Fresh)) {
        Start-RatesFetch
        if (-not $script:Rates) {
            return ,(New-InfoItem 'Fetching live rates...' "$amt $src  (live from the internet)")
        }
        # have older rates -> show them now, the background refresh will update
    }

    $list = New-Object System.Collections.Generic.List[object]
    if ($tgt) {
        $v = Convert-Cur $amt $src $tgt
        if ($null -ne $v) { $list.Add((New-ConvItem $amt $src $v $tgt)) }
    } else {
        foreach ($t in @('CZK','EUR','USD','GBP')) {
            if ($list.Count -ge 3) { break }
            if ($t -eq $src) { continue }
            $v = Convert-Cur $amt $src $t
            if ($null -ne $v) { $list.Add((New-ConvItem $amt $src $v $t)) }
        }
    }
    if ($list.Count -eq 0) { return $null }
    return ,$list.ToArray()
}

# ============================================================================
#  Calculator on steroids — units, percentages, dates (all offline/instant)
# ============================================================================
function Inv($v)        { return ([Math]::Round([double]$v, 6)).ToString([Globalization.CultureInfo]::InvariantCulture) }
function Format-Num($v) { return ('{0:0.######}' -f [double]$v) }

function New-CalcItem([string]$name, [string]$sub, [string]$target) {
    $it = New-Object SpotItem
    $it.Name = $name; $it.Subtitle = $sub; $it.Kind = 'conv'; $it.Target = $target
    $it.Icon = Get-FileIcon "$env:WINDIR\System32\calc.exe"
    return $it
}

function Convert-Temp($amt, [string]$u1, [string]$u2) {
    $u1 = $u1.TrimStart([char]0x00B0); $u2 = $u2.TrimStart([char]0x00B0)
    $c = switch ($u1) { 'c' { $amt } 'f' { ($amt - 32) * 5 / 9 } 'k' { $amt - 273.15 } default { $null } }
    if ($null -eq $c) { return $null }
    $r = switch ($u2) { 'c' { $c } 'f' { $c * 9 / 5 + 32 } 'k' { $c + 273.15 } default { $null } }
    return $r
}

function Try-Units([string]$q) {
    $m = [regex]::Match($q, '^\s*(-?[\d]+(?:[.,]\d+)?)\s*([\p{L}' + [char]0x00B0 + '/]{1,12})\s*(?:to|in|na|do|->|=>)\s*([\p{L}' + [char]0x00B0 + '/]{1,12})\s*$',
        [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if (-not $m.Success) { return $null }
    $amt = [double]($m.Groups[1].Value.Replace(',', '.'))
    $u1 = $m.Groups[2].Value.ToLower(); $u2 = $m.Groups[3].Value.ToLower()

    $t1 = $u1.TrimStart([char]0x00B0); $t2 = $u2.TrimStart([char]0x00B0)
    if (@('c','f','k') -contains $t1 -and @('c','f','k') -contains $t2) {
        $v = Convert-Temp $amt $t1 $t2
        if ($null -eq $v) { return $null }
        return (New-CalcItem ("$(Format-Num $v) " + [char]0x00B0 + $t2.ToUpper()) `
                             ("$amt " + [char]0x00B0 + "$($t1.ToUpper()) = $(Format-Num $v) " + [char]0x00B0 + "$($t2.ToUpper())   (Enter to copy)") `
                             (Inv $v))
    }
    foreach ($cat in $script:UnitCats) {
        if ($cat.Units.ContainsKey($u1) -and $cat.Units.ContainsKey($u2)) {
            $v = $amt * $cat.Units[$u1] / $cat.Units[$u2]
            return (New-CalcItem "$(Format-Num $v) $u2" "$amt $u1 = $(Format-Num $v) $u2   ($($cat.Name), Enter = kopírovat)" (Inv $v))
        }
    }
    return $null
}

function Try-Percent([string]$q) {
    $m = [regex]::Match($q, '^\s*([\d]+(?:[.,]\d+)?)\s*%\s*(?:z|ze|of|from)\s+([\d]+(?:[.,]\d+)?)\s*$',
        [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if (-not $m.Success) { return $null }
    $p = [double]($m.Groups[1].Value.Replace(',', '.'))
    $base = [double]($m.Groups[2].Value.Replace(',', '.'))
    $v = $base * $p / 100
    return (New-CalcItem "$(Format-Num $v)" "$($m.Groups[1].Value)% of $($m.Groups[2].Value)   (Enter to copy)" (Inv $v))
}

function Try-Date([string]$q) {
    $m = [regex]::Match($q, '^\s*(dnes|today|te[dď]|now|z[ií]tra|tomorrow|v[cč]era|yesterday)\s*([\+\-])\s*(\d+)\s*(\p{L}+)\s*$',
        [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if (-not $m.Success) { return $null }
    $b0 = $m.Groups[1].Value.ToLower()
    $base = (Get-Date).Date
    if ($b0 -match '^z[ií]tra$|^tomorrow$') { $base = $base.AddDays(1) }
    elseif ($b0 -match '^v[cč]era$|^yesterday$') { $base = $base.AddDays(-1) }
    $n = [int]$m.Groups[3].Value
    if ($m.Groups[2].Value -eq '-') { $n = -$n }
    $unit = $m.Groups[4].Value.ToLower()
    $d = $null
    switch -Regex ($unit) {
        '^(den|dny|dn[ií]|dn[uů]|day|days)$'                    { $d = $base.AddDays($n); break }
        '^(t[yý]den|t[yý]dny|t[yý]dn[uů]|week|weeks)$'          { $d = $base.AddDays($n * 7); break }
        '^(m[eě]s[ií]c|m[eě]s[ií]ce|m[eě]s[ií]c[uů]|month|months)$' { $d = $base.AddMonths($n); break }
        '^(rok|roky|rok[uů]|let|year|years)$'                   { $d = $base.AddYears($n); break }
        default { $d = $null }
    }
    if (-not $d) { return $null }
    $en = [Globalization.CultureInfo]::GetCultureInfo('en-US')
    $disp = $d.ToString('dddd, MMMM d, yyyy', $en)
    return (New-CalcItem $disp "$q   (Enter to copy)" ($d.ToString('yyyy-MM-dd')))
}

# ============================================================================
#  Time calculator — days / hours / minutes / seconds
#    90 min to h  ·  3 days in hours  ·  2h 30m + 45 min  ·  1:30 + 2:45
#    17:45 - 9:30  ·  1h 20m * 3  ·  2 h / 3  ·  1d 4h 30m 15s  ·  now + 90 min
# ============================================================================
$script:TimeUnitSec = @{}
foreach ($pair in @(
    @(0.001,  'ms msec millisecond milliseconds milisekunda milisekundy milisekund'),
    @(1,      's sec secs second seconds sek sekunda sekundy sekund sekundu vteřina vteřiny vteřin vteřinu'),
    @(60,     'm min mins minute minutes minuta minuty minut minutu'),
    @(3600,   'h hr hrs hour hours hod hodina hodiny hodin hodinu'),
    @(86400,  'd day days den dny dní dni dnů dnu'),
    @(604800, 'w wk wks week weeks týden týdny týdnů týdnu tyden tydny tydnu')
)) { foreach ($n in $pair[1].Split(' ')) { $script:TimeUnitSec[$n] = [double]$pair[0] } }
$script:TimeTokenRx = New-Object System.Text.RegularExpressions.Regex(
    '\G\s*(?:(?<clock>\d{1,3}:\d{1,2}(?::\d{1,2})?)(?![\d:])|(?<num>\d+(?:[.,]\d+)?)\s*(?<unit>\p{L}+)?|(?<op>[+\-*/×])|(?<and>and|a|,)(?=\s))')

function Get-TimeWord([double]$unitSec, [double]$value) {
    $one = ([Math]::Abs($value) -eq 1)
    switch ($unitSec) {
        0.001  { if ($one) { return 'millisecond' } else { return 'milliseconds' } }
        1      { if ($one) { return 'second' } else { return 'seconds' } }
        60     { if ($one) { return 'minute' } else { return 'minutes' } }
        3600   { if ($one) { return 'hour' } else { return 'hours' } }
        86400  { if ($one) { return 'day' } else { return 'days' } }
        604800 { if ($one) { return 'week' } else { return 'weeks' } }
    }
    return ''
}
# 93784.5 -> "1 d 2 h 3 min 4.5 s"
function Format-Duration([double]$sec) {
    $neg = $sec -lt 0
    $ms = [int64][Math]::Round([Math]::Abs($sec) * 1000)
    $d = [int64][Math]::Floor($ms / 86400000); $ms -= $d * 86400000
    $h = [int64][Math]::Floor($ms / 3600000);  $ms -= $h * 3600000
    $m = [int64][Math]::Floor($ms / 60000);    $ms -= $m * 60000
    $s = $ms / 1000.0
    $parts = @()
    if ($d -gt 0) { $parts += "$d d" }
    if ($h -gt 0) { $parts += "$h h" }
    if ($m -gt 0) { $parts += "$m min" }
    if ($s -gt 0 -or $parts.Count -eq 0) { $parts += "$(Format-Num $s) s" }
    return ($(if ($neg) { '-' } else { '' })) + ($parts -join ' ')
}
# 9900 -> "2:45", 9915 -> "2:45:15" (hours may exceed 24)
function Format-Clock([double]$sec) {
    $neg = $sec -lt 0
    $t = [int64][Math]::Round([Math]::Abs($sec))
    $h = [int64][Math]::Floor($t / 3600); $t -= $h * 3600
    $m = [int64][Math]::Floor($t / 60);   $t -= $m * 60
    $txt = if ($t -gt 0) { '{0}:{1:00}:{2:00}' -f $h, $m, $t } else { '{0}:{1:00}' -f $h, $m }
    return ($(if ($neg) { '-' } else { '' })) + $txt
}

function Try-Time([string]$q) {
    $orig = $q.Trim()
    $s = $orig.ToLower()
    if ($s.Length -lt 2 -or $s -notmatch '\d') { return $null }

    # "now + 90 min" / "teď - 2h 15m"  ->  a clock time
    $useNow = $false; $nowSign = '+'
    $mn = [regex]::Match($s, '^(?:now|te[dď]|nyn[ií])\s*([+\-])\s*(.+)$')
    if ($mn.Success) {
        if (Try-Date $orig) { return $null }          # whole days are handled by the date calculator
        $useNow = $true; $nowSign = $mn.Groups[1].Value; $s = $mn.Groups[2].Value.Trim()
    }

    # optional target unit: "... to h" / "... in minutes" / "... na hodiny"
    $target = $null
    $mt = [regex]::Match($s, '^(.+?)\s+(?:to|in|na|do|v|ve|->|=>)\s+(\p{L}+)$')
    if ($mt.Success) {
        if ($useNow) { return $null }
        $tu = $mt.Groups[2].Value
        if (-not $script:TimeUnitSec.ContainsKey($tu)) { return $null }
        $target = $script:TimeUnitSec[$tu]; $s = $mt.Groups[1].Value.Trim()
    }

    # ---- tokenize ----
    $tokens = @(); $pos = 0
    while ($pos -lt $s.Length) {
        $m = $script:TimeTokenRx.Match($s, $pos)
        if (-not $m.Success -or $m.Length -eq 0) {
            if ($s.Substring($pos).Trim().Length -eq 0) { break }
            return $null
        }
        $pos += $m.Length
        if ($m.Groups['clock'].Success) {
            $cp = $m.Groups['clock'].Value.Split(':')
            $ch = [double]$cp[0]; $cm = [double]$cp[1]; $cs = if ($cp.Count -gt 2) { [double]$cp[2] } else { 0 }
            if ($cm -ge 60 -or $cs -ge 60) { return $null }
            $tokens += ,@{ T = 'dur'; V = $ch * 3600 + $cm * 60 + $cs; Unit = ':'; Clock = $true }
        } elseif ($m.Groups['num'].Success) {
            $n = [double]::Parse($m.Groups['num'].Value.Replace(',', '.'), [Globalization.CultureInfo]::InvariantCulture)
            if ($m.Groups['unit'].Success) {
                $u = $m.Groups['unit'].Value
                if (-not $script:TimeUnitSec.ContainsKey($u)) { return $null }
                $tokens += ,@{ T = 'dur'; V = $n * $script:TimeUnitSec[$u]; Unit = $u; Clock = $false }
            } else {
                $tokens += ,@{ T = 'num'; V = $n }
            }
        } elseif ($m.Groups['op'].Success) {
            $op = $m.Groups['op'].Value; if ($op -eq '×') { $op = '*' }
            $tokens += ,@{ T = 'op'; V = $op }
        } else {
            $tokens += ,@{ T = 'and' }
        }
    }
    if ($tokens.Count -eq 0) { return $null }

    # ---- group "2h 30m" / "2 hodiny a 30 minut" into one term; split by operators ----
    $terms = @(); $ops = @(); $i = 0; $expectOperand = $true
    while ($i -lt $tokens.Count) {
        $tk = $tokens[$i]
        if ($expectOperand) {
            if ($tk.T -eq 'dur') {
                $sum = $tk.V; $parts = 1; $clock = $tk.Clock; $units = @($tk.Unit); $i++
                while ($i -lt $tokens.Count -and -not $clock) {
                    $nx = $tokens[$i]
                    if ($nx.T -eq 'and' -and ($i + 1) -lt $tokens.Count -and $tokens[$i + 1].T -eq 'dur' -and -not $tokens[$i + 1].Clock) { $i++; continue }
                    if ($nx.T -ne 'dur' -or $nx.Clock) { break }
                    $sum += $nx.V; $parts++; $units += $nx.Unit; $i++
                }
                $terms += ,@{ T = 'dur'; V = $sum; Parts = $parts; Clock = $clock; Units = $units }
            } elseif ($tk.T -eq 'num') {
                $terms += ,@{ T = 'num'; V = $tk.V }; $i++
            } else { return $null }
            $expectOperand = $false
        } else {
            if ($tk.T -ne 'op') { return $null }
            $ops += $tk.V; $i++; $expectOperand = $true
        }
    }
    if ($expectOperand) { return $null }               # dangling operator

    # "100 m" alone is metres, not minutes: need at least one unambiguous time term
    $clear = $false; $anyClock = $false
    foreach ($t in $terms) {
        if ($t.T -ne 'dur') { continue }
        if ($t.Clock) { $anyClock = $true; $clear = $true }
        elseif ($t.Parts -gt 1 -or @($t.Units | Where-Object { $_ -ne 'm' }).Count -gt 0) { $clear = $true }
    }
    if (-not $clear -and -not $target) { return $null }
    # a bare "14:30" is just a time of day — nothing to calculate
    if ($ops.Count -eq 0 -and -not $target -and -not $useNow -and $terms[0].Clock) { return $null }

    # ---- evaluate: * and / bind to the neighbouring term, then + / - left to right ----
    $cur = @{ V = $terms[0].V; Dur = ($terms[0].T -eq 'dur') }
    $sums = @(); $addOps = @()
    for ($k = 0; $k -lt $ops.Count; $k++) {
        $op = $ops[$k]; $nx = $terms[$k + 1]; $nd = ($nx.T -eq 'dur')
        if ($op -eq '*') {
            if ($cur.Dur -and $nd) { return $null }
            $cur = @{ V = $cur.V * $nx.V; Dur = ($cur.Dur -or $nd) }
        } elseif ($op -eq '/') {
            if ($nd -or $nx.V -eq 0) { return $null }
            $cur = @{ V = $cur.V / $nx.V; Dur = $cur.Dur }
        } else {
            $sums += ,$cur; $addOps += $op
            $cur = @{ V = $nx.V; Dur = $nd }
        }
    }
    $sums += ,$cur
    foreach ($x in $sums) { if (-not $x.Dur) { return $null } }   # "2h + 3" is meaningless
    $total = [double]$sums[0].V
    for ($k = 0; $k -lt $addOps.Count; $k++) {
        if ($addOps[$k] -eq '+') { $total += $sums[$k + 1].V } else { $total -= $sums[$k + 1].V }
    }
    if ([double]::IsNaN($total) -or [double]::IsInfinity($total) -or [Math]::Abs($total) -gt 3.2e9) { return $null }

    $items = @()
    $en = [Globalization.CultureInfo]::GetCultureInfo('en-US')

    if ($useNow) {
        $delta = if ($nowSign -eq '-') { -$total } else { $total }
        $now = Get-Date
        $dt = $now.AddSeconds($delta)
        $name = if ($dt.Date -eq $now.Date) { $dt.ToString('HH:mm', $en) } else { $dt.ToString('ddd d MMM, HH:mm', $en) }
        $sub = "now $nowSign $(Format-Duration $total)  =  $($dt.ToString('dddd, MMMM d, yyyy  HH:mm', $en))   (Enter to copy)"
        $items += (New-CalcItem $name $sub ($dt.ToString('yyyy-MM-dd HH:mm')))
        return ,$items
    }

    $bd = Format-Duration $total
    if ($target) {
        $v = $total / $target
        $items += (New-CalcItem "$(Format-Num $v) $(Get-TimeWord $target $v)" "$orig  =  $bd   (Enter to copy)" (Inv $v))
        return ,$items
    }

    if ($anyClock) {
        $clk = Format-Clock $total
        $items += (New-CalcItem $clk "$orig  =  $bd   (Enter to copy)" $clk)
    } else {
        $items += (New-CalcItem $bd "$orig  =  $bd   (Enter to copy)" $bd)
    }
    # handy conversions underneath ("150 minutes", "9000 seconds"...)
    $abs = [Math]::Abs($total)
    $conv = if ($abs -ge 86400) { @(86400, 3600) } elseif ($abs -ge 3600) { @(3600, 60) } elseif ($abs -ge 60) { @(60, 1) } else { @() }
    $abbr = @{ 86400 = 'd'; 3600 = 'h'; 60 = 'min'; 1 = 's' }
    foreach ($u in $conv) {
        $v = $total / $u
        if ($bd -eq "$(Format-Num $v) $($abbr[$u])") { continue }   # would just repeat the main result
        $items += (New-CalcItem "$(Format-Num $v) $(Get-TimeWord $u $v)" "in $(Get-TimeWord $u 2)   (Enter to copy)" (Inv $v))
    }
    return ,$items
}

# ============================================================================
#  Online features — weather, translate, crypto, stocks (async, RAM-cached)
# ============================================================================
function New-AsyncItem([string]$name, [string]$sub, [string]$kind, [string]$target) {
    $it = New-Object SpotItem
    $it.Name = $name; $it.Subtitle = $sub; $it.Kind = $kind; $it.Target = $target
    $it.Icon = Get-GenericIcon
    return $it
}

# All online lookups share ONE small runspace pool (opened on first use). Creating a
# fresh runspace per lookup cost ~15 MB + 100 ms CPU each and memory kept climbing.
$script:Pool = $null
function Get-Pool {
    if (-not $script:Pool) {
        $iss = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault2()
        $script:Pool = [runspacefactory]::CreateRunspacePool(1, 3, $iss, $Host)
        $script:Pool.ThreadOptions = [System.Management.Automation.Runspaces.PSThreadOptions]::ReuseThread
        $script:Pool.Open()
    }
    return $script:Pool
}

# Returns @{ Status='ready'|'loading'|'empty'; Value=<string> }. Never blocks.
function Async-Get([string]$key, [scriptblock]$sb, $argv, [int]$ttl) {
    if ($script:Async.ContainsKey($key)) {
        $c = $script:Async[$key]
        if (((Get-Date) - $c.Time).TotalSeconds -lt $ttl) {
            if ([string]::IsNullOrWhiteSpace($c.Value)) { return [pscustomobject]@{ Status='empty';  Value=$null } }
            return [pscustomobject]@{ Status='ready'; Value=$c.Value }
        }
    }
    if ($script:AsyncJobs | Where-Object { $_.Key -eq $key }) { return [pscustomobject]@{ Status='loading'; Value=$null } }
    try {
        $ps = [powershell]::Create(); $ps.RunspacePool = (Get-Pool)
        [void]$ps.AddScript($sb.ToString())
        foreach ($a in @($argv)) { [void]$ps.AddArgument($a) }
        $h = $ps.BeginInvoke()
        $script:AsyncJobs += [pscustomobject]@{ Key=$key; PS=$ps; RS=$null; Handle=$h }
        $script:AsyncPoll.Start()
    } catch {}
    return [pscustomobject]@{ Status='loading'; Value=$null }
}

function Get-WeatherItem([string]$city) {
    $r = Async-Get ("weather:" + $city.ToLower()) $script:SbWeather @($city) 600
    switch ($r.Status) {
        'ready'   { return (New-AsyncItem $r.Value 'Weather - Open-Meteo' 'info' $null) }
        'empty'   { return (New-AsyncItem "City `"$city`" not found" 'Try another name' 'info' $null) }
        default   { return (New-AsyncItem "Getting weather for `"$city`"..." 'Open-Meteo' 'info' $null) }
    }
}
function Get-TranslateItem([string]$rest) {
    $lang = [string]$script:Config.TranslateTo; if (-not $lang) { $lang = 'en' }
    $text = $rest
    $mm = [regex]::Match($rest, '^(.*\S)\s+(?:to|do|na)\s+([a-zA-Z]{2})$', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if ($mm.Success) { $text = $mm.Groups[1].Value.Trim(); $lang = $mm.Groups[2].Value.ToLower() }
    if (-not $text) { return (New-AsyncItem 'Translate' 'Type: tr <text> to <lang>' 'info' $null) }
    $r = Async-Get ("tr:$lang`:" + $text.ToLower()) $script:SbTranslate @($text, $lang) 3600
    switch ($r.Status) {
        'ready'   { return (New-AsyncItem $r.Value "translation -> $($lang.ToUpper())   (Enter to copy)" 'conv' $r.Value) }
        'empty'   { return (New-AsyncItem "Translation failed" "`"$text`" -> $($lang.ToUpper())" 'info' $null) }
        default   { return (New-AsyncItem "Translating `"$text`" -> $($lang.ToUpper())..." 'Google Translate' 'info' $null) }
    }
}
function Get-PriceItem([string]$q) {
    $k = $q.Trim().ToLower()
    if ($k -match '\s') { return $null }
    if ($script:Crypto.ContainsKey($k)) {
        $r = Async-Get ("crypto:$k") $script:SbCrypto @($script:Crypto[$k], $k) 60
        switch ($r.Status) {
            'ready'   { return (New-AsyncItem $r.Value 'Crypto - CoinGecko' 'info' $null) }
            'loading' { return (New-AsyncItem "Getting $($k.ToUpper()) price..." 'CoinGecko' 'info' $null) }
            default   { return $null }
        }
    }
    if ($k -match '^[a-z]{2,5}$') {
        # don't hit the stock API while the user is just typing an app name
        if ([HaloSearch]::AnyPrefix($k)) { return $null }
        $r = Async-Get ("stock:$k") $script:SbStock @($k) 60
        switch ($r.Status) {
            'ready'   { return (New-AsyncItem $r.Value 'Stock - Yahoo Finance' 'info' $null) }
            'loading' { return $null }   # don't flash a loader for every short word
            default   { return $null }
        }
    }
    return $null
}
function Get-DefineItem([string]$word) {
    $r = Async-Get ("def:" + $word.ToLower()) $script:SbDefine @($word) 86400
    switch ($r.Status) {
        'ready'   { return (New-AsyncItem $r.Value "Definition (EN) - Enter to copy" 'conv' $r.Value) }
        'empty'   { return (New-AsyncItem "No definition for `"$word`"" 'Dictionary is English only' 'info' $null) }
        default   { return (New-AsyncItem "Looking up `"$word`"..." 'dictionaryapi.dev' 'info' $null) }
    }
}
# The Windows Search query only starts once typing pauses (FileTimer) — not on every
# keystroke. Rows for a finished query are built once and reused (stable objects =>
# the list doesn't rebuild when other lookups land).
$script:FileItems   = @{}
$script:FilePendingQ = $null
$script:FileTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:FileTimer.Interval = [TimeSpan]::FromMilliseconds(200)
$script:FileTimer.Add_Tick({
    $script:FileTimer.Stop()
    try {
        $q = $script:FilePendingQ; $script:FilePendingQ = $null
        if ($q -and $script:IsOpen -and $script:Search.Text.Trim() -eq $q) {
            [void](Async-Get ("files:" + $q.ToLower()) $script:SbFiles @($q, [int]$script:Config.MaxFiles) 45)
        }
    } catch {}
})
function Get-FileResults([string]$q) {
    if (-not $script:Config.EnableFiles -or $q.Length -lt 3) { return @() }
    $key = "files:" + $q.ToLower()
    $c = $script:Async[$key]
    if (-not $c -or ((Get-Date) - $c.Time).TotalSeconds -ge 45) {
        if (-not ($script:AsyncJobs | Where-Object { $_.Key -eq $key })) {
            $script:FilePendingQ = $q; $script:FileTimer.Stop(); $script:FileTimer.Start()
        }
        return @()
    }
    if ([string]::IsNullOrWhiteSpace($c.Value)) { return @() }
    $hit = $script:FileItems[$key]
    if ($hit -and [object]::ReferenceEquals($hit.Value, $c.Value)) { return ,$hit.Items }
    $items = @()
    foreach ($line in ($c.Value -split "`n")) {
        $parts = $line -split "`t", 2
        if ($parts.Count -lt 2) { continue }
        $path = $parts[1]
        $it = New-Object SpotItem
        $it.Name = $parts[0]
        $it.Subtitle = (Split-Path $path -Parent)
        $it.Kind = 'file'; $it.Launch = 'exe'; $it.Target = $path
        $it.Icon = Get-ExtIcon $path
        [HaloShell]::IconInto($it, $path, $script:RowIconPx)        # crisp icon replaces the placeholder
        $items += $it
    }
    if ($script:FileItems.Count -gt 40) { $script:FileItems.Clear() }
    if ($items.Count -eq 0) { return }
    $script:FileItems[$key] = @{ Value = $c.Value; Items = $items }
    return ,$items
}
function Get-ContactResults([string]$q) {
    if (-not $script:Config.EnableContacts -or $script:Contacts.Count -eq 0 -or $q.Length -lt 2) { return @() }
    $ql = $q.ToLower()
    $items = New-Object System.Collections.Generic.List[object]
    foreach ($c in $script:Contacts) {
        if ($c.NameLower.Contains($ql) -or $c.Email.ToLower().Contains($ql)) {
            $it = New-Object SpotItem
            $it.Name = $c.Name
            $it.Subtitle = "$($c.Email)  -  Enter to email"
            $it.Kind = 'contact'; $it.Target = "mailto:$($c.Email)"
            $it.Icon = Get-GenericIcon
            $items.Add($it)
            if ($items.Count -ge 4) { break }
        }
    }
    if ($items.Count -eq 0) { return @() }
    return ,$items.ToArray()
}

# ============================================================================
#  Pinned favourites + clipboard history
# ============================================================================
function Load-Pins {
    if (Test-Path $script:PinFile) {
        try { return @((Get-Content $script:PinFile -Raw -ErrorAction Stop | ConvertFrom-Json)) | Where-Object { $_ } } catch {}
    }
    return @()
}
$script:Pins = Load-Pins
function Save-Pins {
    try { [System.IO.File]::WriteAllText($script:PinFile, (@($script:Pins) | ConvertTo-Json -Compress), [System.Text.UTF8Encoding]::new($false)) } catch {}
}
function Toggle-Pin([string]$name) {
    if (-not $name) { return }
    $k = $name.ToLower()
    if ($script:Pins -contains $k) { $script:Pins = @($script:Pins | Where-Object { $_ -ne $k }) }
    else { $script:Pins = @(@($k) + @($script:Pins)) }
    $script:RecCache = $null; $script:PvItem = $null
    Save-Pins
}

function Add-ClipEntry([string]$t) {
    if ([string]::IsNullOrWhiteSpace($t)) { return }
    if ($t.Length -gt 5000) { $t = $t.Substring(0, 5000) }
    $script:ClipHistory = @(@($t) + (@($script:ClipHistory) | Where-Object { $_ -ne $t }))
    if ($script:ClipHistory.Count -gt 30) { $script:ClipHistory = @($script:ClipHistory[0..29]) }
}
function Get-ClipItems([string]$filter) {
    $src = @($script:ClipHistory)
    if ($filter) { $src = @($src | Where-Object { $_ -like "*$filter*" }) }
    if (@($src).Count -eq 0) {
        return ,(New-InfoItem 'Clipboard is empty' 'Copy something (Ctrl+C), then type clip')
    }
    $list = New-Object System.Collections.Generic.List[object]
    foreach ($t in $src) {
        $oneLine = ($t -replace '\s+', ' ').Trim()
        if ($oneLine.Length -gt 90) { $oneLine = $oneLine.Substring(0, 90) + '…' }
        $it = New-Object SpotItem
        $it.Name = $oneLine
        $it.Subtitle = 'Clipboard - Enter to copy back'
        $it.Kind = 'conv'
        $it.Target = $t
        $it.Icon = Get-GenericIcon
        $list.Add($it)
    }
    return ,$list.ToArray()
}

# ============================================================================
#  Fuzzy / abbreviation matching
# ============================================================================
# Matching / ranking lives in the compiled HaloSearch class (see top of file):
# prefix 0, word start 1, substring 2, initials or one typo 3, subsequence 4, pinned -1.
function Update-SearchIndex {
    $ix = @($script:Index)
    [HaloSearch]::SetIndex([string[]]@($ix | ForEach-Object { $_.NameLower }),
                           [string[]]@($ix | ForEach-Object { [string]$_.Initials }),
                           [string[]]@($ix | ForEach-Object { $_.Name }))
}

# ============================================================================
#  Usage tracking + recommendations
# ============================================================================
function Load-Usage {
    if (Test-Path $script:UsageFile) {
        try {
            $h = @{}
            (Get-Content $script:UsageFile -Raw | ConvertFrom-Json).PSObject.Properties |
                ForEach-Object { $h[$_.Name] = [int]$_.Value }
            return $h
        } catch {}
    }
    return @{}
}
$script:Usage = Load-Usage

function Save-Usage {
    try { $script:Usage | ConvertTo-Json -Compress | Set-Content -Path $script:UsageFile -Encoding UTF8 } catch {}
}
function Bump-Usage([string]$name) {
    if (-not $name) { return }
    if ($script:Usage.ContainsKey($name)) { $script:Usage[$name]++ } else { $script:Usage[$name] = 1 }
    $script:RecCache = $null; $script:PvItem = $null
    Save-Usage
}
function Get-Recommendations {
    if ($script:RecCache) { return ,$script:RecCache }
    $result = New-Object System.Collections.Generic.List[object]
    $seen   = @{}
    # 1) pinned favourites first (in pin order)
    foreach ($pk in @($script:Pins)) {
        if ($seen.ContainsKey($pk)) { continue }
        $e = $script:IndexByName[$pk]
        if ($e) { $result.Add((New-AppItem $e)); $seen[$pk] = $true }
    }
    # 2) most-used apps
    foreach ($u in ($script:Usage.GetEnumerator() | Sort-Object Value -Descending)) {
        if ($result.Count -ge 8) { break }
        $k = $u.Name.ToLower()
        if ($seen.ContainsKey($k)) { continue }
        $e = $script:IndexByName[$k]
        if ($e) { $result.Add((New-AppItem $e)); $seen[$k] = $true }
    }
    # 3) sensible defaults to fill up
    foreach ($n in 'File Explorer','Settings','Task Manager','Control Panel','Command Prompt') {
        if ($result.Count -ge 6) { break }
        $k = $n.ToLower()
        if ($seen.ContainsKey($k)) { continue }
        $e = $script:IndexByName[$k]
        if ($e) { $result.Add((New-AppItem $e)); $seen[$k] = $true }
    }
    $script:RecCache = $result.ToArray()
    return ,$script:RecCache
}

# ============================================================================
#  Search
# ============================================================================
# Scoped modes opened from the round buttons (or Ctrl+1..4): Apps / Files / Notes / Clipboard.
$script:Mode = $null
$script:AppsAZ = $null
function Get-ModeResults([string]$q) {
    switch ($script:Mode) {
        'apps' {
            if (-not $q) {
                if (-not $script:AppsAZ) { $script:AppsAZ = @($script:Index | Where-Object { $_.Sub -ne 'Windows setting' } | Sort-Object Name) }
                return ,@($script:AppsAZ | Select-Object -First 60 | ForEach-Object { New-AppItem $_ })
            }
            $r = [HaloSearch]::Rank($q.ToLower(), [string[]]@($script:Pins), 30)
            $list = @(for ($k = 0; $k -lt $r.Length; $k += 2) { New-AppItem $script:Index[$r[$k]] })
            if ($list.Count -eq 0) { return ,@(New-InfoItem 'No apps found' "Nothing matches `"$q`"") }
            return ,$list
        }
        'files' {
            if ($q.Length -lt 3) { return ,@(New-InfoItem 'Search your files' 'Type at least 3 letters') }
            $f = @(Get-FileResults $q)
            if ($f.Count -gt 0) { return ,$f }
            $key = 'files:' + $q.ToLower()
            $busy = ($script:FilePendingQ -eq $q) -or ($script:AsyncJobs | Where-Object { $_.Key -eq $key })
            if ($busy) { return ,@(New-InfoItem ('Searching files' + [char]0x2026) "`"$q`"") }
            return ,@(New-InfoItem 'No files found' "Nothing matches `"$q`"")
        }
        'notes' {
            Ensure-Notes
            if (-not $q) { return ,@(Get-NoteCommandResults 'notes') }
            $list = @()
            foreach ($n in [HaloNotes]::Query($q, $null, 'updated')) { if (-not $n.IsNew) { $list += (New-NoteResult $n) } }
            $list += (New-NoteNewResult $q)
            return ,$list
        }
        'clip' { return ,@(Get-ClipItems $q) }
    }
    return @()
}
function Get-Results([string]$q) {
    $q = $q.Trim()
    if ($script:Mode) { return ,@(Get-ModeResults $q) }
    if (-not $q) { return @() }      # idle = just the search bar (like Spotlight), no suggestions

    # provider prefix: "yt cats", "wiki einstein", "gh repo", "maps praha"
    $pm = [regex]::Match($q, '^(\w{1,4})\s+(.+)$')
    if ($pm.Success) {
        $key = $pm.Groups[1].Value.ToLower()
        $p = $script:Providers | Where-Object { $_.Key -eq $key } | Select-Object -First 1
        if ($p) { return ,(New-SearchItem $p.Name $p.Url $pm.Groups[2].Value.Trim()) }
    }

    # weather: "weather london" / "počasí praha"
    if ($script:Config.EnableWeather) {
        $wm = [regex]::Match($q, '^(?:weather|po[cč]as[ií])\s+(.+)$', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if ($wm.Success) { return ,(Get-WeatherItem $wm.Groups[1].Value.Trim()) }
    }

    # translate: "tr hello to cs"
    if ($script:Config.EnableTranslate) {
        $tm = [regex]::Match($q, '^tr\s+(.+)$', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if ($tm.Success) { return ,(Get-TranslateItem $tm.Groups[1].Value.Trim()) }
    }

    # clipboard history: "clip" or "clip <filter>"
    if ($script:Config.EnableClipboard) {
        $clm = [regex]::Match($q, '^clip(?:board)?\b\s*(.*)$', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if ($clm.Success) { return ,(@(Get-ClipItems $clm.Groups[1].Value.Trim())) }
    }

    # notes: "n <text>" quick note, "notes" all notes, "#tag" notes with that tag
    if ($script:Config.EnableNotes) {
        $nc = Get-NoteCommandResults $q
        if ($null -ne $nc) { return ,$nc }
    }

    # dictionary definition: "def serendipity"
    if ($script:Config.EnableDictionary) {
        $dm = [regex]::Match($q, '^def(?:ine)?\s+(.+)$', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if ($dm.Success) { return ,(Get-DefineItem $dm.Groups[1].Value.Trim()) }
    }

    # fuzzy / abbreviation app matching (pinned favourites get boosted to the very top)
    $ql = $q.ToLower()
    $top = @()
    if ($script:Config.EnableApps) {
        $r = [HaloSearch]::Rank($ql, [string[]]@($script:Pins), 8)
        $top = @(for ($k = 0; $k -lt $r.Length; $k += 2) { @{ A = $script:Index[$r[$k]]; S = $r[$k + 1] } })
    }

    # Strong app matches (query is a prefix / whole word of the name) go to the very top;
    # weaker fuzzy matches stay below the calculator/currency/etc. results.
    $strong = @($top | Where-Object { $_.S -le 1 })
    $weak   = @($top | Where-Object { $_.S -ge 2 })

    $list = New-Object System.Collections.Generic.List[object]
    foreach ($t in $strong) { $list.Add((New-AppItem $t.A)) }
    if ($script:Config.EnableCalculator) {
        $m  = Try-Math $q;     if ($null -ne $m) { $list.Add((New-MathItem $q $m)) }
        $tm = Try-Time $q;     if ($tm) { foreach ($x in @($tm)) { $list.Add($x) } }
        $u  = Try-Units $q;    if ($u)  { $list.Add($u) }
        $pc = Try-Percent $q;  if ($pc) { $list.Add($pc) }
        $dt = Try-Date $q;     if ($dt) { $list.Add($dt) }
    }
    if ($script:Config.EnableFinance) {
        $c  = Try-Currency $q; if ($c)  { foreach ($x in $c) { $list.Add($x) } }
        $pr = Get-PriceItem $q; if ($pr) { $list.Add($pr) }
    }
    if ($script:Config.EnableNotes) { foreach ($nt in @(Get-NoteSearchResults $q)) { $list.Add($nt) } }
    foreach ($cn in @(Get-ContactResults $q)) { $list.Add($cn) }
    foreach ($fl in @(Get-FileResults $q))    { $list.Add($fl) }
    foreach ($t in $weak) { $list.Add((New-AppItem $t.A)) }
    if ($script:Config.EnableWeb) {
        foreach ($p in $script:DefaultSearch) { $list.Add((Get-WebItem $p.Name $p.Url $q)) }
    }
    return ,$list.ToArray()
}

$script:ResultsOC = New-Object 'System.Collections.ObjectModel.ObservableCollection[object]'
function Sync-Results($items) {
    $oc = $script:ResultsOC
    if (-not [object]::ReferenceEquals($script:Results.ItemsSource, $oc)) { $oc.Clear(); $script:Results.ItemsSource = $oc }
    for ($i = 0; $i -lt $items.Count; $i++) {
        $want = $items[$i]
        if ($i -lt $oc.Count -and [object]::ReferenceEquals($oc[$i], $want)) { continue }
        $j = -1
        for ($k = $i + 1; $k -lt $oc.Count; $k++) { if ([object]::ReferenceEquals($oc[$k], $want)) { $j = $k; break } }
        if ($j -ge 0) { $oc.Move($j, $i) } else { $oc.Insert($i, $want) }
    }
    while ($oc.Count -gt $items.Count) { $oc.RemoveAt($oc.Count - 1) }
}

# Category of a result row (drives the chips row: Apps · Files · Notes · Answers · Web ...).
function Get-Category($it) {
    switch ($it.Kind) {
        'app'     { if ($it.Subtitle -eq 'Windows setting') { return 'Settings' } else { return 'Apps' } }
        'file'    { return 'Files' }
        'web'     { return 'Web' }
        'contact' { return 'Contacts' }
        'conv'    { if (([string]$it.Subtitle) -like 'Clipboard*') { return 'Clipboard' } else { return 'Answers' } }
        default   { if (([string]$it.Kind) -like 'note*') { return 'Notes' } else { return 'Answers' } }
    }
}
$script:CatFilter = $null
$script:ChipsShown = $false
$script:ChipsKey = $null
$script:ChipBrush = $null
function Update-Chips([string[]]$cats) {
    $show = ($cats.Count -ge 2 -and -not $script:Mode)
    $key = "$show|$($script:CatFilter)|" + (($cats | Select-Object -First 5) -join ',')
    if ($key -eq $script:ChipsKey) { return }          # nothing changed: keep the chips as they are
    $script:ChipsKey = $key
    if (-not $script:ChipBrush) {
        $script:ChipBrush = @{ On = (New-Brush $script:Theme.ChipOn); Off = (New-Brush $script:Theme.ChipBg); Edge = (New-Brush $script:Theme.KeyEdge)
                               Text = (New-Brush $script:Theme.Text); Sub = (New-Brush $script:Theme.Sub) }
    }
    $script:Chips.Children.Clear()
    $script:ChipsShown = $show
    $script:Chips.Visibility = if ($script:ChipsShown) { 'Visible' } else { 'Collapsed' }
    if (-not $script:ChipsShown) { return }
    foreach ($c in ($cats | Select-Object -First 5)) {
        $on = ($script:CatFilter -eq $c)
        $b = New-Object System.Windows.Controls.Border
        $b.CornerRadius = New-Object System.Windows.CornerRadius 9
        $b.Margin = New-Object System.Windows.Thickness 4, 0, 4, 0
        $b.Background = if ($on) { $script:ChipBrush.On } else { $script:ChipBrush.Off }
        $b.BorderBrush = $script:ChipBrush.Edge
        $b.BorderThickness = New-Object System.Windows.Thickness $script:Hair
        $b.Cursor = [System.Windows.Input.Cursors]::Hand
        $b.Tag = $c
        $tb = New-Object System.Windows.Controls.TextBlock
        $tb.Text = $c; $tb.FontSize = 13
        $tb.Foreground = if ($on) { $script:ChipBrush.Text } else { $script:ChipBrush.Sub }
        if ($on) { $tb.FontWeight = [System.Windows.FontWeights]::SemiBold }
        $tb.HorizontalAlignment = 'Center'; $tb.VerticalAlignment = 'Center'
        $b.Child = $tb
        $b.Add_MouseLeftButtonUp({ param($s, $e) $script:CatFilter = if ($script:CatFilter -eq $s.Tag) { $null } else { $s.Tag }; Update-Results; $script:Search.Focus() | Out-Null })
        [void]$script:Chips.Children.Add($b)
    }
}
# Inline completion of the top result:  typed "cla" + [ude] — Open   (-> accepts)
$script:GhostFull = $null
function Update-Ghost($top) {
    $q = $script:Search.Text
    $script:GhostFull = $null
    if ($q -and $top -and $top.Kind -in @('app', 'note') -and $script:Search.SelectionLength -eq 0 -and $script:Search.CaretIndex -eq $q.Length) {
        $name = [string]$top.Name
        if ($name.Length -gt $q.Length -and $name.StartsWith($q, [StringComparison]::CurrentCultureIgnoreCase)) {
            $script:GhostFull = $name
            $script:GhostAction.Text = [string][char]0x2014 + '  ' + $(if ($top.Kind -eq 'note') { 'Note' } else { 'Open' })
        }
    }
    Refresh-Ghost
}
function Refresh-Ghost {
    $q = $script:Search.Text
    $full = $script:GhostFull
    if (-not $full -or -not $q -or $q.Length -ge $full.Length -or -not $full.StartsWith($q, [StringComparison]::CurrentCultureIgnoreCase)) {
        $script:Ghost.Visibility = 'Collapsed'; return
    }
    $script:GhostText.Text = $full.Substring($q.Length)
    if (-not (Set-GhostPosition)) {
        # text box not measured for the new text yet: place it once the layout pass has run
        $script:Ghost.Visibility = 'Hidden'
        [void]$script:Window.Dispatcher.BeginInvoke([Action]{ if (Set-GhostPosition) { } else { $script:Ghost.Visibility = 'Collapsed' } }, [System.Windows.Threading.DispatcherPriority]::Loaded)
    }
}
function Set-GhostPosition {
    try {
        $q = $script:Search.Text
        if (-not $script:GhostFull -or -not $q) { return $false }
        $r = $script:Search.GetRectFromCharacterIndex($q.Length)
        if ($r.IsEmpty -or [double]::IsInfinity($r.Right) -or [double]::IsNaN($r.Right) -or $r.Right -le 0) { return $false }
        $script:Ghost.Margin = New-Object System.Windows.Thickness ($r.Right), 0, 0, 0
        $script:Ghost.Visibility = 'Visible'
        return $true
    } catch { return $false }
}
function Update-Results {
    $urSw = if ($script:PerfMode) { [Diagnostics.Stopwatch]::StartNew() } else { $null }
    try {
        $all = @(Get-Results $script:Search.Text)   # always a collection (single-item results too)
        # unwrap any accidental single nested array so each result is its own row
        while ($all.Count -eq 1 -and ($all[0] -is [System.Array])) { $all = @($all[0]) }
        $lap = @(); if ($urSw) { $lap += "get=$([int]$urSw.Elapsed.TotalMilliseconds)" }
        $cats = @(); foreach ($x in $all) { $c = Get-Category $x; if ($cats -notcontains $c) { $cats += $c } }
        if ($script:CatFilter -and $cats -notcontains $script:CatFilter) { $script:CatFilter = $null }
        Update-Chips ([string[]]$cats)
        if ($urSw) { $lap += "chips=$([int]$urSw.Elapsed.TotalMilliseconds)" }
        $items = @(if ($script:CatFilter) { $all | Where-Object { (Get-Category $_) -eq $script:CatFilter } } else { $all })   # @() keeps 1 result an array
        # Same rows as already shown (e.g. the recommendations on every open)? Keep the
        # existing row containers instead of rebuilding them — no re-layout, no flicker.
        # Rows that stay keep their element; only new rows are created (moves / inserts /
        # removes on one ObservableCollection) — typing no longer rebuilds the whole list.
        $script:InUpdate = $true
        try {
            try { Sync-Results $items } catch { $script:Results.ItemsSource = $items }
            if ($items.Count -gt 0 -and $script:Results.SelectedIndex -ne 0) { $script:Results.SelectedIndex = 0 }
        } finally { $script:InUpdate = $false }
        if ($urSw) { $lap += "items=$([int]$urSw.Elapsed.TotalMilliseconds)" }
        Update-ResultsLayout $items.Count
        if ($urSw) { $lap += "layout=$([int]$urSw.Elapsed.TotalMilliseconds)" }
        Update-Ghost $(if ($items.Count -gt 0) { $items[0] } else { $null })
        if ($urSw) { $lap += "ghost=$([int]$urSw.Elapsed.TotalMilliseconds)" }
        Update-Preview
        if ($urSw) { try { ("update '{0}' {1} rows: {2:0.0} ms  [{3}]" -f $script:Search.Text, $items.Count, $urSw.Elapsed.TotalMilliseconds, ($lap -join ' ')) | Add-Content (Join-Path $script:AppFolder 'perf.log') } catch {} }
    } catch {
        try { "$(Get-Date -Format o) search error ($($script:Search.Text)): $($_.Exception.Message)" | Add-Content -Path (Join-Path $script:AppFolder 'crash.log') } catch {}
    }
}

# ============================================================================
#  Activation
# ============================================================================
# Close first, then act: the fade-out starts immediately and the app is started on a
# background thread (HaloLauncher), so process creation never stalls the animation.
function Set-ClipText([string]$text) {
    for ($i = 0; $i -lt 5; $i++) {
        try { [System.Windows.Clipboard]::SetText([string]$text); return } catch { Start-Sleep -Milliseconds 15 }
    }
    try { Set-Clipboard -Value $text } catch {}
}
function Invoke-Item2($item) {
    if (-not $item) { return }
    if ($item.Kind -eq 'info') { return }     # placeholder, not actionable
    if ($item.Launch -eq 'halo-settings') { Hide-Spotlight; Open-Settings; return }
    $ctrlHeld = [bool]([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Control)
    switch ($item.Kind) {
        'note'       { Hide-Spotlight; Show-Notes -Path $item.Target; return }
        'notes-open' { Hide-Spotlight; Show-Notes; return }
        'note-blank' { Hide-Spotlight; Show-Notes -New; return }
        'note-new'   {
            if ($item.Target) { Save-QuickNote $item.Target $ctrlHeld }
            else { Hide-Spotlight; Show-Notes -New }
            return
        }
    }
    Hide-Spotlight
    try {
        switch ($item.Kind) {
            'math'    { Set-ClipText $item.Target }
            'conv'    { Set-ClipText $item.Target }
            'web'     { [HaloLauncher]::Start($item.Target, $null) }
            'contact' { [HaloLauncher]::Start($item.Target, $null) }   # mailto:
            'file'    { [HaloLauncher]::Start($item.Target, $null) }   # default app
            default {
                switch ($item.Launch) {
                    'appsfolder' { [HaloLauncher]::Start('explorer.exe', "shell:AppsFolder\$($item.Target)") }
                    default      { [HaloLauncher]::Start($item.Target, $null) }
                }
                $script:PendingBump = $item.Name     # saved after the animation (BumpTimer)
                $script:BumpTimer.Stop(); $script:BumpTimer.Start()
            }
        }
    } catch {
        [System.Windows.MessageBox]::Show("Couldn't open: $($item.Name)`n$($_.Exception.Message)",
            $script:AppName, 'OK', 'Warning') | Out-Null
    }
}
$script:PendingBump = $null
$script:BumpTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:BumpTimer.Interval = [TimeSpan]::FromMilliseconds(300)
$script:BumpTimer.Add_Tick({
    $script:BumpTimer.Stop()
    try { if ($script:PendingBump) { $n = $script:PendingBump; $script:PendingBump = $null; Bump-Usage $n } } catch {}
})

function Get-ClickedListItem($src) {
    $node = $src -as [System.Windows.DependencyObject]
    while ($node) {
        if ($node -is [System.Windows.Controls.ListBoxItem]) { return $node }
        if ($node -is [System.Windows.Media.Visual] -or $node -is [System.Windows.Media.Media3D.Visual3D]) {
            $node = [System.Windows.Media.VisualTreeHelper]::GetParent($node)
        } else {
            $node = [System.Windows.LogicalTreeHelper]::GetParent($node)
        }
    }
    return $null
}

# ============================================================================
#  Show / Hide
# ============================================================================
function Position-Window {
    $wa = [System.Windows.SystemParameters]::WorkArea
    $w = $script:Window.Width
    if (-not $w -or $w -le 0) { $w = 980 }
    $script:Window.Left = $wa.Left + ($wa.Width - $w) / 2
    $script:Window.Top  = $wa.Top  + $wa.Height * 0.2
}

# ============================================================================
#  Motion  —  Spotlight-style animation helpers
# ============================================================================
$script:InUpdate    = $false
$script:OpenPending = $false
$script:OpenFresh   = $true
$script:LastHide    = [datetime]::MinValue
$script:PreviewErrors = @()
$script:PropOpacity = [System.Windows.UIElement]::OpacityProperty
$script:PropHeight  = [System.Windows.FrameworkElement]::HeightProperty
$script:PropX       = [System.Windows.Media.TranslateTransform]::XProperty
$script:PropY       = [System.Windows.Media.TranslateTransform]::YProperty
$script:PropScaleX  = [System.Windows.Media.ScaleTransform]::ScaleXProperty
$script:PropScaleY  = [System.Windows.Media.ScaleTransform]::ScaleYProperty

function New-Ease([string]$kind = 'cubic', [string]$mode = 'EaseOut', [double]$p = 0) {
    $e = switch ($kind) {
        'expo'  { $x = New-Object System.Windows.Media.Animation.ExponentialEase; $x.Exponent = $(if ($p) { $p } else { 6 }); $x }
        default { New-Object System.Windows.Media.Animation.CubicEase }
    }
    $e.EasingMode = $mode
    return $e
}
# Animate a double property; without $from it continues from the current (possibly animated) value.
function Animate($obj, $prop, [double]$to, [int]$ms, $ease = $null, [int]$delay = 0, $from = $null) {
    $a = New-Object System.Windows.Media.Animation.DoubleAnimation
    if ($null -ne $from) { $a.From = [double]$from }
    $a.To = $to
    $a.Duration = [System.Windows.Duration][TimeSpan]::FromMilliseconds($ms)
    if ($delay -gt 0) { $a.BeginTime = [TimeSpan]::FromMilliseconds($delay) }
    if ($ease) { $a.EasingFunction = $ease }
    $obj.BeginAnimation($prop, $a)
}
# Animate along a cubic-bezier curve (same model as CSS / Core Animation timing functions).
function Animate-Spline($obj, $prop, $from, [double]$to, [int]$ms, [double]$x1, [double]$y1, [double]$x2, [double]$y2, [int]$delay = 0) {
    $a = New-Object System.Windows.Media.Animation.DoubleAnimationUsingKeyFrames
    $a.Duration = [System.Windows.Duration][TimeSpan]::FromMilliseconds($ms)
    if ($delay -gt 0) { $a.BeginTime = [TimeSpan]::FromMilliseconds($delay); $a.FillBehavior = 'HoldEnd' }
    if ($null -ne $from) {
        $k0 = New-Object System.Windows.Media.Animation.DiscreteDoubleKeyFrame
        $k0.Value = [double]$from
        $k0.KeyTime = [System.Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::Zero)
        [void]$a.KeyFrames.Add($k0)
    }
    $k1 = New-Object System.Windows.Media.Animation.SplineDoubleKeyFrame
    $k1.Value = $to
    $k1.KeyTime = [System.Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::FromMilliseconds($ms))
    $k1.KeySpline = New-Object System.Windows.Media.Animation.KeySpline -ArgumentList $x1, $y1, $x2, $y2
    [void]$a.KeyFrames.Add($k1)
    $obj.BeginAnimation($prop, $a)
}
function Set-Now($obj, $prop, [double]$value) {
    $obj.BeginAnimation($prop, $null)
    $obj.SetValue($prop, $value)
}
function Get-Scroller {
    try { if ([System.Windows.Media.VisualTreeHelper]::GetChildrenCount($script:Results) -gt 0) { return [System.Windows.Media.VisualTreeHelper]::GetChild($script:Results, 0) -as [System.Windows.Controls.ScrollViewer] } } catch {}
    return $null
}
function Get-Dpi {
    try { return [System.Windows.Media.VisualTreeHelper]::GetDpi($script:Window).DpiScaleX } catch { return 1.0 }
}

# The card keeps a constant height while it has results; it only collapses to the
# bare search field when there is nothing at all to show.
# Idle: a glass capsule + the round buttons. With results (or a mode) the capsule widens
# into a card, the buttons melt into it, and the card grows down to fit the rows.
$script:PropWidth = [System.Windows.FrameworkElement]::WidthProperty
$script:ShowPreview = [bool]$script:Config.ShowPreview
$script:Expanded = $false
function Update-ResultsLayout([int]$count) {
    try {
        $expanded = ($count -gt 0) -or [bool]$script:Mode
        $rows  = [Math]::Min($count, $script:MaxRows)
        if ($script:ShowPreview -and $count -gt 0) { $rows = $script:MaxRows }
        $listH = $rows * $script:RowPitch + $(if ($rows -gt 0) { 4 } else { 0 })   # +4: row margins, so a full list never shows a scrollbar
        $hostH = if ($count -gt 0) { $(if ($script:ChipsShown) { $script:ChipsH } else { 6 }) + $listH + 10 } else { 0 }
        $cardW = if ($expanded) { $script:FullW } else { $script:BarW }
        $script:Results.Height = $listH
        Set-Now $script:ResultsHost $script:PropHeight $hostH        # content is laid out instantly; the clip reveals it
        $targetH = $script:BarH + $(if ($count -gt 0) { 1 + $hostH } else { 0 })
        $script:Preview.Visibility = if ($script:ShowPreview) { 'Visible' } else { 'Collapsed' }
        $script:PreviewCol.Width = New-Object System.Windows.GridLength $(if ($script:ShowPreview) { 370 } else { 0 })
        $script:DividerCol.Width = New-Object System.Windows.GridLength $(if ($script:ShowPreview) { $script:Hair } else { 0 })
        try { $sv = Get-Scroller; if ($sv) { $sv.ScrollToVerticalOffset(0) } } catch {}
        $script:Dock.IsHitTestVisible = -not $expanded
        $live = $script:IsOpen -and $script:Window.Opacity -gt 0.5
        $target = New-Object System.Windows.Rect 0, 0, $cardW, $targetH
        $cur = $script:PanelClip.Rect
        $changed = ($expanded -ne $script:Expanded) -or [Math]::Abs($cur.Height - $targetH) -gt 0.5 -or [Math]::Abs($cur.Width - $cardW) -gt 0.5
        if ($live -and $changed) {
            Set-Morph $target $true
            Set-Now $script:Sep $script:PropOpacity $(if ($count -gt 0) { 1 } else { 0 })   # no fades inside the cached card: they would re-render it every frame
            if ($expanded -ne $script:Expanded) { Set-DockMerged $expanded $true }
            Start-FrameLog 'morph'
        } elseif (-not $live) {
            Set-Morph $target $false
            Set-Now $script:Sep $script:PropOpacity $(if ($count -gt 0) { 1 } else { 0 })
            Set-DockMerged $expanded $false
        }
        $script:Expanded = $expanded
    } catch {}
}
# ---- liquid motion -------------------------------------------------------------------------
function New-Spring([double]$damping, [double]$stiffness) {
    $s = New-Object SpringEase; $s.Damping = $damping; $s.Stiffness = $stiffness; return $s
}
$script:PropRect = [System.Windows.Media.RectangleGeometry]::RectProperty
# Capsule <-> card: the clip rect springs to its target (a soft wobble on the height reads
# as liquid); the cached shadow bitmap is scaled along without overshooting.
function Set-Morph([System.Windows.Rect]$target, [bool]$animate) {
    $sw = $target.Width + 2 * $script:ShadowPad; $sh = $target.Height + 2 * $script:ShadowPad
    if ($animate) {
        $sp = New-Spring 0.72 11
        $ra = New-Object System.Windows.Media.Animation.RectAnimation
        $ra.To = $target
        $ra.Duration = [System.Windows.Duration][TimeSpan]::FromMilliseconds(560)
        $ra.EasingFunction = $sp
        $script:PanelClip.BeginAnimation($script:PropRect, $ra)
        Animate $script:ShadowGrid $script:PropWidth  $sw 560 $sp
        Animate $script:ShadowGrid $script:PropHeight $sh 560 (New-Spring 0.86 11)   # less wobble: never squeezes below the 9-slice corners
    } else {
        $script:PanelClip.BeginAnimation($script:PropRect, $null); $script:PanelClip.Rect = $target
        Set-Now $script:ShadowGrid $script:PropWidth  $sw
        Set-Now $script:ShadowGrid $script:PropHeight $sh
    }
}
# The round buttons flow into the capsule when it widens (shrink, fade, slide under it,
# nearest first) and bubble back out with a springy overshoot when it collapses.
function Set-DockMerged([bool]$merged, [bool]$animate, [int]$baseDelay = 0) {
    $script:Dock.IsHitTestVisible = -not $merged
    for ($i = 0; $i -lt 4; $i++) {
        $btn = $script:DockBtns[$i]; $sc = $script:DockSc[$i]; $tr = $script:DockTr[$i]
        $x  = if ($merged) { ($script:BarW - 34) - ($script:BtnX0 + $i * ($script:BtnSize + $script:BtnGap) + 29) } else { 0 }
        $s  = if ($merged) { 0.35 } else { 1 }
        $o  = if ($merged) { 0 } else { 1 }
        if (-not $animate) {
            Set-Now $tr $script:PropX $x; Set-Now $sc $script:PropScaleX $s; Set-Now $sc $script:PropScaleY $s; Set-Now $btn $script:PropOpacity $o
            continue
        }
        if ($merged) {
            $d = $baseDelay + $i * 14
            Animate-Spline $tr  $script:PropX       $null $x 300 0.5 0 0.75 1 $d
            Animate-Spline $sc  $script:PropScaleX  $null $s 300 0.5 0 0.75 1 $d
            Animate-Spline $sc  $script:PropScaleY  $null $s 300 0.5 0 0.75 1 $d
            Animate-Spline $btn $script:PropOpacity $null 0  200 0.4 0 1 1 ($d + 70)
        } else {
            $d = $baseDelay + 40 + $i * 38
            $sp = New-Spring 0.58 12
            Animate $tr  $script:PropX       $x 620 $sp $d
            Animate $sc  $script:PropScaleX  $s 620 $sp $d
            Animate $sc  $script:PropScaleY  $s 620 $sp $d
            Animate-Spline $btn $script:PropOpacity $null 1 220 0.25 0.1 0.25 1 $d
        }
    }
}

# Scoped mode on / off (round buttons, Ctrl+1..4, Backspace on an empty box to leave).
function Set-Mode($mode) {
    $script:Mode = $mode
    $script:CatFilter = $null
    if ($mode) {
        $label = ($script:DockModes | Where-Object { $_.Mode -eq $mode } | Select-Object -First 1).Label
        $script:ScopeText.Text = $label
        $script:ScopeChip.Visibility = 'Visible'
        $script:Hint.Text = "Search $($label.ToLower())"
    } else {
        $script:ScopeChip.Visibility = 'Collapsed'
        $script:Hint.Text = $script:Config.Placeholder
    }
    $script:PvItem = $null
    Update-Results
    $script:Search.Focus() | Out-Null
}
function Toggle-PreviewPanel {
    $script:ShowPreview = -not $script:ShowPreview
    $script:Config.ShowPreview = $script:ShowPreview
    Save-Config
    $script:PvItem = $null
    Update-ResultsLayout @($script:Results.ItemsSource).Count
    Update-Preview
}

# ---- Vibrancy backdrop: snapshot what's behind the card (while Halo is still fully
#      transparent), blur + saturate it, and lay it under a theme tint. -------------
$script:BackdropPending = $false
function Start-Backdrop {
    $script:BackdropPending = $false
    if (-not $script:UseBackdrop) { return }
    try {
        $r = New-Object 'SpotNative+RECT'
        if (-not [SpotNative]::GetWindowRect($script:Handle, [ref]$r)) { throw 'GetWindowRect failed' }
        $dpi = Get-Dpi
        $x = [int][Math]::Round($r.Left + $script:CardMarginL * $dpi)
        $y = [int][Math]::Round($r.Top  + $script:CardMarginT * $dpi)
        $w = [int][Math]::Round($script:CardW * $dpi)
        $h = [int][Math]::Round(($script:HeaderH + 1 + $script:BodyH) * $dpi)
        [HaloBackdrop]::BeginCapture($x, $y, $w, $h, 40, [float]$script:Theme.BdSat, [float]$script:Theme.BdScale, [float]$script:Theme.BdOffset)
        $script:BackdropPending = $true
    } catch {
        try { "$(Get-Date -Format o) backdrop error: $($_.Exception.Message)" | Add-Content -Path (Join-Path $script:AppFolder 'crash.log') } catch {}
    }
}
function Complete-Backdrop {
    if (-not $script:UseBackdrop) { $script:Backdrop.Visibility = 'Collapsed'; foreach ($b in $script:DockBd) { $b.Visibility = 'Collapsed' }; return }
    if (-not $script:BackdropPending) { return }      # keep the previous snapshot
    $script:BackdropPending = $false
    try {
        $img = [HaloBackdrop]::EndCapture(150)
        if ($img) {
            $script:BackdropImg.Source = $img
            $script:Backdrop.Visibility = 'Visible'
            for ($i = 0; $i -lt 4; $i++) { $script:DockImg[$i].Source = $img; $script:DockBd[$i].Visibility = 'Visible' }
        } else {
            $script:Backdrop.Visibility = 'Collapsed'   # never show a stale background
            for ($i = 0; $i -lt 4; $i++) { $script:DockBd[$i].Visibility = 'Collapsed' }
        }
    } catch {
        try { "$(Get-Date -Format o) backdrop error: $($_.Exception.Message)" | Add-Content -Path (Join-Path $script:AppFolder 'crash.log') } catch {}
    }
}

# ---- Open / close ---------------------------------------------------------------
# While the card animates it is drawn ONCE into a bitmap cache, so every frame is just
# a GPU blit with opacity + scale (no re-layout, no re-rasterising of text / icons /
# shadow). The cache is built in an invisible "priming" frame BEFORE the animation
# clock starts, so the first visible frame is never late (no jump at the start).
$script:Animating = $false
function Enable-CardCache {
    return    # the card, buttons and shadow are now cached individually and permanently
    try {
        if (-not $script:Card.CacheMode) {
            $bc = New-Object System.Windows.Media.BitmapCache
            $bc.RenderAtScale = 1.0
            $bc.SnapsToDevicePixels = $true
            $script:Card.CacheMode = $bc
        }
    } catch {}
}
# Optional frame-timing log (set HALO_PERF=1 before starting Halo) -> perf.log
$script:PerfMode = ($env:HALO_PERF -eq '1')
$script:PerfT0 = $null
function Start-FrameLog([string]$label) {
    if (-not $script:PerfMode) { return }
    if ($script:FrameLog) { [System.Windows.Media.CompositionTarget]::remove_Rendering($script:FrameLog); $script:FrameLog = $null }
    $script:FrameLabel = $label
    $script:FrameSW = [Diagnostics.Stopwatch]::StartNew()
    $script:Frames = New-Object System.Collections.Generic.List[double]
    $script:FrameLog = [System.EventHandler]{
        param($a, $b)
        $script:Frames.Add($script:FrameSW.Elapsed.TotalMilliseconds)
        if ($script:FrameSW.ElapsedMilliseconds -gt 330) {
            [System.Windows.Media.CompositionTarget]::remove_Rendering($script:FrameLog)
            $fr = $script:Frames.ToArray(); $gaps = @(); for ($i = 1; $i -lt $fr.Count; $i++) { $gaps += [Math]::Round($fr[$i] - $fr[$i - 1], 1) }
            $lat = if ($script:PerfT0) { [Math]::Round($script:PerfT0.Elapsed.TotalMilliseconds - $fr[$fr.Count-1] + $fr[0], 1) } else { '' }
            try { ("{0,-6} frames={1,2}  max gap={2,5} ms  >25ms={3}  hotkey->1st frame={4} ms  gaps: {5}" -f $script:FrameLabel, $fr.Count, (($gaps | Measure-Object -Maximum).Maximum), @($gaps | Where-Object { $_ -gt 25 }).Count, $lat, ($gaps -join ' ')) | Add-Content (Join-Path $script:AppFolder 'perf.log') } catch {}
            $script:FrameLog = $null; $script:PerfT0 = $null
        }
    }
    [System.Windows.Media.CompositionTarget]::add_Rendering($script:FrameLog)
}

# Fires a few ms after an animation ends: drop the cache (content becomes live and
# pixel-crisp again) and, when closed, quietly reset to the default state.
$script:SettleTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:SettleTimer.Add_Tick({
    $script:SettleTimer.Stop()
    $script:Animating = $false
    try { $script:Card.CacheMode = $null } catch {}
    if (-not $script:IsOpen) {
        # back to empty query + recommendations, so the next open has nothing to rebuild
        try { if ($script:Search.Text) { $script:Search.Text = '' } ; $script:Debounce.Stop(); Update-Results } catch {}
        $script:MemTimer.Stop(); $script:MemTimer.Start()
    }
})
function Start-Settle([int]$ms) {
    $script:SettleTimer.Stop()
    $script:SettleTimer.Interval = [TimeSpan]::FromMilliseconds($ms)
    $script:SettleTimer.Start()
}

# Frame 1 (priming): opacity 0.002 rounds to alpha 0 — still invisible and click-through —
# but WPF now renders the card and builds the cache. Frame 2: start the real animation.
$script:OpenPhase = 0
$script:OpenTick = [System.EventHandler]{
    param($s, $e)
    try {
        if (-not $script:IsOpen) {
            [System.Windows.Media.CompositionTarget]::remove_Rendering($script:OpenTick); $script:OpenPending = $false; return
        }
        if ($script:OpenFresh -and $script:OpenPhase -eq 0) {
            $script:OpenPhase = 1
            Set-Now $script:Window $script:PropOpacity 0.002
            return
        }
        [System.Windows.Media.CompositionTarget]::remove_Rendering($script:OpenTick)
        $script:OpenPending = $false
        $f = $script:OpenFresh
        # fade: quick;  scale + drift: fast start, long soft settle (no bounce) — Spotlight-like
        # liquid pop: quick fade + a soft spring on scale and drop; the round buttons then
        # bubble out of the capsule one after another
        Animate-Spline $script:Window $script:PropOpacity $(if ($f) { 0.002 } else { $null }) 1 140 0.15 0.75 0.3 1
        $sp = New-Spring 0.62 12
        Animate $script:CardScale $script:PropScaleX 1 520 $sp 0 $(if ($f) { 0.92 } else { $null })
        Animate $script:CardScale $script:PropScaleY 1 520 $sp 0 $(if ($f) { 0.92 } else { $null })
        Animate $script:CardShift $script:PropY      0 520 $sp 0 $(if ($f) { -10.0 } else { $null })
        if ($f -and -not $script:Expanded) { Set-DockMerged $true $false; Set-DockMerged $false $true 60 }
        Start-Settle 700
        Start-FrameLog 'open'
    } catch {
        try { [System.Windows.Media.CompositionTarget]::remove_Rendering($script:OpenTick) } catch {}
        $script:OpenPending = $false
        try { Set-Now $script:Window $script:PropOpacity 1 } catch {}
    }
}
function Start-OpenAnimation([bool]$fresh) {
    Enable-CardCache
    $script:Animating = $true
    $script:OpenFresh = $fresh
    $script:OpenPhase = 0
    if ($script:OpenPending) { return }
    $script:OpenPending = $true
    [System.Windows.Media.CompositionTarget]::add_Rendering($script:OpenTick)
}

# The window is created once and stays "shown" forever (invisible at Opacity 0,
# click-through because every pixel is transparent). Open/close only animate
# Opacity + scale — so Windows never flashes a transparent window on Show().
function Show-Spotlight {
    if ($script:IsOpen) { return }
    if ($script:PerfMode) { $script:PerfT0 = [Diagnostics.Stopwatch]::StartNew() }
    # fully closed => fresh open (new backdrop); still fading out => reverse smoothly
    $fresh = ($script:Window.Opacity -lt 0.01) -and (((Get-Date) - $script:LastHide).TotalMilliseconds -gt 180)
    $script:IsOpen = $true
    $script:Suppress = $true
    $script:MemTimer.Stop(); $script:DeepTimer.Stop()
    try { $fg = [SpotNative]::GetForegroundWindow(); if ($fg -ne $script:Handle) { $script:PrevForeground = $fg } } catch {}
    Position-Window
    if ($fresh) {
        Set-Now $script:Window    $script:PropOpacity 0
        Set-Now $script:CardScale $script:PropScaleX 0.92
        Set-Now $script:CardScale $script:PropScaleY 0.92
        Set-Now $script:CardShift $script:PropY -10
        Start-Backdrop                # Halo is invisible right now, so the snapshot sees only what's behind (runs in parallel)
    }
    Set-Now $script:Hint $script:PropOpacity 1
    Set-Now $script:HintShift $script:PropX 0
    Set-Now $script:Preview $script:PropOpacity 1
    if ($script:Mode) { $script:Mode = $null; $script:ScopeChip.Visibility = 'Collapsed'; $script:Hint.Text = $script:Config.Placeholder }
    $script:CatFilter = $null
    $script:Ghost.Visibility = 'Collapsed'
    $script:Search.Text = ''
    $script:Debounce.Stop()           # the Text reset above must not re-render mid-animation
    Update-Results
    [SpotNative]::SetForegroundWindow($script:Handle) | Out-Null
    $script:Window.Activate() | Out-Null
    $script:Search.Focus() | Out-Null
    [System.Windows.Input.Keyboard]::Focus($script:Search) | Out-Null
    try { $script:Window.UpdateLayout() } catch {}   # do the layout work now, not in an animated frame
    if ($fresh) { Complete-Backdrop }
    Start-OpenAnimation $fresh
    $script:ShowGuard.Stop(); $script:ShowGuard.Start()
}
function Hide-Spotlight {
    if (-not $script:IsOpen) { return }
    $script:IsOpen = $false
    $script:LastHide = Get-Date
    $closingFocused = $false
    try { $closingFocused = ([SpotNative]::GetForegroundWindow() -eq $script:Handle) } catch {}
    try {
        # quick ease-in fade with a hint of shrink, like Spotlight dismissing
        Enable-CardCache
        $script:Animating = $true
        Animate-Spline $script:Window    $script:PropOpacity $null 0    140 0.4 0 0.85 0.6
        Animate-Spline $script:CardScale $script:PropScaleX  $null 0.96 140 0.4 0 0.85 0.6
        Animate-Spline $script:CardScale $script:PropScaleY  $null 0.96 140 0.4 0 0.85 0.6
        Start-Settle 200
        Start-FrameLog 'close'
    } catch { try { Set-Now $script:Window $script:PropOpacity 0 } catch {} }
    $script:PreviewPoll.Stop()
    # If we closed while Halo was focused (Esc / hotkey), hand focus back to the
    # app the user came from — otherwise keystrokes would vanish into the invisible window.
    if ($closingFocused -and $script:PrevForeground -ne [IntPtr]::Zero -and $script:PrevForeground -ne $script:Handle) {
        try { [SpotNative]::SetForegroundWindow($script:PrevForeground) | Out-Null } catch {}
    }
}

# ---- Memory: give RAM back while Halo sits idle ------------------------------------
# 2 s after closing: compact the .NET heap and drop big preview thumbnails.
# 45 s after closing: also trim the working set (Task Manager's "Memory" column).
$script:MemTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:MemTimer.Interval = [TimeSpan]::FromSeconds(2)
$script:MemTimer.Add_Tick({
    $script:MemTimer.Stop()
    if ($script:IsOpen) { return }
    try { [HaloShell]::TrimLarge(); Prune-AsyncCache; [HaloMem]::Compact($false) } catch {}
    $script:DeepTimer.Stop(); $script:DeepTimer.Start()
})
$script:DeepTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:DeepTimer.Interval = [TimeSpan]::FromSeconds(45)
$script:DeepTimer.Add_Tick({
    $script:DeepTimer.Stop()
    if ($script:IsOpen) { return }
    # the lookup pool's runspaces hold most of the remaining memory; it is re-created on demand
    try {
        if ($script:Pool -and @($script:AsyncJobs).Count -eq 0 -and -not $script:FetchInProgress) {
            $script:Pool.Close(); $script:Pool.Dispose(); $script:Pool = $null
        }
    } catch { $script:Pool = $null }
    try { [HaloMem]::Compact($true) } catch {}
})
# Online results are cached in RAM per query; keep that cache from growing forever.
function Prune-AsyncCache {
    if ($script:Async.Count -le 150) { return }
    $old = @($script:Async.Keys | Where-Object { ((Get-Date) - $script:Async[$_].Time).TotalMinutes -gt 10 })
    foreach ($k in $old) { $script:Async.Remove($k) }
    if ($script:Async.Count -gt 300) { $script:Async.Clear() }
    $script:FileItems.Clear()
}

# ============================================================================
#  Preview panel (right side) — like Spotlight's preview of the selected result
# ============================================================================
$script:PvVisual    = $script:Window.FindName('PvVisual')
$script:PvReq       = $null
$script:PvAppCache  = @{}
$script:PvTypeCache = @{}
$script:WShell      = $null
$script:EnUS        = [Globalization.CultureInfo]::GetCultureInfo('en-US')

$script:PreviewPoll = New-Object System.Windows.Threading.DispatcherTimer
$script:PreviewPoll.Interval = [TimeSpan]::FromMilliseconds(50)
$script:PreviewPoll.Add_Tick({
    try { Resolve-PvImage 0 } catch { $script:PreviewPoll.Stop() }
})

function Clear-Preview {
    $script:PvReq = $null
    $script:PreviewPoll.Stop()
    $script:PvVisual.Visibility = 'Visible'
    $script:PvImage.Visibility  = 'Visible'
    $script:PvImage.Source = $null
    $script:PvImage.Width  = [double]::NaN
    $script:PvImage.Height = [double]::NaN
    $script:PvImage.Clip   = $null
    $script:PvRound = $false
    $script:PvEdge.Visibility  = 'Collapsed'
    $script:PvAvatar.Visibility = 'Collapsed'
    $script:PvBig.Visibility    = 'Collapsed'
    $script:PvBig.Text   = ''
    $script:PvTitle.Text = ''
    $script:PvSub.Text   = ''
    $script:PvBody.Text  = ''
    $script:PvMeta.ItemsSource = $null
    $script:PvMetaBox.Visibility = 'Collapsed'
}
function Set-PvMeta($rows) {
    $arr = @($rows | Where-Object { $_ -and $_.Value })
    if ($arr.Count -gt 0) {
        $script:PvMeta.ItemsSource = $arr
        $script:PvMetaBox.Visibility = 'Visible'
    }
}
function Show-PvImage($src, [double]$w, [double]$h) {
    # NaN size = a real thumbnail: rounded corners + hairline frame; icons stay as they are
    $round = [double]::IsNaN($w) -and $null -ne $src
    $script:PvRound = $round
    $script:PvImage.Source = $src
    $script:PvImage.Width  = $w
    $script:PvImage.Height = $h
    $script:PvEdge.Visibility = if ($round) { 'Visible' } else { 'Collapsed' }
    if ($round) {
        try {
            $script:PvFrame.UpdateLayout()
            $aw = $script:PvImage.ActualWidth; $ah = $script:PvImage.ActualHeight
            if ($aw -gt 0) { $script:PvImage.Clip = New-Object System.Windows.Media.RectangleGeometry ((New-Object System.Windows.Rect 0, 0, $aw, $ah), 10, 10) }
        } catch {}
    } else { $script:PvImage.Clip = $null }
}
# Ask the shell for an image (one or more stages, e.g. thumbnail -> big icon);
# anything not ready within ~40 ms keeps loading in the background.
function Request-PvImage([object[]]$stages, $fallback, [double]$fbSize) {
    $script:PvReq = @{ Stages = $stages; Index = 0; Fallback = $fallback; FbSize = $fbSize; Started = (Get-Date); Shown = $false }
    Resolve-PvImage 40
}
function Resolve-PvImage([int]$waitMs) {
    $p = $script:PvReq
    if (-not $p) { $script:PreviewPoll.Stop(); return }
    while ($p.Index -lt $p.Stages.Count) {
        $st = $p.Stages[$p.Index]
        $ready = [HaloShell]::Request($st.N, $st.S, $st.F, $waitMs)
        if (-not $ready) {
            $age = ((Get-Date) - $p.Started).TotalMilliseconds
            if (-not $p.Shown -and $age -gt 250) { Show-PvImage $p.Fallback $p.FbSize $p.FbSize; $p.Shown = $true }
            if ($age -gt 6000) { break }
            $script:PreviewPoll.Start()
            return
        }
        $img = [HaloShell]::Get([HaloShell]::Key($st.N, $st.S, $st.F))
        if ($img) {
            Show-PvImage $img $st.W $st.H
            $script:PvReq = $null; $script:PreviewPoll.Stop()
            return
        }
        $p.Index++
        $waitMs = 40
    }
    Show-PvImage $p.Fallback $p.FbSize $p.FbSize
    $script:PvReq = $null; $script:PreviewPoll.Stop()
}

function Format-Bytes([double]$b) {
    if ($b -ge 1GB) { return ('{0:0.0} GB' -f ($b / 1GB)) }
    if ($b -ge 1MB) { return ('{0:0.0} MB' -f ($b / 1MB)) }
    if ($b -ge 1KB) { return ('{0:0} KB' -f ($b / 1KB)) }
    return "$([int64]$b) bytes"
}
function Get-FileTypeName([string]$ext) {
    if (-not $ext) { return 'File' }
    $e = $ext.ToLower()
    if ($script:PvTypeCache.ContainsKey($e)) { return $script:PvTypeCache[$e] }
    $name = $null
    try {
        $prog = (Get-ItemProperty -LiteralPath "Registry::HKEY_CLASSES_ROOT\$e" -ErrorAction Stop).'(default)'
        if ($prog) {
            $n = (Get-ItemProperty -LiteralPath "Registry::HKEY_CLASSES_ROOT\$prog" -ErrorAction Stop).'(default)'
            if ($n -and -not $n.StartsWith('@')) { $name = $n }
        }
    } catch {}
    if (-not $name) { $name = $e.TrimStart('.').ToUpper() + ' file' }
    $script:PvTypeCache[$e] = $name
    return $name
}

function Get-AppMeta($it) {
    $key = "$($it.Launch)|$($it.Target)"
    if ($script:PvAppCache.ContainsKey($key)) { $rows = @($script:PvAppCache[$key]) }
    else {
        $rows = @()
        switch ($it.Launch) {
            'exe' {
                $path = $it.Target
                if ($path -like '*.lnk') {
                    try {
                        if (-not $script:WShell) { $script:WShell = New-Object -ComObject WScript.Shell }
                        $tp = $script:WShell.CreateShortcut($path).TargetPath
                        if ($tp) { $path = $tp }
                    } catch {}
                }
                $rows += [MetaRow]::new('Kind', 'Application')
                if ($path -and (Test-Path -LiteralPath $path -PathType Leaf)) {
                    try {
                        $vi = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($path)
                        $ver = if ($vi.ProductVersion) { $vi.ProductVersion } else { $vi.FileVersion }
                        if ($ver) { $rows += [MetaRow]::new('Version', $ver.Trim()) }
                        if ($vi.CompanyName) { $rows += [MetaRow]::new('Developer', $vi.CompanyName.Trim()) }
                    } catch {}
                    $rows += [MetaRow]::new('Location', (Split-Path $path -Parent))
                }
            }
            'appsfolder' {
                $rows += [MetaRow]::new('Kind', 'Store app')
                $fam = $it.Target.Split('!')[0]
                $loc = (Get-AppxMap)[$fam]
                if ($loc) {
                    $bits = (Split-Path $loc -Leaf).Split('_')
                    if ($bits.Count -ge 2 -and $bits[1] -match '^\d+(\.\d+)+$') { $rows += [MetaRow]::new('Version', $bits[1]) }
                    $rows += [MetaRow]::new('Location', $loc)
                } else {
                    $rows += [MetaRow]::new('App ID', $it.Target)
                }
            }
            'uri' {
                $rows += [MetaRow]::new('Kind', $it.Subtitle)
                $rows += [MetaRow]::new('Opens', $it.Target)
            }
            'halo-settings' {
                $rows += [MetaRow]::new('Kind', 'Halo')
                $rows += [MetaRow]::new('Opens', 'Halo settings window')
            }
        }
        $script:PvAppCache[$key] = $rows
    }
    $n = $script:Usage[$it.Name]
    $rows += [MetaRow]::new('Opened', $(if ($n) { "$n" + [char]0x00D7 + ' from Halo' } else { 'Not yet from Halo' }))
    $pinned = ($script:Pins -contains $it.Name.ToLower())
    $rows += [MetaRow]::new('Pinned', $(if ($pinned) { 'Yes   (Ctrl+P to unpin)' } else { 'No   (Ctrl+P to pin)' }))
    return ,$rows
}

function Show-AppPreview($it) {
    $script:PvTitle.Text = $it.Name
    $script:PvSub.Text   = $it.Subtitle
    $parse = $null
    switch ($it.Launch) {
        'appsfolder' { $parse = "shell:AppsFolder\$($it.Target)" }
        'exe'        { $parse = $it.Target }
        default {
            $e = $script:IndexByName[$it.Name.ToLower()]
            if ($e -and $e.IconRef) { $parse = $e.IconRef }
        }
    }
    if ($parse) {
        Request-PvImage @(@{ N = $parse; S = 128; F = [HaloShell]::ICONONLY; W = 96; H = 96 }) $it.Icon 64
    } else {
        Show-PvImage $it.Icon 64 64
    }
    Set-PvMeta (Get-AppMeta $it)
}
function Show-FilePreview($it) {
    $path = $it.Target
    $script:PvTitle.Text = $it.Name
    $isDir = Test-Path -LiteralPath $path -PathType Container
    $script:PvSub.Text   = if ($isDir) { 'Folder' } else { Get-FileTypeName ([IO.Path]::GetExtension($path)) }
    Request-PvImage @(
        @{ N = $path; S = 384; F = [HaloShell]::THUMBNAILONLY; W = [double]::NaN; H = [double]::NaN },
        @{ N = $path; S = 128; F = [HaloShell]::ICONONLY;      W = 96;            H = 96 }
    ) $it.Icon 64
    $rows = @()
    try {
        if ($isDir) {
            $di = New-Object System.IO.DirectoryInfo $path
            $cnt = 0; try { $cnt = @($di.EnumerateFileSystemInfos() | Select-Object -First 1000).Count } catch {}
            $rows += [MetaRow]::new('Contains', $(if ($cnt -ge 1000) { '1000+ items' } elseif ($cnt -eq 1) { '1 item' } else { "$cnt items" }))
            $rows += [MetaRow]::new('Modified', $di.LastWriteTime.ToString('d MMM yyyy, HH:mm', $script:EnUS))
            $rows += [MetaRow]::new('Created',  $di.CreationTime.ToString('d MMM yyyy, HH:mm', $script:EnUS))
        }
        $fi = New-Object System.IO.FileInfo $path
        if ($fi.Exists) {
            $rows += [MetaRow]::new('Size', (Format-Bytes $fi.Length))
            if ($fi.Extension -match '^\.(jpe?g|png|gif|bmp|tiff?)$') {
                try {
                    $fs = [IO.File]::OpenRead($path)
                    try {
                        $im = [System.Drawing.Image]::FromStream($fs, $false, $false)
                        $rows += [MetaRow]::new('Dimensions', "$($im.Width) " + [char]0x00D7 + " $($im.Height)")
                        $im.Dispose()
                    } finally { $fs.Dispose() }
                } catch {}
            }
            $rows += [MetaRow]::new('Modified', $fi.LastWriteTime.ToString('d MMM yyyy, HH:mm', $script:EnUS))
            $rows += [MetaRow]::new('Created',  $fi.CreationTime.ToString('d MMM yyyy, HH:mm', $script:EnUS))
        }
    } catch {}
    $rows += [MetaRow]::new('Where', (Split-Path $path -Parent))
    Set-PvMeta $rows
}
function Show-ContactPreview($it) {
    $script:PvImage.Visibility  = 'Collapsed'
    $script:PvAvatar.Visibility = 'Visible'
    $words = @($it.Name -split '\s+' | Where-Object { $_ })
    $script:PvInitials.Text = (-join ($words | Select-Object -First 2 | ForEach-Object { $_.Substring(0, 1).ToUpper() }))
    $mail = ([string]$it.Target) -replace '^mailto:', ''
    $script:PvTitle.Text = $it.Name
    $script:PvSub.Text   = $mail
    Set-PvMeta @([MetaRow]::new('Email', $mail), [MetaRow]::new('Enter', 'Write a new email'))
}
function Show-WebPreview($it) {
    $script:PvTitle.Text = $it.Name
    $script:PvSub.Text   = $it.Subtitle
    Request-PvImage @(@{ N = $script:BrowserExe; S = 128; F = [HaloShell]::ICONONLY; W = 96; H = 96 }) $it.Icon 64
    $hostName = $null; try { $hostName = ([Uri]$it.Target).Host } catch {}
    Set-PvMeta @([MetaRow]::new('Website', $hostName), [MetaRow]::new('Enter', 'Open in your browser'))
}
# Calculator / conversions / weather / translations / definitions / clipboard.
function Show-TextPreview($it) {
    $sub = ([string]$it.Subtitle) -replace '\s*\(Enter to copy\)', '' -replace '\s+-\s+Enter to copy.*$', '' -replace ',\s*Enter = kop\S*', ''
    $sub = $sub.Trim()
    $isClip = ([string]$it.Subtitle) -like 'Clipboard*'
    $text = if ($isClip) { [string]$it.Target } else { [string]$it.Name }
    if ($isClip -or $text.Length -gt 44) {
        # long text: give the whole panel to it
        $script:PvVisual.Visibility = 'Collapsed'
        $script:PvTitle.Text = if ($isClip) { 'Clipboard' } else { $sub }
        if ($text.Length -gt 1500) { $text = $text.Substring(0, 1500) + [char]0x2026 }
        $script:PvBody.Text = $text
    } else {
        $script:PvImage.Visibility = 'Collapsed'
        $script:PvBig.Visibility   = 'Visible'
        $script:PvBig.FontSize = if ($text.Length -le 12) { 42 } elseif ($text.Length -le 22) { 32 } else { 24 }
        $script:PvBig.Text = $text
        $script:PvSub.Text = $sub
    }
    $rows = @()
    if ($isClip) {
        $rows += [MetaRow]::new('Length', "$(([string]$it.Target).Length) characters")
        $rows += [MetaRow]::new('Enter', 'Copy it back to the clipboard')
    } elseif ($it.Kind -ne 'info') {
        $rows += [MetaRow]::new('Enter', 'Copy the result')
    }
    Set-PvMeta $rows
}
$script:PvItem = $null
function Update-Preview {
    try {
        if (-not $script:ShowPreview) { $script:PvItem = $null; return }
        $it = $script:Results.SelectedItem
        # same result still selected and nothing changed => keep the panel as it is
        if ($it -and [object]::ReferenceEquals($it, $script:PvItem) -and $it.Kind -notin @('info', 'web')) { return }
        $script:PvItem = $it
        Clear-Preview
        if (-not $it) { return }
        switch ($it.Kind) {
            'app'     { Show-AppPreview $it }
            'file'    { Show-FilePreview $it }
            'contact' { Show-ContactPreview $it }
            'web'     { Show-WebPreview $it }
            'note'       { Show-NotePreview $it }
            'note-new'   { Show-NotePreview $it }
            'note-blank' { Show-NotePreview $it }
            'notes-open' { Show-NotePreview $it }
            default   { Show-TextPreview $it }
        }
        # new result selected: the panel settles in with a short soft fade (selection itself is instant)
        if ($script:IsOpen -and -not $script:Animating) {
            Animate-Spline $script:Preview $script:PropOpacity 0.35 1 140 0.2 0.7 0.3 1
        }
    } catch {
        $script:PreviewErrors += "$($_.Exception.Message) @ $($_.InvocationInfo.ScriptLineNumber)"
        try { "$(Get-Date -Format o) preview error: $($_.Exception.Message) @@ LINE $($_.InvocationInfo.ScriptLineNumber)" | Add-Content -Path (Join-Path $script:AppFolder 'crash.log') } catch {}
    }
}
function Toggle-Spotlight {
    if ($script:IsOpen) { Hide-Spotlight } else { Show-Spotlight }
}

# ============================================================================
#  Notes (quick capture + notes window) — lives in Notes.ps1 next to this file
# ============================================================================
. (Join-Path $script:AppFolder 'Notes.ps1')

# ============================================================================
#  Timers
# ============================================================================
$script:Debounce = New-Object System.Windows.Threading.DispatcherTimer
$script:Debounce.Interval = [TimeSpan]::FromMilliseconds(15)
$script:Debounce.Add_Tick({ $script:Debounce.Stop(); Update-Results })

$script:ShowGuard = New-Object System.Windows.Threading.DispatcherTimer
$script:ShowGuard.Interval = [TimeSpan]::FromMilliseconds(250)
$script:ShowGuard.Add_Tick({ $script:ShowGuard.Stop(); $script:Suppress = $false })

# Polls the background currency fetch and refreshes results when it lands.
$script:RatesPoll = New-Object System.Windows.Threading.DispatcherTimer
$script:RatesPoll.Interval = [TimeSpan]::FromMilliseconds(150)
$script:RatesPoll.Add_Tick({
    try {
        if ($script:RatesShared['done']) {
            $script:RatesPoll.Stop()
            $script:FetchInProgress = $false
            if ($script:RatesShared['ok'] -and $script:RatesShared['rates']) {
                $script:Rates = $script:RatesShared['rates']
                $script:RatesTime = Get-Date
            }
            try { if ($script:RatesPS) { $script:RatesPS.Dispose() } } catch {}
            try { if ($script:RatesRunspace) { $script:RatesRunspace.Close(); $script:RatesRunspace.Dispose() } } catch {}
            $script:RatesPS = $null; $script:RatesRunspace = $null
            if ($script:IsOpen) { Update-Results }
        }
    } catch {
        try { "$(Get-Date -Format o) RatesPoll error: $($_.Exception.Message)" | Add-Content -Path (Join-Path $script:AppFolder 'crash.log') } catch {}
        $script:RatesPoll.Stop()
    }
})

# Polls async online jobs (weather/translate/crypto/stocks); refreshes on land.
$script:AsyncPoll = New-Object System.Windows.Threading.DispatcherTimer
$script:AsyncPoll.Interval = [TimeSpan]::FromMilliseconds(150)
$script:AsyncPoll.Add_Tick({
    try {
        $done = $false
        $still = @()
        foreach ($j in @($script:AsyncJobs)) {
            if ($j.Handle.IsCompleted) {
                $val = $null
                try { $out = $j.PS.EndInvoke($j.Handle); if ($out) { $val = [string]($out | Select-Object -Last 1) } } catch {}
                $script:Async[$j.Key] = [pscustomobject]@{ Value = $val; Time = Get-Date }
                try { $j.PS.Dispose() } catch {}
                try { $j.RS.Close(); $j.RS.Dispose() } catch {}
                $done = $true
            } else {
                $still += $j
            }
        }
        $script:AsyncJobs = @($still)
        if (@($script:AsyncJobs).Count -eq 0) { $script:AsyncPoll.Stop() }
        if ($done -and $script:IsOpen) { Update-Results }
    } catch {
        try { "$(Get-Date -Format o) AsyncPoll error: $($_.Exception.Message) @@ LINE $($_.InvocationInfo.ScriptLineNumber): $($_.InvocationInfo.Line.Trim())" | Add-Content -Path (Join-Path $script:AppFolder 'crash.log') } catch {}
        $script:AsyncPoll.Stop()
    }
})

# ============================================================================
#  Event wiring
# ============================================================================
$Search.Add_TextChanged({
    # placeholder vanishes instantly on the first keystroke, drifts back in when cleared
    if ([string]::IsNullOrEmpty($script:Search.Text)) {
        Set-Now $script:Hint $script:PropOpacity 1      # instant: animating inside the cached card would re-render it per frame
    } else {
        Set-Now $script:Hint $script:PropOpacity 0
    }
    Refresh-Ghost
    $script:Debounce.Stop(); $script:Debounce.Start()
})

# The preview panel follows the selection (instantly, like Spotlight).
$Results.Add_SelectionChanged({
    if ($script:InUpdate) { return }
    Update-Preview
})

$Window.Add_PreviewKeyDown({
    param($s, $e)
    # Ctrl+P = pin / unpin the selected application (stays at the top of the list)
    if ($e.Key -eq 'P' -and ([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Control)) {
        $sel = $script:Results.SelectedItem
        if ($sel -and $sel.Kind -eq 'app') { Toggle-Pin $sel.Name; Update-Results }
        elseif ($sel -and $sel.Kind -eq 'note') { $nn = Find-NoteByPath $sel.Target; if ($nn) { Toggle-NotePin $nn; $script:PvItem = $null; Update-Results } }
        $e.Handled = $true
        return
    }
    # Ctrl+Shift+C = copy the selected note's text
    if ($e.Key -eq 'C' -and ([System.Windows.Input.Keyboard]::Modifiers -eq ([System.Windows.Input.ModifierKeys]::Control -bor [System.Windows.Input.ModifierKeys]::Shift))) {
        $sel = $script:Results.SelectedItem
        if ($sel -and $sel.Kind -eq 'note') {
            $nn = Find-NoteByPath $sel.Target
            if ($nn) { [HaloClip]::SetText(($nn.DisplayTitle + "`r`n`r`n" + [HaloMarkdown]::ToPlain($nn.Body))); Hide-Spotlight }
            $e.Handled = $true
            return
        }
    }
    $ctrlOnly = ([System.Windows.Input.Keyboard]::Modifiers -eq [System.Windows.Input.ModifierKeys]::Control)
    if ($ctrlOnly -and $e.Key -in @('D1', 'D2', 'D3', 'D4', 'NumPad1', 'NumPad2', 'NumPad3', 'NumPad4')) {
        $ix = [int]([string]$e.Key).Substring(([string]$e.Key).Length - 1) - 1
        $m = $script:DockModes[$ix].Mode
        Set-Mode $(if ($script:Mode -eq $m) { $null } else { $m })
        $e.Handled = $true; return
    }
    if ($e.Key -eq 'Tab') { Toggle-PreviewPanel; $e.Handled = $true; return }
    if ($e.Key -eq 'Right' -and $script:Ghost.Visibility -eq 'Visible' -and $script:Search.CaretIndex -eq $script:Search.Text.Length) {
        $script:Search.Text = $script:GhostFull; $script:Search.CaretIndex = $script:Search.Text.Length
        $e.Handled = $true; return
    }
    if ($e.Key -eq 'Back' -and $script:Mode -and -not $script:Search.Text) { Set-Mode $null; $e.Handled = $true; return }
    switch ($e.Key) {
        'Escape' {
            # like Spotlight: first clear the query / leave the mode, then close
            if ($script:Search.Text) { $script:Search.Text = '' }
            elseif ($script:Mode) { Set-Mode $null }
            else { Hide-Spotlight }
            $e.Handled = $true
        }
        'Down' {
            if ($script:Results.Items.Count -gt 0) {
                $script:Results.SelectedIndex = [Math]::Min($script:Results.SelectedIndex + 1, $script:Results.Items.Count - 1)
                if ($script:Results.SelectedItem) { $script:Results.ScrollIntoView($script:Results.SelectedItem) }
            }
            $e.Handled = $true
        }
        'Up' {
            if ($script:Results.Items.Count -gt 0) {
                $script:Results.SelectedIndex = [Math]::Max($script:Results.SelectedIndex - 1, 0)
                if ($script:Results.SelectedItem) { $script:Results.ScrollIntoView($script:Results.SelectedItem) }
            }
            $e.Handled = $true
        }
        'Return' {
            if ($script:Debounce.IsEnabled) { $script:Debounce.Stop(); Update-Results }
            Invoke-Item2 $script:Results.SelectedItem
            $e.Handled = $true
        }
    }
})

$Results.Add_PreviewMouseLeftButtonUp({
    param($s, $e)
    $lbi = Get-ClickedListItem $e.OriginalSource
    if ($lbi -and $lbi.DataContext) { Invoke-Item2 $lbi.DataContext }
})

$Window.Add_Deactivated({ if (-not $script:Suppress -and $script:IsOpen) { Hide-Spotlight } })

for ($i = 0; $i -lt 4; $i++) {
    $btn = $script:DockBtns[$i]
    $btn.Tag = $i
    $btn.Add_MouseEnter({ param($s, $e) $k = [int]$s.Tag
        Animate-Spline $script:DockHov[$k] $script:PropOpacity $null 1 120 0.25 0.1 0.25 1
        if (-not $script:Expanded) { $sp = New-Spring 0.55 13; Animate $script:DockSc[$k] $script:PropScaleX 1.08 420 $sp; Animate $script:DockSc[$k] $script:PropScaleY 1.08 420 $sp } })
    $btn.Add_MouseLeave({ param($s, $e) $k = [int]$s.Tag
        Animate-Spline $script:DockHov[$k] $script:PropOpacity $null 0 200 0.25 0.1 0.25 1
        if (-not $script:Expanded) { $sp = New-Spring 0.6 12; Animate $script:DockSc[$k] $script:PropScaleX 1 480 $sp; Animate $script:DockSc[$k] $script:PropScaleY 1 480 $sp } })
    $btn.Add_MouseLeftButtonUp({ param($s, $e) Set-Mode $script:DockModes[[int]$s.Tag].Mode; $e.Handled = $true })
}

# ============================================================================
#  Create handle, acrylic, hotkey
# ============================================================================
$helper = New-Object System.Windows.Interop.WindowInteropHelper($Window)
$null = $helper.EnsureHandle()
$script:Handle = $helper.Handle

try { [SpotNative]::EnableAcrylic($script:Handle, 0xB0FBF6F2) } catch {}
try { [SpotNative]::MakeToolWindow($script:Handle) } catch {}

$script:HotkeyId = 1
$script:Source = [System.Windows.Interop.HwndSource]::FromHwnd($script:Handle)
$hook = [System.Windows.Interop.HwndSourceHook]{
    param($hwnd, $msg, $wParam, $lParam, $handled)
    if ($msg -eq 0x0312 -and $wParam.ToInt32() -eq $script:HotkeyId) {
        try {
            Toggle-Spotlight
        } catch {
            try { "$(Get-Date -Format o) toggle error: $($_.Exception.Message)" | Add-Content -Path (Join-Path $script:AppFolder 'crash.log') } catch {}
        }
    } elseif ($msg -eq 0x0312 -and $wParam.ToInt32() -eq 2) {   # Ctrl+Alt+N -> notes
        try { if ($script:IsOpen) { Hide-Spotlight }; Show-Notes } catch {}
    } elseif ($msg -eq 0x031D) {   # WM_CLIPBOARDUPDATE -> capture clipboard text history
        try {
            if ([System.Windows.Clipboard]::ContainsText()) { Add-ClipEntry ([System.Windows.Clipboard]::GetText()) }
        } catch {}
    }
    return [IntPtr]::Zero
}
$script:Source.AddHook($hook)
try { [SpotNative]::AddClipboardFormatListener($script:Handle) | Out-Null } catch {}

$MOD_ALT = 0x0001; $MOD_CONTROL = 0x0002; $MOD_NOREPEAT = 0x4000; $VK_SPACE = 0x20
$script:HotkeyLabel = 'Alt + Space'
$ok = [SpotNative]::RegisterHotKey($script:Handle, $script:HotkeyId, ($MOD_ALT -bor $MOD_NOREPEAT), $VK_SPACE)
if (-not $ok) {
    $script:HotkeyLabel = 'Ctrl + Alt + Space'
    $ok = [SpotNative]::RegisterHotKey($script:Handle, $script:HotkeyId, ($MOD_CONTROL -bor $MOD_ALT -bor $MOD_NOREPEAT), $VK_SPACE)
}
$script:NotesHotkey = $false
if ($script:Config.EnableNotes -and -not $SelfTest) {
    $script:NotesHotkey = [SpotNative]::RegisterHotKey($script:Handle, 2, ($MOD_CONTROL -bor $MOD_ALT -bor $MOD_NOREPEAT), 0x4E)   # N
}

Update-SearchIndex                          # compiled ranking index
if (-not $SelfTest) { Prefetch-AppIcons }   # crisp row icons load in the background
try { $null = Get-Recommendations } catch {}

if ($SelfTest) {
    $script:ShowPreview = $true   # the preview tests below exercise the panel
    # synchronous live fetch to validate currency end-to-end (online test only)
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $r = Invoke-RestMethod -Uri 'https://open.er-api.com/v6/latest/USD' -TimeoutSec 8
        if ($r.result -eq 'success') {
            $h = @{}; foreach ($p in $r.rates.PSObject.Properties) { $h[$p.Name] = [double]$p.Value }
            $script:Rates = $h; $script:RatesTime = Get-Date
        }
    } catch {}
    $half = Try-Math '7/2'
    $conv = Try-Currency '100 usd'
    $convStr = if ($conv) { (($conv | ForEach-Object { $_.Name }) -join ' / ') } else { 'n/a' }
    $eur = Try-Currency '50 eur to czk'
    $eurStr = if ($eur) { $eur[0].Name } else { 'n/a' }
    $cl = Get-Results 'claude'
    $clStr = if ($cl -and $cl.Count -gt 0) { "$($cl[0].Name) [$($cl[0].Kind)/$($cl[0].Launch)]" } else { 'n/a' }
    $u  = Try-Units '2 GB to MB';      $uStr  = if ($u)  { $u.Name }  else { 'n/a' }
    $u2 = Try-Units '100 km to mil';   $u2Str = if ($u2) { $u2.Name } else { 'n/a' }
    $pc = Try-Percent '20% z 1500';    $pcStr = if ($pc) { $pc.Name } else { 'n/a' }
    $dt = Try-Date 'dnes + 30 dní';    $dtStr = if ($dt) { $dt.Name } else { 'n/a' }
    $fz = (Get-Results 'vsc')[0].Name
    $fz2 = (Get-Results 'chr')[0].Name
    $cr = & $script:SbCrypto 'bitcoin' 'btc'
    $trn = & $script:SbTranslate 'hello' 'cs'
    $wx = & $script:SbWeather 'Praha'
    $def = & $script:SbDefine 'serendipity'
    # mirror Update-Results' flattening so test values match what the UI shows
    function FlatFirst($r) { $a = @($r); while ($a.Count -eq 1 -and ($a[0] -is [System.Array])) { $a = @($a[0]) }; return $a }
    Add-ClipEntry 'first clip'; Add-ClipEntry 'second clip'
    $clipItems = FlatFirst (Get-Results 'clip')
    $clip0 = "$($clipItems.Count) items, top='$($clipItems[0].Name)'"
    $script:Pins = @('claude'); $script:RecCache = $null
    $pin0 = (FlatFirst (Get-Recommendations))[0].Name
    $pinTop = (FlatFirst (Get-Results 'claude'))[0].Name
    $script:Pins = @(); $script:RecCache = $null
    $btSet = (FlatFirst (Get-Results 'bluetooth')) | Where-Object { $_.Launch -eq 'uri' -and $_.Target -like 'ms-settings:*' } | Select-Object -First 1
    $btStr = if ($btSet) { "$($btSet.Name) -> $($btSet.Target)" } else { 'n/a' }
    $filesRaw = & $script:SbFiles 'report' 5
    $filesStr = if ($filesRaw) { "ok ($((@($filesRaw -split "`n")).Count) lines)" } else { 'none/empty' }
    # robustness battery — no input may throw
    $battery = @('', ' ', 'a', 'ch', 'claude', '7/2', '2+2*3', '100 km to mil', '2 gb to mb',
                 '20 c to f', '20% z 1500', 'dnes + 30 dní', 'zítra - 2 týdny', 'btc', 'aapl',
                 'tr hello to cs', 'tr ahoj', 'počasí praha', 'vsc', 'g test', '((', '50%', '/0',
                 '1e999', 'café', '   spaces   ', '???', 'kg', '100', 'clip', 'clipboard', 'clip foo',
                 'def serendipity', 'def', 'define cat', 'bluetooth', 'wifi', 'report', 'halo settings',
                 '90 min to h', '2h 30m + 45min', '1:30 + 2:45', 'now + 90 min', 'teď - 2h', '1d 4h',
                 '2 h / 0', '1:75', '2h *', '× 3', '5 a', '100 m', '10:00', '3 days in hours', '1,5 h',
                 'n', 'note', 'notes', 'n x', 'n  ', '#', '#x', '##', 'poznámky', 'n #tag only')
    $thrown = @()
    foreach ($b in $battery) { try { $null = Get-Results $b } catch { $thrown += "$b => $($_.Exception.Message)" } }
    $batStr = if ($thrown.Count -eq 0) { "PASS ($($battery.Count) inputs)" } else { "FAIL: " + ($thrown -join ' | ') }

    # time calculator — exact expected first result (or $null = must not trigger)
    $nowExp = (Get-Date).AddMinutes(90)
    $nowName = if ($nowExp.Date -eq (Get-Date).Date) { $nowExp.ToString('HH:mm', $script:EnUS) } else { $nowExp.ToString('ddd d MMM, HH:mm', $script:EnUS) }
    $timeCases = @(
        @('90 min to h',          "$(Format-Num 1.5) hours"),
        @('3 days in hours',      '72 hours'),
        @('2h 30m + 45min',       '3 h 15 min'),
        @('1:30 + 2:45',          '4:15'),
        @('17:45 - 9:30',         '8:15'),
        @('9:30 - 17:45',         '-8:15'),
        @('1h 20m * 3',           '4 h'),
        @('3 * 20 min',           '1 h'),
        @('2 h / 3',              '40 min'),
        @('1d 4h 30m 15s',        '1 d 4 h 30 min 15 s'),
        @('2 hodiny a 30 minut',  '2 h 30 min'),
        @('2 hours and 30 minutes', '2 h 30 min'),
        @('150 min',              '2 h 30 min'),
        @('1 week to days',       '7 days'),
        @('1 day to hours',       '24 hours'),
        @('45 s to min',          "$(Format-Num 0.75) minutes"),
        @('0.5 h to min',         '30 minutes'),
        @('1,5 h to min',         '90 minutes'),
        @('30 m to s',            '1800 seconds'),
        @('3600 s',               '1 h'),
        @('1:30:15 + 0:00:45',    '1:31'),
        @('now + 90 min',         $nowName),
        @('100 m',                $null),
        @('14:30',                $null),
        @('2h + 3',               $null),
        @('2 h / 0',              $null),
        @('1:75',                 $null),
        @('2h * 3h',              $null),
        @('2 +',                  $null),
        @('teď + 2 dny',          $null),
        @('100 km to mil',        $null),
        @('7/2',                  $null)
    )
    $tf = @()
    foreach ($c in $timeCases) {
        try {
            $r = Try-Time $c[0]
            $got = if ($r) { @($r)[0].Name } else { $null }
            if ($got -ne $c[1]) { $tf += "'$($c[0])' => '$got' (expected '$($c[1])')" }
        } catch { $tf += "'$($c[0])' THREW $($_.Exception.Message)" }
    }
    $timeStr = if ($tf.Count -eq 0) { "PASS ($($timeCases.Count))" } else { 'FAIL: ' + ($tf -join ' | ') }

    # preview panel — every kind of result must render without an error
    $pv = @()
    $pv += @(FlatFirst (Get-Results 'claude'))[0]
    $pv += @(FlatFirst (Get-Results 'bluetooth') | Where-Object { $_.Kind -eq 'app' })[0]
    $pv += @(FlatFirst (Get-Results 'zzqx'))[0]                       # web search
    $pv += @(FlatFirst (Get-Results '2+2*3') | Where-Object { $_.Kind -eq 'math' })[0]
    $pv += @(FlatFirst (Get-Results '2h 30m + 45min') | Where-Object { $_.Kind -eq 'conv' })[0]
    $pv += @(FlatFirst (Get-Results 'clip'))[0]
    $pv += (New-InfoItem 'Getting weather for "Praha"...' 'Open-Meteo')
    $fileIt = New-Object SpotItem; $fileIt.Kind = 'file'; $fileIt.Launch = 'exe'; $fileIt.Name = 'README.md'
    $fileIt.Target = Join-Path $script:AppFolder 'README.md'; $fileIt.Icon = Get-FileIcon $fileIt.Target
    $pv += $fileIt
    $dirIt = New-Object SpotItem; $dirIt.Kind = 'file'; $dirIt.Launch = 'exe'; $dirIt.Name = 'SpotlightLauncher'
    $dirIt.Target = $script:AppFolder; $dirIt.Icon = Get-GenericIcon
    $pv += $dirIt
    $imgPath = Get-ChildItem "$env:WINDIR\Web\Wallpaper" -Recurse -Include *.jpg -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName
    if ($imgPath) {
        $imgIt = New-Object SpotItem; $imgIt.Kind = 'file'; $imgIt.Launch = 'exe'; $imgIt.Name = Split-Path $imgPath -Leaf
        $imgIt.Target = $imgPath; $imgIt.Icon = Get-FileIcon $imgPath
        $pv += $imgIt
    }
    $ct = New-Object SpotItem; $ct.Kind = 'contact'; $ct.Name = 'Jana Novakova'; $ct.Target = 'mailto:jana@example.com'
    $pv += $ct
    $pv = @($pv | Where-Object { $_ })
    $script:PreviewErrors = @()
    $script:Results.ItemsSource = $pv
    $pvKinds = @()
    for ($ix = 0; $ix -lt $pv.Count; $ix++) {
        $script:Results.SelectedIndex = $ix
        Update-Preview
        $pvKinds += "$($pv[$ix].Kind):$(@($script:PvMeta.ItemsSource).Count)"
    }
    $pvStr = if ($script:PreviewErrors.Count -eq 0) { "PASS ($($pv.Count) kinds: $($pvKinds -join ','))" } else { 'FAIL: ' + ($script:PreviewErrors -join ' | ') }
    # real shell images: an app icon + a photo thumbnail
    $iconOk = [HaloShell]::Request("$env:WINDIR\explorer.exe", 128, [HaloShell]::ICONONLY, 4000)
    $iconImg = [HaloShell]::Get([HaloShell]::Key("$env:WINDIR\explorer.exe", 128, [HaloShell]::ICONONLY))
    $thumbStr = 'no sample image'
    if ($imgPath) {
        [void][HaloShell]::Request($imgPath, 384, [HaloShell]::THUMBNAILONLY, 6000)
        $th = [HaloShell]::Get([HaloShell]::Key($imgPath, 384, [HaloShell]::THUMBNAILONLY))
        $thumbStr = if ($th) { "$($th.PixelWidth)x$($th.PixelHeight)" } else { 'FAIL' }
    }
    $iconStr = if ($iconImg) { "$($iconImg.PixelWidth)x$($iconImg.PixelHeight)" } else { "FAIL(ready=$iconOk)" }
    $bd = [HaloBackdrop]::Capture(0, 0, 420, 300, 18, 1.7, 0.6, 0)
    $bdStr = if ($bd) { "$($bd.PixelWidth)x$($bd.PixelHeight)" } else { 'FAIL' }

    # notes — run against a throw-away folder, never the user's real notes
    $noteStr = 'n/a'
    try {
        $ntDir = Join-Path $env:TEMP "halo-selftest-notes-$PID"
        [HaloNotes]::Load($ntDir); $script:NotesLoaded = $true; $script:NotesLastScan = Get-Date
        $nf = @()
        $q1 = @(FlatFirst (Get-Results 'n Koupit mléko #nakup'))
        if ($q1[0].Kind -ne 'note-new') { $nf += "quick-capture row=$($q1[0].Kind)" }
        Save-QuickNote 'Koupit mléko #nakup' $false
        $script:QuickCloseTimer.Stop()
        if (-not (Get-ChildItem $ntDir -Filter *.md)) { $nf += 'quick note not saved' }
        [void][HaloNotes]::Create('Projekt Halo', "Nápady #work`n- [ ] export`n- [x] sdílení", $true)
        $q2 = @(FlatFirst (Get-Results 'notes') | Where-Object { $_.Kind -eq 'note' })
        if ($q2.Count -ne 2) { $nf += "notes list=$($q2.Count)" }
        $q3 = @(FlatFirst (Get-Results '#work') | Where-Object { $_.Kind -eq 'note' })
        if ($q3.Count -ne 1 -or $q3[0].Name -ne 'Projekt Halo') { $nf += "tag filter=$($q3.Count)" }
        $q4 = @(FlatFirst (Get-Results 'mléko') | Where-Object { $_.Kind -eq 'note' })
        if ($q4.Count -ne 1) { $nf += "search=$($q4.Count)" }
        $script:PreviewErrors = @()
        $script:Results.ItemsSource = @($q1[0], $q2[0], $q4[0]); $script:PvItem = $null
        for ($ix = 0; $ix -lt 3; $ix++) { $script:Results.SelectedIndex = $ix; $script:PvItem = $null; Update-Preview }
        if ($script:PreviewErrors.Count) { $nf += "preview: $($script:PreviewErrors -join ';')" }
        # window logic (not shown): new note, edit, autosave, pin, duplicate, delete + undo
        Initialize-NotesWindow
        Refresh-TagBar; Refresh-NoteList
        New-NoteInWindow 'Selftest note'
        $script:NW.EdBody.Text = "line one #selftest`n- item"
        Save-CurrentNote
        $cur = $script:NCur
        if (-not $cur -or $cur.IsNew -or -not (Test-Path -LiteralPath $cur.Path)) { $nf += 'editor autosave' }
        Toggle-NotePin $cur
        if (-not ([HaloNotes]::TryParse($cur.Path)).Pinned) { $nf += 'pin not persisted' }
        Duplicate-CurrentNote
        if (@([HaloNotes]::All).Count -ne 4) { $nf += "after duplicate=$(@([HaloNotes]::All).Count)" }
        $html = [HaloMarkdown]::ToHtmlPage($cur.DisplayTitle, $cur.Body, (Get-NoteMeta $cur))
        if ($html -notmatch '<li>item</li>' -or $html -notmatch 'class="tag">#selftest') { $nf += 'html export' }
        $blank = [HaloNotes]::Create('', '', $false); $txt = [HaloNotes]::Delete($blank)
        if ([HaloNotes]::All.Contains($blank)) { $nf += 'delete' }
        Close-CurrentNote
        $noteStr = if ($nf.Count -eq 0) { "PASS ($(@(Get-ChildItem $ntDir -Filter *.md).Count) files)" } else { 'FAIL: ' + ($nf -join ' | ') }
    } catch { $noteStr = "FAIL: $($_.Exception.Message) @ $($_.InvocationInfo.ScriptLineNumber)" }
    finally { try { Remove-Item $ntDir -Recurse -Force -ErrorAction SilentlyContinue } catch {} }

    # Spotlight-style shell: idle = nothing, round-button modes, category chips, inline completion
    $mf = @()
    if (@(Get-Results '' | Where-Object { $_ }).Count -ne 0) { $mf += 'idle not empty' }
    Set-Mode 'apps';  $ma = @(FlatFirst (Get-Results ''));     if ($ma.Count -lt 20 -or $ma[0].Kind -ne 'app') { $mf += "apps=$($ma.Count)" }
    Set-Mode 'files'; $mfi = @(FlatFirst (Get-Results 'ab'));  if ($mfi[0].Kind -ne 'info') { $mf += 'files hint' }
    Set-Mode 'clip';  $mc = @(FlatFirst (Get-Results ''));     if ($mc.Count -lt 1) { $mf += 'clip' }
    Set-Mode 'notes'; $mn = @(FlatFirst (Get-Results ''));     if ($mn.Count -lt 1) { $mf += 'notes' }
    Set-Mode $null
    if (-not $script:Panel -or $script:ScopeChip.Visibility -ne 'Collapsed') { $mf += 'mode reset' }
    $script:Search.Text = 'clau'; $script:Search.CaretIndex = 4; Update-Results
    if ($script:GhostFull -ne 'Claude') { $mf += "ghost='$($script:GhostFull)'" }
    $script:Search.Text = '2+2'; Update-Results
    $catsNow = @($script:Chips.Children | ForEach-Object { $_.Tag })
    if ($catsNow.Count -lt 2) { $mf += "chips=$($catsNow -join ',')" }
    $script:Search.Text = ''; Update-Results
    if ($script:PanelClip.Rect.Width -ne $script:BarW -or $script:PanelClip.Rect.Height -ne $script:BarH) { $mf += "collapsed clip=$($script:PanelClip.Rect)" }
    $modeStr = if ($mf.Count -eq 0) { "PASS (apps $($ma.Count), chips '$($catsNow -join ',')')" } else { 'FAIL: ' + ($mf -join ' | ') }
    $benchQ = @('c','cl','cla','claude','vsc','chr','term','set','2h 30m + 45min','100 usd','zzqx')
    $null = Get-Results 'warm'
    $sw = [Diagnostics.Stopwatch]::StartNew()
    for ($rep = 0; $rep -lt 5; $rep++) { foreach ($bq in $benchQ) { $null = Get-Results $bq } }
    $benchStr = '{0:0.0} ms/query' -f ($sw.Elapsed.TotalMilliseconds / (5 * $benchQ.Count))
    "SELFTEST OK | shell=$modeStr | notes=$noteStr | search=$benchStr | idx=$($script:Index.Count) | battery=$batStr | time=$timeStr | preview=$pvStr | icon=$iconStr | thumb=$thumbStr | backdrop=$bdStr | settings='$btStr' | files=$filesStr | 2GB=$uStr | date=$dtStr | fuzzy(vsc)='$fz' | crypto='$cr' | tr='$trn' | clip0='$clip0' | pinTop='$pinTop' | reg=$ok"
    try { [SpotNative]::UnregisterHotKey($script:Handle, $script:HotkeyId) | Out-Null } catch {}
    return
}

# ============================================================================
#  Warm up the overlay: realize it once, invisibly (Opacity 0, not activated),
#  and leave it shown. From now on opening/closing only animates Opacity —
#  so Windows never flashes a transparent window on Show().
# ============================================================================
try {
    Position-Window
    $script:Window.Opacity = 0
    $script:Window.Visibility = 'Visible'
    $script:Window.Show()
} catch {}

# Warm-up while still invisible: build the default list, walk every recommendation once
# (loads big icons + app details into the caches) and run each animation / capture code
# path one time — so even the very first Alt+Space opens without a hitch.
try {
    Update-Results
    $n = @($script:Results.ItemsSource).Count
    for ($i = 0; $i -lt $n; $i++) { $script:Results.SelectedIndex = $i }
    if ($n -gt 0) { $script:Results.SelectedIndex = 0 }
    Start-Backdrop; Complete-Backdrop
    if ($script:Config.EnableNotes) { Ensure-Notes; $null = Get-NoteIcon $script:RowIconPx; $null = Get-NoteIcon $script:RowIconPx 'new' }
    $warm = New-Object System.Windows.Media.TranslateTransform
    Animate-Spline $warm $script:PropX 0 1 16 0.2 0.6 0.35 1
    Animate $warm $script:PropX 0 16
    Enable-CardCache; $script:Card.CacheMode = $null
    $script:Window.UpdateLayout()
} catch {}
# Warm the search paths (interpreted -> compiled) while Halo is still invisible.
try {
    foreach ($round in 1..3) {
        foreach ($wq in 'c', 'cl', 'cla', 'claude', 'vsc', 'set', 'notes', '#x', '2+2', '90 min to h', '100 km to mil', 'readme', 'xyzzyq') {
            $script:Search.Text = $wq; $script:Search.CaretIndex = $wq.Length; Update-Results
        }
    }
    foreach ($m in 'apps', 'notes', 'clip') { $script:Mode = $m; Update-Results }
    $script:Mode = $null; $script:FilePendingQ = $null; $script:FileTimer.Stop()
    $script:Search.Text = ''; Update-Results
} catch {}
# Prepare every app row (icon + item) in small idle chunks, after the icon prefetch has had a head start.
$script:PrepIx = 0
$script:PrepTimer = New-Object System.Windows.Threading.DispatcherTimer ([System.Windows.Threading.DispatcherPriority]::ApplicationIdle)
$script:PrepTimer.Interval = [TimeSpan]::FromMilliseconds(120)
$script:PrepTimer.Add_Tick({
    try {
        if ($script:IsOpen) { return }
        $ix = @($script:Index)
        $end = [Math]::Min($script:PrepIx + 12, $ix.Count)
        for (; $script:PrepIx -lt $end; $script:PrepIx++) { [void](New-AppItem $ix[$script:PrepIx]) }
        if ($script:PrepIx -ge $ix.Count) { $script:PrepTimer.Stop() }
    } catch { $script:PrepTimer.Stop() }
})
if (-not $SelfTest) { $script:PrepTimer.Start() }

# start lean: compact the heap a moment after start-up, trim the working set later
$script:MemTimer.Start()

# ============================================================================
#  Settings window
# ============================================================================
function Apply-Config {
    $script:Hint.Text = [string]$script:Config.Placeholder
    $script:IconCache = @{}
    $script:RecCache  = $null
    $script:Index = Build-Index
    Update-SearchIndex
    Prefetch-AppIcons
    $script:Contacts = if ($script:Config.EnableContacts) { Build-Contacts } else { New-Object System.Collections.Generic.List[object] }
    try { $null = Get-Recommendations } catch {}
}
function Open-Settings {
    try { if ($script:SettingsWin -and $script:SettingsWin.IsVisible) { $script:SettingsWin.Activate() | Out-Null; return } } catch {}
    $sx = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Halo Settings" Width="470" SizeToContent="Height" ResizeMode="NoResize"
        WindowStartupLocation="CenterScreen" Background="#FFF5F6FA"
        FontFamily="Segoe UI Variable Text, Segoe UI" UseLayoutRounding="True">
  <StackPanel Margin="24">
    <TextBlock Text="Halo Settings" FontSize="22" FontWeight="SemiBold" Foreground="#FF1C1C1E" Margin="0,0,0,16"/>
    <TextBlock Text="PLACEHOLDER TEXT" FontSize="11" Foreground="#FF8E8E93" Margin="0,0,0,4"/>
    <TextBox Name="TbPlaceholder" FontSize="14" Padding="7,5" Background="White" BorderBrush="#FFD0D0D6"/>
    <TextBlock Text="SEARCH SOURCES" FontSize="11" Foreground="#FF8E8E93" Margin="0,18,0,6"/>
    <UniformGrid Columns="2">
      <CheckBox Name="CkApps" Content="Applications" Margin="0,4"/>
      <CheckBox Name="CkFiles" Content="Files (index)" Margin="0,4"/>
      <CheckBox Name="CkSettings" Content="Settings pages" Margin="0,4"/>
      <CheckBox Name="CkContacts" Content="Contacts / email" Margin="0,4"/>
      <CheckBox Name="CkCalc" Content="Calculator &amp; units" Margin="0,4"/>
      <CheckBox Name="CkFinance" Content="Currency / crypto / stocks" Margin="0,4"/>
      <CheckBox Name="CkWeather" Content="Weather" Margin="0,4"/>
      <CheckBox Name="CkTranslate" Content="Translator" Margin="0,4"/>
      <CheckBox Name="CkDictionary" Content="Dictionary" Margin="0,4"/>
      <CheckBox Name="CkClipboard" Content="Clipboard history" Margin="0,4"/>
      <CheckBox Name="CkNotes" Content="Notes" Margin="0,4"/>
      <CheckBox Name="CkWeb" Content="Web search" Margin="0,4"/>
    </UniformGrid>
    <Grid Margin="0,16,0,0">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <StackPanel Grid.Column="0" Margin="0,0,8,0">
        <TextBlock Text="MAX FILE RESULTS" FontSize="11" Foreground="#FF8E8E93" Margin="0,0,0,4"/>
        <TextBox Name="TbMaxFiles" FontSize="14" Padding="7,5" Background="White" BorderBrush="#FFD0D0D6"/>
      </StackPanel>
      <StackPanel Grid.Column="1" Margin="8,0,0,0">
        <TextBlock Text="DEFAULT TRANSLATE LANGUAGE" FontSize="11" Foreground="#FF8E8E93" Margin="0,0,0,4"/>
        <TextBox Name="TbTranslate" FontSize="14" Padding="7,5" Background="White" BorderBrush="#FFD0D0D6"/>
      </StackPanel>
    </Grid>
    <Grid Margin="0,12,0,0">
      <StackPanel>
        <TextBlock Text="NOTES FOLDER (empty = Documents\Halo Notes)" FontSize="11" Foreground="#FF8E8E93" Margin="0,0,0,4"/>
        <TextBox Name="TbNotesFolder" FontSize="14" Padding="7,5" Background="White" BorderBrush="#FFD0D0D6"/>
      </StackPanel>
    </Grid>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,22,0,0">
      <Button Name="BtnSave" Content="Save" Width="96" Height="32" Margin="0,0,8,0"/>
      <Button Name="BtnCancel" Content="Cancel" Width="96" Height="32"/>
    </StackPanel>
  </StackPanel>
</Window>
'@
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml]$sx)))
    $script:SettingsWin = $w
    $w.FindName('TbPlaceholder').Text = [string]$script:Config.Placeholder
    $w.FindName('TbMaxFiles').Text    = [string]$script:Config.MaxFiles
    $w.FindName('TbTranslate').Text   = [string]$script:Config.TranslateTo
    $w.FindName('CkApps').IsChecked       = [bool]$script:Config.EnableApps
    $w.FindName('CkFiles').IsChecked      = [bool]$script:Config.EnableFiles
    $w.FindName('CkSettings').IsChecked   = [bool]$script:Config.EnableSettings
    $w.FindName('CkContacts').IsChecked   = [bool]$script:Config.EnableContacts
    $w.FindName('CkCalc').IsChecked       = [bool]$script:Config.EnableCalculator
    $w.FindName('CkFinance').IsChecked    = [bool]$script:Config.EnableFinance
    $w.FindName('CkWeather').IsChecked    = [bool]$script:Config.EnableWeather
    $w.FindName('CkTranslate').IsChecked  = [bool]$script:Config.EnableTranslate
    $w.FindName('CkDictionary').IsChecked = [bool]$script:Config.EnableDictionary
    $w.FindName('CkClipboard').IsChecked  = [bool]$script:Config.EnableClipboard
    $w.FindName('CkNotes').IsChecked      = [bool]$script:Config.EnableNotes
    $w.FindName('TbNotesFolder').Text     = [string]$script:Config.NotesFolder
    $w.FindName('CkWeb').IsChecked        = [bool]$script:Config.EnableWeb
    $w.FindName('BtnCancel').Add_Click({ $script:SettingsWin.Close() })
    $w.FindName('BtnSave').Add_Click({
        $sw = $script:SettingsWin
        $pl = $sw.FindName('TbPlaceholder').Text; if ($pl) { $script:Config.Placeholder = $pl }
        $script:Config.EnableApps       = [bool]$sw.FindName('CkApps').IsChecked
        $script:Config.EnableFiles      = [bool]$sw.FindName('CkFiles').IsChecked
        $script:Config.EnableSettings   = [bool]$sw.FindName('CkSettings').IsChecked
        $script:Config.EnableContacts   = [bool]$sw.FindName('CkContacts').IsChecked
        $script:Config.EnableCalculator = [bool]$sw.FindName('CkCalc').IsChecked
        $script:Config.EnableFinance    = [bool]$sw.FindName('CkFinance').IsChecked
        $script:Config.EnableWeather    = [bool]$sw.FindName('CkWeather').IsChecked
        $script:Config.EnableTranslate  = [bool]$sw.FindName('CkTranslate').IsChecked
        $script:Config.EnableDictionary = [bool]$sw.FindName('CkDictionary').IsChecked
        $script:Config.EnableClipboard  = [bool]$sw.FindName('CkClipboard').IsChecked
        $script:Config.EnableNotes      = [bool]$sw.FindName('CkNotes').IsChecked
        $nf = ([string]$sw.FindName('TbNotesFolder').Text).Trim()
        if ($nf -ne [string]$script:Config.NotesFolder) { Flush-Notes; $script:Config.NotesFolder = $nf; $script:NotesLoaded = $false; if ($script:NotesWin) { $script:NotesWin.Hide() } }
        $script:Config.EnableWeb        = [bool]$sw.FindName('CkWeb').IsChecked
        $mf = 6; [void][int]::TryParse([string]$sw.FindName('TbMaxFiles').Text, [ref]$mf); $script:Config.MaxFiles = [Math]::Max(1, [Math]::Min(20, $mf))
        $tl = ([string]$sw.FindName('TbTranslate').Text).Trim(); if ($tl.Length -ge 2) { $script:Config.TranslateTo = $tl.Substring(0,2).ToLower() }
        Save-Config
        Apply-Config
        $sw.Close()
    })
    $w.Show(); $w.Activate() | Out-Null
}

# ============================================================================
#  Tray icon
# ============================================================================
$notify = New-Object System.Windows.Forms.NotifyIcon
try { $notify.Icon = [System.Drawing.Icon]::ExtractAssociatedIcon("$env:WINDIR\explorer.exe") } catch { $notify.Icon = [System.Drawing.SystemIcons]::Application }
$notify.Text = "$($script:AppName)  ($($script:HotkeyLabel))"
$notify.Visible = $true

$menu = New-Object System.Windows.Forms.ContextMenuStrip
$miOpen = $menu.Items.Add("Open  ($($script:HotkeyLabel))")
$miNotes = $menu.Items.Add('Notes...' + $(if ($script:NotesHotkey) { '   (Ctrl+Alt+N)' } else { '' }))
$miNotes.Add_Click({ Show-Notes })
$miSettings = $menu.Items.Add('Settings...')
$miReindex = $menu.Items.Add('Reload apps')
$null = $menu.Items.Add('-')
$miExit = $menu.Items.Add('Quit')
$notify.ContextMenuStrip = $menu

$miOpen.Add_Click({ Show-Spotlight })
$notify.Add_DoubleClick({ Show-Spotlight })
$miSettings.Add_Click({ Open-Settings })
$miReindex.Add_Click({ Apply-Config })

$script:Dispatcher = [System.Windows.Threading.Dispatcher]::CurrentDispatcher
$miExit.Add_Click({
    Flush-Notes
    try { [SpotNative]::UnregisterHotKey($script:Handle, 2) | Out-Null } catch {}
    try { [SpotNative]::UnregisterHotKey($script:Handle, $script:HotkeyId) | Out-Null } catch {}
    try { [SpotNative]::RemoveClipboardFormatListener($script:Handle) | Out-Null } catch {}
    $notify.Visible = $false
    $notify.Dispose()
    $script:Dispatcher.InvokeShutdown()
})

# Live status for diagnostics / verification.
try {
    "pid=$PID`nname=$($script:AppName)`nhotkey=$($script:HotkeyLabel)`nregistered=$ok`nindexed=$($script:Index.Count)`nstarted=$(Get-Date -Format o)" |
        Set-Content -Path (Join-Path $script:AppFolder 'status.txt') -Encoding UTF8
} catch {}

$notify.BalloonTipTitle = "$($script:AppName) is running"
$notify.BalloonTipText  = "Press $($script:HotkeyLabel) to open."
$notify.ShowBalloonTip(3000)

# ============================================================================
#  Safety net — never let a callback exception kill the app
# ============================================================================
# Developer hook: HALO_AUTOTEST=<path to a .ps1> is dot-sourced here (after everything is
# set up) so a test script can drive Halo from the inside — no synthetic keyboard input.
if ($env:HALO_AUTOTEST -and (Test-Path -LiteralPath $env:HALO_AUTOTEST)) { try { . $env:HALO_AUTOTEST } catch {} }
$script:Dispatcher.add_UnhandledException({
    param($s, $e)
    try {
        "$(Get-Date -Format o) UNHANDLED: $($e.Exception.GetType().Name): $($e.Exception.Message)`n$($e.Exception.StackTrace)`n" |
            Add-Content -Path (Join-Path $script:AppFolder 'crash.log')
    } catch {}
    $e.Handled = $true   # keep running no matter what
})

# ============================================================================
#  Pump messages, release mutex on shutdown
# ============================================================================
try {
    [System.Windows.Threading.Dispatcher]::Run()
} finally {
    try { if ($script:Mutex) { $script:Mutex.ReleaseMutex(); $script:Mutex.Dispose() } } catch {}
}
