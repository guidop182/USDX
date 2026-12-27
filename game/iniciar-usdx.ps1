# Abre USDX en una ventana sin bordes visibles, 2 pixeles mas baja que la pantalla.
# Motivo: si la ventana cubre EXACTAMENTE la pantalla, el driver de Intel activa un modo
# exclusivo que deja USDX trabado y titilando mientras carga.
# Mientras USDX esta abierto, lo mantiene por encima de la barra de tareas.
# Los parametros -Config y -Extra son solo para pruebas.
param([string]$Config, [string]$Extra = '')

$dir = $PSScriptRoot

# Igual que USDX: usa el config.ini de su carpeta si se puede escribir ahi; si no, el de %APPDATA%.
function Find-Config([string]$gameDir, [string]$userDir) {
  $ini = Join-Path $gameDir 'config.ini'
  try { [IO.File]::Open($ini, 'OpenOrCreate', 'ReadWrite', 'ReadWrite').Close(); return $ini } catch {}
  [void][IO.Directory]::CreateDirectory($userDir)
  return (Join-Path $userDir 'config.ini')
}

# Cambia una clave de [Graphics]; si falta la clave o la seccion (instalacion nueva), la agrega.
function Set-Graphics([string]$text, [string]$key, [string]$value) {
  $line = "$key=$value"
  if ($text -match "(?mi)^$key=") { return $text -replace "(?mi)^$key=[^\r\n]*", $line }
  if ($text -match '(?mi)^\[Graphics\]') { return $text -replace '(?mi)^\[Graphics\][^\r\n]*', "[Graphics]`r`n$line" }
  if ($text -and -not $text.EndsWith("`n")) { $text += "`r`n" }
  return $text + "[Graphics]`r`n$line`r`n"
}

if (-not $Config) { $Config = Find-Config $dir (Join-Path $env:APPDATA 'ultrastardx') }

Add-Type -TypeDefinition @'
using System; using System.Text; using System.Runtime.InteropServices;
public static class Usdx {
  delegate bool EP(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr v);
  [DllImport("user32.dll")] static extern int GetSystemMetrics(int i);
  [DllImport("user32.dll")] static extern bool EnumWindows(EP e, IntPtr l);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int i);
  [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr a, int x, int y, int w, int g, uint f);
  [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] static extern IntPtr MonitorFromWindow(IntPtr h, uint f);
  public static int[] ScreenSize() { SetThreadDpiAwarenessContext((IntPtr)(-4)); return new int[] { GetSystemMetrics(0), GetSystemMetrics(1) }; }
  static IntPtr Find(int pid) {
    IntPtr w = IntPtr.Zero;
    EnumWindows((h, l) => { uint p; GetWindowThreadProcessId(h, out p);
      if (p == pid && IsWindowVisible(h)) { var s = new StringBuilder(64); GetClassName(h, s, 64); if (s.ToString() == "SDL_app") { w = h; return false; } }
      return true; }, IntPtr.Zero);
    return w;
  }
  static bool started, focused; static IntPtr first;
  // Encima de todo, salvo que se este usando otra ventana en esa misma pantalla.
  // Al abrir, Windows puede dejar activa la ventana desde donde se hizo doble clic: esa no cuenta
  // hasta que el juego haya estado activo una vez; si no, la barra de tareas lo tapa.
  public static bool WantTop(IntPtr f, IntPtr w, IntPtr first, bool focused, bool otherScreen) {
    return f == IntPtr.Zero || f == w || otherScreen || (!focused && f == first);
  }
  public static void Tick(int pid) {
    IntPtr w = Find(pid); if (w == IntPtr.Zero) return;
    IntPtr f = GetForegroundWindow();
    if (f != w && IsIconic(f)) f = IntPtr.Zero; // minimizada (la del servidor queda activa al abrirse): no tapa nada
    if (!started) { started = true; first = f; if (f != w) SetForegroundWindow(w); }
    if (f == w) focused = true;
    bool want = WantTop(f, w, first, focused, MonitorFromWindow(f, 2) != MonitorFromWindow(w, 2));
    bool has = (GetWindowLong(w, -20) & 8) != 0;
    if (want != has) SetWindowPos(w, (IntPtr)(want ? -1 : -2), 0, 0, 0, 0, 0x4013); // sin mover, cambiar tamano ni activar
  }
}
'@

# Prender el servidor de la cola si no esta andando (nunca dos a la vez). En pruebas (-Extra) no se toca.
if (-not $Extra) {
  $srv = Join-Path $dir 'karaoke-server'
  $port = 8000
  try { $j = [IO.File]::ReadAllText((Join-Path $srv 'config.json')) | ConvertFrom-Json; if ($j.port) { $port = [int]$j.port } } catch {}
  $up = $false
  $tcp = New-Object Net.Sockets.TcpClient
  try { $tcp.Connect('127.0.0.1', $port); $up = $true } catch {} finally { $tcp.Close() }
  $bat = Join-Path $srv 'Iniciar karaoke.bat'
  if (-not $up -and (Test-Path $bat)) { Start-Process -FilePath $bat -WorkingDirectory $srv -WindowStyle Minimized }
}

if (Get-Process ultrastardx -ErrorAction SilentlyContinue) { exit 2 } # ya esta abierto

# Dejar el modo ventana y el tamano correcto (F11 o el menu Graficos los pueden cambiar).
$size = [Usdx]::ScreenSize()
$enc = [Text.Encoding]::GetEncoding(28591) # conserva el resto del archivo byte por byte
$old = ''
if (Test-Path -LiteralPath $Config) { $old = [IO.File]::ReadAllText($Config, $enc) }
$new = Set-Graphics $old 'FullScreen' 'Off'
$new = Set-Graphics $new 'Resolution' ('{0}x{1}' -f $size[0], ($size[1] - 2))
if ($new -ne $old) { [IO.File]::WriteAllText($Config, $new, $enc) }

$start = @{ FilePath = (Join-Path $dir 'ultrastardx.exe'); WorkingDirectory = $dir; PassThru = $true }
if ($Extra) { $start.ArgumentList = $Extra }
$p = Start-Process @start
while (-not $p.HasExited) { [Usdx]::Tick($p.Id); Start-Sleep -Milliseconds 400 }
