# One-time setup after installing the Flutter SDK. Run from the app/ folder:
#   powershell -ExecutionPolicy Bypass -File setup_platforms.ps1
# Generates the android/ios/web folders (keeps lib/ and pubspec.yaml) and
# allows plain-HTTP traffic to the local backend on Android.
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

flutter create . --project-name office_control --platforms android,ios,web
if ($LASTEXITCODE -ne 0) { throw 'flutter create failed' }

$manifest = 'android/app/src/main/AndroidManifest.xml'
$xml = Get-Content $manifest -Raw
if ($xml -notmatch 'android.permission.INTERNET') {
    $xml = $xml -replace '(\s*)<application', "`$1<uses-permission android:name=`"android.permission.INTERNET`"/>`$1<application"
}
if ($xml -notmatch 'usesCleartextTraffic') {
    $xml = $xml -replace '<application', '<application android:usesCleartextTraffic="true"'
}
[IO.File]::WriteAllText((Resolve-Path $manifest), $xml)
Write-Host "Patched $manifest"

flutter pub get
flutter analyze
