# BookHeaven: one-time project setup (Windows PowerShell).
# Generates the standard Flutter Android scaffolding around the existing code
# (Gradle wrapper, launcher icons, styles) without overwriting BookHeaven's own
# files, then downloads the Dart/Flutter packages.
$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot

Write-Host "Flutter version:" -ForegroundColor Cyan
flutter --version

Write-Host "`nCreating missing Android project files..." -ForegroundColor Cyan
flutter create --platforms=android --org com.sutekihost --project-name bookheaven .

# flutter create adds a sample test that refers to a demo app; remove it.
if (Test-Path "test\widget_test.dart") { Remove-Item "test\widget_test.dart" }

Write-Host "`nFetching packages..." -ForegroundColor Cyan
flutter pub get

Write-Host "`nDone. Next steps:" -ForegroundColor Green
Write-Host "  1. (once) .\tool\make_keystore.ps1   - creates your release signing key"
Write-Host "  2. .\build_apk.ps1                   - builds the APKs"
