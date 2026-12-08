# Makes old Flutter plugins build with Android Gradle Plugin 9:
# AGP 9 rejects 'proguard-android.txt'; 'proguard-android-optimize.txt' is the supported name.
# Run after "flutter pub get" (build_apk.ps1 does this). Safe to run repeatedly.
$cache = Join-Path $env:LOCALAPPDATA 'Pub\Cache\hosted\pub.dev'
if (-not (Test-Path $cache)) { $cache = Join-Path $env:PUB_CACHE 'hosted\pub.dev' }
$n = 0
Get-ChildItem $cache -Directory | ForEach-Object {
  foreach ($f in 'android\build.gradle', 'android\build.gradle.kts') {
    $p = Join-Path $_.FullName $f
    if (Test-Path $p) {
      $t = Get-Content $p -Raw
      if ($t -match "proguard-android\.txt") {
        $t -replace "proguard-android\.txt", "proguard-android-optimize.txt" | Set-Content $p -NoNewline
        Write-Host "patched $($_.Name)"; $n++
      }
    }
  }
}
Write-Host "Patched $n plugin file(s)."
