# Copies flutter_inappwebview_android 1.1.3 from the pub cache into
# third_party\ and fixes its build.gradle for Android Gradle Plugin 9.
# AGP 9 refuses getDefaultProguardFile('proguard-android.txt'); the fix is
# the '-optimize' variant. pubspec.yaml points at this copy through
# dependency_overrides. Run once from the bookheaven folder:
#   .\tool\patch_inappwebview.ps1
#   flutter pub get
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')

$name  = 'flutter_inappwebview_android-1.1.3'
$cache = if ($env:PUB_CACHE) { $env:PUB_CACHE } else { Join-Path $env:LOCALAPPDATA 'Pub\Cache' }
$src   = Join-Path $cache "hosted\pub.dev\$name"
$dst   = 'third_party\flutter_inappwebview_android'

if (-not (Test-Path $src)) {
    Write-Host "Not in the pub cache yet: $src" -ForegroundColor Yellow
    Write-Host "Run 'flutter pub get' once, then run this script again." -ForegroundColor Yellow
    exit 1
}

if (Test-Path $dst) { Remove-Item $dst -Recurse -Force }
New-Item -ItemType Directory -Force 'third_party' | Out-Null
Copy-Item $src $dst -Recurse

$gradle = Join-Path $dst 'android\build.gradle'
$text = Get-Content $gradle -Raw
$fixed = $text -replace "proguard-android\.txt", 'proguard-android-optimize.txt'
Set-Content $gradle $fixed -NoNewline
Write-Host "Patched $gradle" -ForegroundColor Green

# Report any other cached plugin with the same problem.
$others = Get-ChildItem (Join-Path $cache 'hosted\pub.dev') -Directory |
    Where-Object { $_.Name -ne $name } |
    ForEach-Object { Join-Path $_.FullName 'android\build.gradle' } |
    Where-Object { (Test-Path $_) -and (Select-String -Path $_ -Pattern "proguard-android\.txt" -Quiet) }
if ($others) {
    Write-Host "`nOther cached plugins still use proguard-android.txt (only a problem if the app uses them):" -ForegroundColor Yellow
    $others | ForEach-Object { "  $_" }
}
Write-Host "`nNow run: flutter pub get" -ForegroundColor Green
