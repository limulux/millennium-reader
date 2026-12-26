param(
    [string]$Flutter = "flutter",
    # 与当前交付一致：只打 arm64（不再把三套 ABI 打进同一个包）
    [string]$TargetPlatform = "android-arm64"
)

$ErrorActionPreference = "Stop"
$source = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$command = Get-Command $Flutter -ErrorAction Stop
$stage = Join-Path ([System.IO.Path]::GetTempPath()) ("paper_reader_" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $stage | Out-Null

foreach ($dir in @("lib", "assets", "shaders", "android", "web", "test", "integration_test", "test_driver", "tools")) {
    $from = Join-Path $source $dir
    if (Test-Path $from) {
        $to = Join-Path $stage $dir
        & robocopy $from $to /E /XD build .gradle .kotlin .dart_tool .tmp /XF local.properties key.properties *.jks *.keystore /NFL /NDL /NJH /NJS /NP | Out-Null
        if ($LASTEXITCODE -ge 8) { throw "Copy failed: $dir" }
    }
}
foreach ($file in @("pubspec.yaml", "pubspec.lock", "analysis_options.yaml", ".metadata")) {
    Copy-Item -LiteralPath (Join-Path $source $file) -Destination $stage
}

Push-Location $stage
try {
    & $command.Source pub get
    if ($LASTEXITCODE -ne 0) { throw "flutter pub get failed" }
    & $command.Source build apk --release --target-platform $TargetPlatform
    if ($LASTEXITCODE -ne 0) { throw "flutter build apk failed" }
    $version = (Select-String -Path "pubspec.yaml" -Pattern '^version:\s*([^+\s]+)').Matches[0].Groups[1].Value
    $abi = $TargetPlatform -replace '^android-', ''
    $name = "paper-reader-$version-$abi.apk"
    $output = Join-Path $source "releases"
    New-Item -ItemType Directory -Path $output -Force | Out-Null
    $dest = Join-Path $output $name
    Copy-Item -LiteralPath "build/app/outputs/flutter-apk/app-release.apk" -Destination $dest -Force
    $hash = (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash.ToLower()
    Write-Output "APK: $dest"
    Write-Output "Size: $((Get-Item -LiteralPath $dest).Length) bytes"
    Write-Output "SHA256: $hash"
    Write-Output "Build directory retained at $stage"
} finally {
    Pop-Location
}
