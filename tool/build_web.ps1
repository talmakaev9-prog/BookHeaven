# Builds the browser version of BookHeaven into build\web.
#   cd <path to this repository>
#   .\tool\build_web.ps1           # for the server: served at /app/
#   .\tool\build_web.ps1 -Local    # for a quick test at http://localhost:8000/
#   .\tool\build_web.ps1 -Wasm     # WebAssembly build (faster; every web plugin must support it)
param([switch]$Wasm, [switch]$Local)
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')

$base = if ($Local) { '/' } else { '/app/' }
flutter pub get
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
$flags = @('build', 'web', '--release', '-t', 'lib/main_web.dart', '--base-href', $base, '--no-web-resources-cdn')
if ($Wasm) { $flags += '--wasm' }
flutter @flags
if ($LASTEXITCODE -ne 0) { Write-Host 'Web build failed.' -ForegroundColor Red; exit $LASTEXITCODE }

Write-Host ''
Write-Host "Done: build\web (base href $base)"
if ($Local) {
  Write-Host 'Test:  .\tool\serve_web.ps1   (opens http://localhost:8000/)'
  Write-Host 'Rebuild without -Local before deploying.'
} else {
  Write-Host 'Deploy: upload the contents of build\web to any static host, served under /app/.'
  Write-Host '        Send these headers for /app/ so the in-browser voice model can use threads:'
  Write-Host '          Cross-Origin-Opener-Policy: same-origin'
  Write-Host '          Cross-Origin-Embedder-Policy: credentialless'
}
