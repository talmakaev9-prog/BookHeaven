# Local test server. No Python or Node needed. Ctrl+C to stop.
#
# Web reader alone, at http://localhost:8000/:
#   .\tool\build_web.ps1 -Local
#   .\tool\serve_web.ps1
#
# Landing page at / and web reader at /app/, the same as on a real server:
#   .\tool\build_web.ps1          (no -Local: the reader expects /app/)
#   .\tool\serve_web.ps1 -Site
param([int]$Port = 8000, [switch]$Site)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\build\web')).Path
$siteRoot = if ($Site) { (Resolve-Path (Join-Path $PSScriptRoot '..\..\site\dist')).Path } else { $null }

$types = @{
  '.html'='text/html; charset=utf-8'; '.js'='text/javascript'; '.mjs'='text/javascript'
  '.css'='text/css'; '.json'='application/json'; '.wasm'='application/wasm'
  '.png'='image/png'; '.jpg'='image/jpeg'; '.svg'='image/svg+xml'; '.ico'='image/x-icon'
  '.otf'='font/otf'; '.ttf'='font/ttf'; '.woff2'='font/woff2'; '.bin'='application/octet-stream'
  '.frag'='application/octet-stream'; '.map'='application/json'
}

$listener = [System.Net.HttpListener]::new()
$listener.Prefixes.Add("http://localhost:$Port/")
$listener.Start()
Write-Host "Serving $(if ($Site) { "$siteRoot at / and $root at /app/" } else { $root }) at http://localhost:$Port/  (Ctrl+C to stop)" -ForegroundColor Green
Start-Process "http://localhost:$Port/"

try {
  while ($listener.IsListening) {
    $task = $listener.GetContextAsync()
    while (-not $task.AsyncWaitHandle.WaitOne(250)) { }   # lets Ctrl+C through
    $ctx = $task.Result
    $res = $ctx.Response
    try {
      $url = [Uri]::UnescapeDataString($ctx.Request.Url.AbsolutePath)
      if ($Site -and $url -eq '/app') { $res.Redirect('/app/'); continue }
      if ($Site -and -not $url.StartsWith('/app/')) {
        $base = $siteRoot; $rel = $url.TrimStart('/'); $fallback = Join-Path $siteRoot '404.html'
      } else {
        $base = $root
        $rel  = if ($Site) { $url.Substring(5) } else { $url.TrimStart('/') }
        $fallback = Join-Path $root 'index.html'   # SPA fallback for the reader
      }
      $path = [IO.Path]::GetFullPath((Join-Path $base $rel))
      if (-not $path.StartsWith($base)) { $res.StatusCode = 403; continue }
      if (Test-Path $path -PathType Container) { $path = Join-Path $path 'index.html' }
      if (-not (Test-Path $path -PathType Leaf) -and -not [IO.Path]::HasExtension($path)) {
        if ($base -eq $siteRoot) { $res.StatusCode = 404 }
        $path = $fallback
      }
      if (Test-Path $path -PathType Leaf) {
        $ext = [IO.Path]::GetExtension($path).ToLower()
        $res.ContentType = if ($types.ContainsKey($ext)) { $types[$ext] } else { 'application/octet-stream' }
        $res.Headers.Add('Cache-Control', 'no-store')
        if (-not $Site -or $url.StartsWith('/app/')) {
          # Same as a real server: cross-origin isolation lets the voice model use threads.
          $res.Headers.Add('Cross-Origin-Opener-Policy', 'same-origin')
          $res.Headers.Add('Cross-Origin-Embedder-Policy', 'credentialless')
        }
        $bytes = [IO.File]::ReadAllBytes($path)
        if ($res.StatusCode -eq 0) { $res.StatusCode = 200 }
        $res.ContentLength64 = $bytes.Length
        $res.OutputStream.Write($bytes, 0, $bytes.Length)
      } else {
        $res.StatusCode = 404
      }
      Write-Host ("{0} {1}" -f $res.StatusCode, $ctx.Request.Url.AbsolutePath)
    } catch {
      Write-Host "Error: $_" -ForegroundColor Red
      $res.StatusCode = 500
    } finally {
      $res.Close()
    }
  }
} finally {
  $listener.Stop()
}
