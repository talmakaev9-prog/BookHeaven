# Builds signed release APKs, one per CPU type (smaller downloads).
# Most phones need app-arm64-v8a-release.apk.
$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot

if (-not (Test-Path "android\key.properties")) {
    Write-Host "No android\key.properties: the APK will be signed with the debug key." -ForegroundColor Yellow
    Write-Host "Run .\tool\make_keystore.ps1 once if you want updates to install over each other on every PC." -ForegroundColor Yellow
}

flutter build apk --release --split-per-abi
if ($LASTEXITCODE -ne 0) {
    Write-Host "`nBuild failed. Any APKs in build\app\outputs\flutter-apk are from an earlier build." -ForegroundColor Red
    exit $LASTEXITCODE
}

Write-Host "`nAPKs:" -ForegroundColor Green
Get-ChildItem "build\app\outputs\flutter-apk\*.apk" | ForEach-Object {
    "{0,-45} {1,8:N1} MB" -f $_.Name, ($_.Length / 1MB)
}
Write-Host "`nCopy app-arm64-v8a-release.apk to the phone and open it to install." -ForegroundColor Green
