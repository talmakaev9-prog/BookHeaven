# Creates a release signing key and android/key.properties.
# Keep the .jks file and its passwords safe: every future update must be
# signed with the same key, or Android refuses to install it over the old app.
$ErrorActionPreference = "Stop"
Set-Location (Join-Path $PSScriptRoot "..")

$keytool = "keytool"
if ($env:JAVA_HOME -and (Test-Path "$env:JAVA_HOME\bin\keytool.exe")) { $keytool = "$env:JAVA_HOME\bin\keytool.exe" }
elseif (Test-Path "C:\Program Files\Android\Android Studio\jbr\bin\keytool.exe") { $keytool = "C:\Program Files\Android\Android Studio\jbr\bin\keytool.exe" }

$store = "android\app\bookheaven-release.jks"
if (Test-Path $store) { Write-Host "$store already exists; not overwriting." -ForegroundColor Yellow; exit 0 }

$pw = Read-Host "Choose a keystore password (6+ characters)" -AsSecureString
$plain = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($pw))

& $keytool -genkeypair -v -keystore $store -storetype JKS -keyalg RSA -keysize 4096 -validity 10000 `
    -alias bookheaven -storepass $plain -keypass $plain -dname "CN=BookHeaven, O=sutekihost"

@"
storePassword=$plain
keyPassword=$plain
keyAlias=bookheaven
storeFile=bookheaven-release.jks
"@ | Set-Content -Encoding ASCII "android\key.properties"

Write-Host "Created $store and android\key.properties (both are git-ignored). Back them up." -ForegroundColor Green
