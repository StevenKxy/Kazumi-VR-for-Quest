param(
    [Parameter(Mandatory = $true)]
    [string] $CredentialDirectory
)

# Invoke in a child PowerShell process. Only the Dart build helper opens the TXT.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$root = Split-Path -Parent $PSScriptRoot
$temp = Join-Path $env:LOCALAPPDATA ('KazumiVR\Dev\' + [Guid]::NewGuid().ToString('N'))
$defines = Join-Path $temp 'defines.json'
$stage = 'initialization'
$oldVariant = $env:KAZUMI_VR_DEV
Push-Location -LiteralPath $root
try {
    [void][IO.Directory]::CreateDirectory($temp)
    $flutter = (Get-Command flutter.bat -CommandType Application).Source
    $dart = Join-Path (Split-Path -Parent $flutter) 'cache\dart-sdk\bin\dart.exe'
    $env:KAZUMI_VR_DEV = 'true'
    $stage = 'offline Flutter dependency resolution'
    # Native commands may emit warnings on stderr. Check their exit codes and
    # keep encoded compiler options out of build transcripts.
    $ErrorActionPreference = 'Continue'
    & $flutter pub get --offline --enforce-lockfile *> $null
    if ($LASTEXITCODE -ne 0) { throw 'Dependency resolution failed' }
    $stage = 'credential preparation (expected one UTF-8 TXT, ID and key on separate lines)'
    & $dart tools\prepare_danmaku.dart $defines --local-dir $CredentialDirectory *> $null
    if ($LASTEXITCODE -ne 0 -or ![IO.File]::Exists($defines)) { throw 'Preparation failed' }
    $stage = 'Dev ARM64 release build'
    Write-Host 'Configuration prepared. Building Kazumi VR Dev...'
    $buildArgs = @('build', 'apk', '--release', '--flavor', 'dev', '--no-pub',
        '--target-platform', 'android-arm64', '--obfuscate',
        '--split-debug-info=build/quest-dev/symbols', "--dart-define-from-file=$defines")
    & $flutter @buildArgs *> $null
    if ($LASTEXITCODE -ne 0) { throw 'Build failed' }
    $ErrorActionPreference = 'Stop'
    $stage = 'APK identity check'
    $apk = Join-Path $root 'build\app\outputs\flutter-apk\app-dev-release.apk'
    $sdk = $env:ANDROID_HOME
    if (!$sdk) { $sdk = $env:ANDROID_SDK_ROOT }
    if (!$sdk) { $sdk = Join-Path $env:LOCALAPPDATA 'Android\Sdk' }
    $aapt = Get-ChildItem -Path "$sdk\build-tools\*\aapt2.exe" |
        Where-Object { $_.Directory.Name -match '^\d+\.\d+\.\d+$' } |
        Sort-Object { [version]$_.Directory.Name } -Descending |
        Select-Object -First 1
    $info = & $aapt.FullName dump badging $apk
    if ($LASTEXITCODE -ne 0 -or !($info -match "^package: name='com\.kazumi\.vr\.dev'") -or
        !($info -match "^application-label:'Kazumi VR Dev'")) { throw 'Unexpected APK' }
    Write-Host 'Verified com.kazumi.vr.dev | Kazumi VR Dev'
    Write-Host $apk
} catch {
    [Console]::Error.WriteLine("Kazumi VR Dev failed during $stage.")
    exit 1
} finally {
    $env:KAZUMI_VR_DEV = $oldVariant
    Pop-Location
    [IO.File]::Delete($defines)
    if ([IO.Directory]::Exists($temp)) { [IO.Directory]::Delete($temp) }
}
