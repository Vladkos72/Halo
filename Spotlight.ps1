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

# ---- Result item type (real .NET class so WPF binding works) ---------------
if (-not ('SpotItem' -as [type])) {
Add-Type -ReferencedAssemblies PresentationCore, WindowsBase -TypeDefinition @'
    public class SpotItem {
        public string Name { get; set; }
        public string Subtitle { get; set; }
        public System.Windows.Media.ImageSource Icon { get; set; }
        public string Target { get; set; }   // path / url / value / AUMID
        public string Kind { get; set; }      // app | web | math | conv | info
        public string Launch { get; set; }    // exe | appsfolder | uri
    }
'@
}

# ---- Single-instance guard (skip during self-test) -------------------------
if (-not $SelfTest) {
    $createdNew = $false
    $script:Mutex = New-Object System.Threading.Mutex($true, 'Global\Halo_ZenBook_Launcher', [ref]$createdNew)
    if (-not $createdNew) { return }   # another instance already owns the hotkey
}

# ============================================================================
#  XAML  —  the window
# ============================================================================
$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        ShowInTaskbar="False" ResizeMode="NoResize" Topmost="True"
        FontFamily="Segoe UI Variable Text, Segoe UI" Width="680" SizeToContent="Height"
        WindowStartupLocation="Manual" ShowActivated="False" Opacity="0"
        UseLayoutRounding="True" SnapsToDevicePixels="True"
        TextOptions.TextFormattingMode="Display" TextOptions.TextRenderingMode="ClearType"
        RenderOptions.BitmapScalingMode="HighQuality">
  <Window.Resources>
    <Style TargetType="ListBoxItem">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ListBoxItem">
            <Border x:Name="Bd" CornerRadius="9" Background="Transparent" Padding="12,9" Margin="8,1">
              <ContentPresenter VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsSelected" Value="True">
                <Setter TargetName="Bd" Property="Background">
                  <Setter.Value>
                    <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
                      <GradientStop Offset="0" Color="#FF3D7DFB"/>
                      <GradientStop Offset="1" Color="#FF2A66E8"/>
                    </LinearGradientBrush>
                  </Setter.Value>
                </Setter>
              </Trigger>
              <MultiTrigger>
                <MultiTrigger.Conditions>
                  <Condition Property="IsMouseOver" Value="True"/>
                  <Condition Property="IsSelected" Value="False"/>
                </MultiTrigger.Conditions>
                <Setter TargetName="Bd" Property="Background" Value="#14000000"/>
              </MultiTrigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Border CornerRadius="20" Margin="30" BorderBrush="#73FFFFFF" BorderThickness="1"
          Background="#C8F4F6FB" RenderTransformOrigin="0.5,0.4">
    <Border.RenderTransform>
      <ScaleTransform x:Name="CardScale" ScaleX="1" ScaleY="1"/>
    </Border.RenderTransform>
    <Border.Effect>
      <DropShadowEffect BlurRadius="60" ShadowDepth="0" Opacity="0.55" Color="#000000"/>
    </Border.Effect>
    <StackPanel>
      <Grid Margin="24,19,24,15">
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="Auto"/>
          <ColumnDefinition Width="*"/>
        </Grid.ColumnDefinitions>
        <Grid Grid.Column="0" Width="26" Height="26" VerticalAlignment="Center" Margin="1,0,18,0">
          <Ellipse Width="15" Height="15" HorizontalAlignment="Left" VerticalAlignment="Top"
                   Margin="1,1,0,0" Stroke="#FF48484A" StrokeThickness="2.2"/>
          <Line X1="13.5" Y1="13.5" X2="19.5" Y2="19.5" Stroke="#FF48484A" StrokeThickness="2.4"
                StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
        </Grid>
        <Grid Grid.Column="1">
          <TextBlock Name="Hint" Foreground="#FF9A9AA0" FontSize="28" FontWeight="Normal"
                     FontFamily="Segoe UI Variable Display, Segoe UI" VerticalAlignment="Center"
                     IsHitTestVisible="False" Margin="2,0,0,0"/>
          <TextBox Name="SearchBox" Background="Transparent" BorderThickness="0"
                   Foreground="#FF1C1C1E" CaretBrush="#FF0A84FF" FontSize="28" FontWeight="Normal"
                   FontFamily="Segoe UI Variable Display, Segoe UI"
                   VerticalAlignment="Center" VerticalContentAlignment="Center"/>
        </Grid>
      </Grid>
      <Border Name="Sep" Height="1" Background="#1A000000" Margin="0"/>
      <ListBox Name="Results" Background="Transparent" BorderThickness="0" Foreground="White"
               MaxHeight="438" Margin="8,8,8,12" Focusable="False"
               VirtualizingStackPanel.IsVirtualizing="True"
               ScrollViewer.HorizontalScrollBarVisibility="Disabled"
               ScrollViewer.VerticalScrollBarVisibility="Auto">
        <ListBox.ItemContainerStyle>
          <Style TargetType="ListBoxItem" BasedOn="{StaticResource {x:Type ListBoxItem}}"/>
        </ListBox.ItemContainerStyle>
        <ListBox.ItemTemplate>
          <DataTemplate>
            <Grid>
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="42"/>
                <ColumnDefinition Width="*"/>
              </Grid.ColumnDefinitions>
              <Image Grid.Column="0" Source="{Binding Icon}" Width="30" Height="30"
                     VerticalAlignment="Center" SnapsToDevicePixels="True"/>
              <StackPanel Grid.Column="1" VerticalAlignment="Center" Margin="14,0,0,0">
                <TextBlock Text="{Binding Name}" FontSize="16" TextTrimming="CharacterEllipsis">
                  <TextBlock.Style>
                    <Style TargetType="TextBlock">
                      <Setter Property="Foreground" Value="#FF1D1D1F"/>
                      <Style.Triggers>
                        <DataTrigger Binding="{Binding IsSelected, RelativeSource={RelativeSource AncestorType={x:Type ListBoxItem}}}" Value="True">
                          <Setter Property="Foreground" Value="#FFFFFFFF"/>
                        </DataTrigger>
                      </Style.Triggers>
                    </Style>
                  </TextBlock.Style>
                </TextBlock>
                <TextBlock Text="{Binding Subtitle}" FontSize="12" TextTrimming="CharacterEllipsis">
                  <TextBlock.Style>
                    <Style TargetType="TextBlock">
                      <Setter Property="Foreground" Value="#FF6E6E73"/>
                      <Style.Triggers>
                        <DataTrigger Binding="{Binding IsSelected, RelativeSource={RelativeSource AncestorType={x:Type ListBoxItem}}}" Value="True">
                          <Setter Property="Foreground" Value="#E6FFFFFF"/>
                        </DataTrigger>
                      </Style.Triggers>
                    </Style>
                  </TextBlock.Style>
                </TextBlock>
              </StackPanel>
            </Grid>
          </DataTemplate>
        </ListBox.ItemTemplate>
      </ListBox>
    </StackPanel>
  </Border>
</Window>
'@

$reader  = New-Object System.Xml.XmlNodeReader ([xml]$xaml)
$Window  = [Windows.Markup.XamlReader]::Load($reader)
$Search  = $Window.FindName('SearchBox')
$Results = $Window.FindName('Results')
$Hint    = $Window.FindName('Hint')
$script:CardScale = $Window.FindName('CardScale')
$Hint.Text = $script:Config.Placeholder

$script:Window    = $Window
$script:Search    = $Search
$script:Results   = $Results
$script:Hint      = $Hint
$script:IconCache   = @{}
$script:GenericIcon = $null
$script:AppxMap     = @{}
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
    @{ Name='time';     Units=@{ ms=0.001; s=1.0; sec=1.0; min=60.0; h=3600.0; hod=3600.0; den=86400.0; day=86400.0; days=86400.0; 'týden'=604800.0; week=604800.0 } }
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

# Resolve a Store/UWP app's tile logo from its package manifest (best-effort).
function Get-UwpIcon([string]$appid) {
    if (-not $appid) { return $null }
    if ($script:IconCache.ContainsKey($appid)) { return $script:IconCache[$appid] }
    $img = $null
    try {
        $fam = $appid.Split('!')[0]
        $loc = $script:AppxMap[$fam]
        if ($loc) {
            $man = Join-Path $loc 'AppxManifest.xml'
            if (Test-Path $man) {
                [xml]$x = Get-Content $man -Raw
                $apps = @($x.Package.Applications.Application)
                $appName = if ($appid.Contains('!')) { $appid.Split('!')[1] } else { $null }
                $app = $null
                if ($appName) { $app = $apps | Where-Object { $_.Id -eq $appName } | Select-Object -First 1 }
                if (-not $app) { $app = $apps | Select-Object -First 1 }
                $logo = $app.VisualElements.Square44x44Logo
                if (-not $logo) { $logo = $app.VisualElements.Logo }
                if ($logo) {
                    $rel   = $logo -replace '/', '\'
                    $bdir  = Join-Path $loc (Split-Path $rel -Parent)
                    $bname = [System.IO.Path]::GetFileNameWithoutExtension($rel)
                    $ext   = [System.IO.Path]::GetExtension($rel)
                    $file  = $null
                    if (Test-Path $bdir) {
                        $cands = Get-ChildItem -Path $bdir -Filter "$bname*$ext" -File -ErrorAction SilentlyContinue
                        # prefer transparent (unplated) > high-res scale-200 > any targetsize > plain
                        if (-not $file) { $file = $cands | Where-Object { $_.Name -match 'altform-unplated' } | Sort-Object Length -Descending | Select-Object -First 1 }
                        if (-not $file) { $file = $cands | Where-Object { $_.Name -match 'scale-200' } | Select-Object -First 1 }
                        if (-not $file) { $file = $cands | Where-Object { $_.Name -match 'targetsize' } | Select-Object -First 1 }
                        if (-not $file) { $file = $cands | Select-Object -First 1 }
                    }
                    if ($file) {
                        $bi = New-Object System.Windows.Media.Imaging.BitmapImage
                        $bi.BeginInit()
                        $bi.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
                        $bi.UriSource = New-Object System.Uri($file.FullName)
                        $bi.DecodePixelWidth = 64
                        $bi.EndInit()
                        $bi.Freeze()
                        $img = $bi
                    }
                }
            }
        }
    } catch { $img = $null }
    $script:IconCache[$appid] = $img
    return $img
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

    # Map: package family -> install location (for UWP/Store tile icons)
    $appx = @{}
    try {
        foreach ($p in Get-AppxPackage) {
            if ($p.PackageFamilyName -and $p.InstallLocation) { $appx[$p.PackageFamilyName] = $p.InstallLocation }
        }
    } catch {}
    $script:AppxMap = $appx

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
function New-AppItem($entry) {
    if ($entry.Item) { return $entry.Item }
    $it = New-Object SpotItem
    $it.Name     = $entry.Name
    $it.Subtitle = $entry.Sub
    $it.Target   = $entry.Target
    $it.Launch   = $entry.Launch
    $it.Kind     = 'app'
    $icon = switch ($entry.Launch) {
        'exe'        { Get-FileIcon $entry.IconRef }
        'appsfolder' { Get-UwpIcon  $entry.Target }
        default      { if ($entry.IconRef) { Get-FileIcon $entry.IconRef } else { $null } }
    }
    if (-not $icon) { $icon = Get-GenericIcon }
    $it.Icon     = $icon
    $entry.Item  = $it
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
        $script:RatesRunspace = [runspacefactory]::CreateRunspace()
        $script:RatesRunspace.Open()
        $script:RatesRunspace.SessionStateProxy.SetVariable('shared', $script:RatesShared)
        $script:RatesPS = [powershell]::Create()
        $script:RatesPS.Runspace = $script:RatesRunspace
        [void]$script:RatesPS.AddScript({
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
#  Online features — weather, translate, crypto, stocks (async, RAM-cached)
# ============================================================================
function New-AsyncItem([string]$name, [string]$sub, [string]$kind, [string]$target) {
    $it = New-Object SpotItem
    $it.Name = $name; $it.Subtitle = $sub; $it.Kind = $kind; $it.Target = $target
    $it.Icon = Get-GenericIcon
    return $it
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
        $rs = [runspacefactory]::CreateRunspace(); $rs.Open()
        $ps = [powershell]::Create(); $ps.Runspace = $rs
        [void]$ps.AddScript($sb.ToString())
        foreach ($a in @($argv)) { [void]$ps.AddArgument($a) }
        $h = $ps.BeginInvoke()
        $script:AsyncJobs += [pscustomobject]@{ Key=$key; PS=$ps; RS=$rs; Handle=$h }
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
        foreach ($e in $script:Index) { if ($e.NameLower.StartsWith($k)) { return $null } }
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
function Get-FileResults([string]$q) {
    if (-not $script:Config.EnableFiles -or $q.Length -lt 3) { return @() }
    $r = Async-Get ("files:" + $q.ToLower()) $script:SbFiles @($q, [int]$script:Config.MaxFiles) 45
    if ($r.Status -ne 'ready' -or [string]::IsNullOrWhiteSpace($r.Value)) { return @() }
    $items = New-Object System.Collections.Generic.List[object]
    foreach ($line in ($r.Value -split "`n")) {
        $parts = $line -split "`t", 2
        if ($parts.Count -lt 2) { continue }
        $path = $parts[1]
        $it = New-Object SpotItem
        $it.Name = $parts[0]
        $it.Subtitle = (Split-Path $path -Parent)
        $it.Kind = 'file'; $it.Launch = 'exe'; $it.Target = $path
        $it.Icon = Get-FileIcon $path
        if (-not $it.Icon) { $it.Icon = Get-GenericIcon }
        $items.Add($it)
    }
    return ,$items.ToArray()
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
    $script:RecCache = $null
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
function Is-Subsequence([string]$needle, [string]$hay) {
    $i = 0
    foreach ($ch in $hay.ToCharArray()) {
        if ($i -lt $needle.Length -and $ch -eq $needle[$i]) { $i++ }
    }
    return ($i -eq $needle.Length)
}
function Lev([string]$a, [string]$b) {
    $la = $a.Length; $lb = $b.Length
    if ($la -eq 0) { return $lb }; if ($lb -eq 0) { return $la }
    $prev = 0..$lb
    for ($i = 1; $i -le $la; $i++) {
        $cur = New-Object 'int[]' ($lb + 1); $cur[0] = $i
        for ($j = 1; $j -le $lb; $j++) {
            $cost = if ($a[$i-1] -eq $b[$j-1]) { 0 } else { 1 }
            $cur[$j] = [Math]::Min([Math]::Min($cur[$j-1] + 1, $prev[$j] + 1), $prev[$j-1] + $cost)
        }
        $prev = $cur
    }
    return $prev[$lb]
}
# Lower score = better match; $null = no match. $nl/$ini are precomputed per entry.
function Get-MatchScore([string]$nl, [string]$ini, [string]$ql) {
    $idx = $nl.IndexOf($ql)
    if ($idx -eq 0) { return 0 }
    if ($idx -gt 0) { if ($nl[$idx-1] -eq ' ') { return 1 } else { return 2 } }
    if ($ini -and $ini.StartsWith($ql)) { return 3 }
    if ($ql.Length -ge 4 -and [Math]::Abs($nl.Length - $ql.Length) -le 1 -and (Lev $ql $nl) -le 1) { return 3 }
    if ($ql.Length -ge 2 -and (Is-Subsequence $ql $nl)) { return 4 }
    return $null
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
    $script:RecCache = $null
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
function Get-Results([string]$q) {
    $q = $q.Trim()
    if (-not $q) { return ,(@(Get-Recommendations)) }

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

    # dictionary definition: "def serendipity"
    if ($script:Config.EnableDictionary) {
        $dm = [regex]::Match($q, '^def(?:ine)?\s+(.+)$', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if ($dm.Success) { return ,(Get-DefineItem $dm.Groups[1].Value.Trim()) }
    }

    # fuzzy / abbreviation app matching (pinned favourites get boosted to the very top)
    $ql = $q.ToLower()
    $top = @()
    if ($script:Config.EnableApps) {
        $scored = foreach ($a in $script:Index) {
            $sc = Get-MatchScore $a.NameLower $a.Initials $ql
            if ($null -ne $sc) {
                if ($script:Pins -contains $a.NameLower) { $sc = -1 }
                [pscustomobject]@{ A = $a; S = $sc; L = $a.Name.Length }
            }
        }
        $top = @($scored | Sort-Object S, L, @{ Expression = { $_.A.Name } } | Select-Object -First 8)
    }

    # Strong app matches (query is a prefix / whole word of the name) go to the very top;
    # weaker fuzzy matches stay below the calculator/currency/etc. results.
    $strong = @($top | Where-Object { $_.S -le 1 })
    $weak   = @($top | Where-Object { $_.S -ge 2 })

    $list = New-Object System.Collections.Generic.List[object]
    foreach ($t in $strong) { $list.Add((New-AppItem $t.A)) }
    if ($script:Config.EnableCalculator) {
        $m  = Try-Math $q;     if ($null -ne $m) { $list.Add((New-MathItem $q $m)) }
        $u  = Try-Units $q;    if ($u)  { $list.Add($u) }
        $pc = Try-Percent $q;  if ($pc) { $list.Add($pc) }
        $dt = Try-Date $q;     if ($dt) { $list.Add($dt) }
    }
    if ($script:Config.EnableFinance) {
        $c  = Try-Currency $q; if ($c)  { foreach ($x in $c) { $list.Add($x) } }
        $pr = Get-PriceItem $q; if ($pr) { $list.Add($pr) }
    }
    foreach ($cn in @(Get-ContactResults $q)) { $list.Add($cn) }
    foreach ($fl in @(Get-FileResults $q))    { $list.Add($fl) }
    foreach ($t in $weak) { $list.Add((New-AppItem $t.A)) }
    if ($script:Config.EnableWeb) {
        foreach ($p in $script:DefaultSearch) { $list.Add((New-SearchItem $p.Name $p.Url $q)) }
    }
    return ,$list.ToArray()
}

function Update-Results {
    try {
        $items = @(Get-Results $script:Search.Text)   # always a collection (single-item results too)
        # unwrap any accidental single nested array so each result is its own row
        while ($items.Count -eq 1 -and ($items[0] -is [System.Array])) { $items = @($items[0]) }
        $script:Results.ItemsSource = $items
        if ($items.Count -gt 0) { $script:Results.SelectedIndex = 0 }
    } catch {
        try { "$(Get-Date -Format o) search error ($($script:Search.Text)): $($_.Exception.Message)" | Add-Content -Path (Join-Path $script:AppFolder 'crash.log') } catch {}
    }
}

# ============================================================================
#  Activation
# ============================================================================
function Invoke-Item2($item) {
    if (-not $item) { return }
    if ($item.Kind -eq 'info') { return }     # placeholder, not actionable
    try {
        switch ($item.Kind) {
            'web'     { Start-Process $item.Target }
            'math'    { Set-Clipboard -Value $item.Target }
            'conv'    { Set-Clipboard -Value $item.Target }
            'contact' { Start-Process $item.Target }                 # mailto:
            'file'    { Start-Process -FilePath $item.Target }       # open with default app
            default {
                switch ($item.Launch) {
                    'halo-settings' { Open-Settings }
                    'appsfolder'    { Start-Process 'explorer.exe' -ArgumentList "shell:AppsFolder\$($item.Target)"; Bump-Usage $item.Name }
                    'uri'           { Start-Process $item.Target; Bump-Usage $item.Name }
                    default         { Start-Process -FilePath $item.Target; Bump-Usage $item.Name }
                }
            }
        }
    } catch {
        [System.Windows.MessageBox]::Show("Couldn't open: $($item.Name)`n$($_.Exception.Message)",
            $script:AppName, 'OK', 'Warning') | Out-Null
    }
    Hide-Spotlight
}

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
    if (-not $w -or $w -le 0) { $w = 680 }
    $script:Window.Left = $wa.Left + ($wa.Width - $w) / 2
    $script:Window.Top  = $wa.Top  + $wa.Height * 0.16
}
# Reset the card to its hidden "from" state (clearing any leftover animation hold)
# so the very first painted frame is invisible — no flash.
function Reset-CardForOpen {
    $script:Window.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $null)
    $script:Window.Opacity = 0
    if ($script:CardScale) {
        $script:CardScale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleXProperty, $null)
        $script:CardScale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleYProperty, $null)
        $script:CardScale.ScaleX = 0.93
        $script:CardScale.ScaleY = 0.93
    }
}
function Start-OpenAnimation {
    try {
        $eOp = New-Object System.Windows.Media.Animation.CubicEase; $eOp.EasingMode = 'EaseOut'
        $eSc = New-Object System.Windows.Media.Animation.BackEase;  $eSc.EasingMode = 'EaseOut'; $eSc.Amplitude = 0.18
        $aOp = New-Object System.Windows.Media.Animation.DoubleAnimation -ArgumentList 0.0, 1.0, ([System.Windows.Duration][TimeSpan]::FromMilliseconds(170))
        $aOp.EasingFunction = $eOp
        $aSc = New-Object System.Windows.Media.Animation.DoubleAnimation -ArgumentList 0.93, 1.0, ([System.Windows.Duration][TimeSpan]::FromMilliseconds(260))
        $aSc.EasingFunction = $eSc
        $script:Window.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $aOp)
        if ($script:CardScale) {
            $script:CardScale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleXProperty, $aSc)
            $script:CardScale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleYProperty, $aSc)
        }
    } catch {}
}
# The window is created once and stays "shown" forever (invisible at Opacity 0,
# click-through because every pixel is transparent). Open/close only animate
# Opacity + scale — so Windows never flashes a transparent window on Show().
function Show-Spotlight {
    if ($script:IsOpen) { return }
    $script:IsOpen = $true
    $script:Suppress = $true
    try { $fg = [SpotNative]::GetForegroundWindow(); if ($fg -ne $script:Handle) { $script:PrevForeground = $fg } } catch {}
    Reset-CardForOpen                 # opacity 0 + scaled-down starting state
    $script:Search.Text = ''
    $script:Hint.Visibility = 'Visible'
    Update-Results
    Position-Window
    [SpotNative]::SetForegroundWindow($script:Handle) | Out-Null
    $script:Window.Activate() | Out-Null
    $script:Search.Focus() | Out-Null
    [System.Windows.Input.Keyboard]::Focus($script:Search) | Out-Null
    Start-OpenAnimation               # smooth fade + spring in
    $script:ShowGuard.Stop(); $script:ShowGuard.Start()
}
function Hide-Spotlight {
    if (-not $script:IsOpen) { return }
    $script:IsOpen = $false
    $closingFocused = $false
    try { $closingFocused = ([SpotNative]::GetForegroundWindow() -eq $script:Handle) } catch {}
    try {
        $e = New-Object System.Windows.Media.Animation.CubicEase; $e.EasingMode = 'EaseIn'
        $a = New-Object System.Windows.Media.Animation.DoubleAnimation
        $a.To = 0.0
        $a.Duration = [System.Windows.Duration][TimeSpan]::FromMilliseconds(110)
        $a.EasingFunction = $e
        $script:Window.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $a)
    } catch { try { $script:Window.Opacity = 0 } catch {} }
    # If we closed while Halo was focused (Esc / hotkey), hand focus back to the
    # app the user came from — otherwise keystrokes would vanish into the invisible window.
    if ($closingFocused -and $script:PrevForeground -ne [IntPtr]::Zero -and $script:PrevForeground -ne $script:Handle) {
        try { [SpotNative]::SetForegroundWindow($script:PrevForeground) | Out-Null } catch {}
    }
}
function Toggle-Spotlight {
    if ($script:IsOpen) { Hide-Spotlight } else { Show-Spotlight }
}

# ============================================================================
#  Timers
# ============================================================================
$script:Debounce = New-Object System.Windows.Threading.DispatcherTimer
$script:Debounce.Interval = [TimeSpan]::FromMilliseconds(50)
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
            if ($script:Window.IsVisible) { Update-Results }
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
        if ($done -and $script:Window.IsVisible) { Update-Results }
    } catch {
        try { "$(Get-Date -Format o) AsyncPoll error: $($_.Exception.Message) @@ LINE $($_.InvocationInfo.ScriptLineNumber): $($_.InvocationInfo.Line.Trim())" | Add-Content -Path (Join-Path $script:AppFolder 'crash.log') } catch {}
        $script:AsyncPoll.Stop()
    }
})

# ============================================================================
#  Event wiring
# ============================================================================
$Search.Add_TextChanged({
    $script:Hint.Visibility = if ([string]::IsNullOrEmpty($script:Search.Text)) { 'Visible' } else { 'Collapsed' }
    $script:Debounce.Stop(); $script:Debounce.Start()
})

$Window.Add_PreviewKeyDown({
    param($s, $e)
    # Ctrl+P = pin / unpin the selected application (stays at the top of the list)
    if ($e.Key -eq 'P' -and ([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Control)) {
        $sel = $script:Results.SelectedItem
        if ($sel -and $sel.Kind -eq 'app') { Toggle-Pin $sel.Name; Update-Results }
        $e.Handled = $true
        return
    }
    switch ($e.Key) {
        'Escape' { Hide-Spotlight; $e.Handled = $true }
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

try { $null = Get-Recommendations } catch {}

if ($SelfTest) {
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
                 'def serendipity', 'def', 'define cat', 'bluetooth', 'wifi', 'report', 'halo settings')
    $thrown = @()
    foreach ($b in $battery) { try { $null = Get-Results $b } catch { $thrown += "$b => $($_.Exception.Message)" } }
    $batStr = if ($thrown.Count -eq 0) { "PASS ($($battery.Count) inputs)" } else { "FAIL: " + ($thrown -join ' | ') }
    "SELFTEST OK | idx=$($script:Index.Count) | battery=$batStr | settings='$btStr' | files=$filesStr | contacts=$($script:Contacts.Count) | 2GB=$uStr | date=$dtStr | fuzzy(vsc)='$fz' | crypto='$cr' | tr='$trn' | def='$($def.Substring(0,[Math]::Min(30,$def.Length)))' | clip0='$clip0' | pinTop='$pinTop' | reg=$ok"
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

# ============================================================================
#  Settings window
# ============================================================================
function Apply-Config {
    $script:Hint.Text = [string]$script:Config.Placeholder
    $script:IconCache = @{}
    $script:RecCache  = $null
    $script:Index = Build-Index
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
