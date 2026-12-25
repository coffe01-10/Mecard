param(
    [string]$UpdateUrl = '',
    [string]$Notes = '',
    [switch]$SkipBuild
)
$ErrorActionPreference = 'Stop'
$projectRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path

if (-not $SkipBuild) {
    $buildScript = Join-Path $PSScriptRoot 'build_android.ps1'
    if ($UpdateUrl) {
        & $buildScript -UpdateUrl $UpdateUrl
    } else {
        & $buildScript
    }
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

$pubspec = Get-Content -LiteralPath (Join-Path $projectRoot 'pubspec.yaml') -Raw
if ($pubspec -notmatch '(?m)^version:\s*([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)') {
    throw '无法从 pubspec.yaml 解析 version 字段'
}
$version = $Matches[1]
$build = [int]$Matches[2]

$storageNames = Get-Content -LiteralPath (Join-Path $projectRoot 'lib/storage_names.dart') -Raw
$displayVersion = $version
if ($storageNames -match "const appDisplayVersion = '([^']+)';") {
    $displayVersion = $Matches[1]
}

$apkDir = Join-Path $projectRoot 'build/app/outputs/flutter-apk'
$outDir = Join-Path $projectRoot 'build/release'
if (Test-Path -LiteralPath $outDir) {
    Remove-Item -LiteralPath $outDir -Recurse -Force
}
New-Item -ItemType Directory -Path $outDir | Out-Null

$abis = @('arm64-v8a', 'armeabi-v7a', 'x86_64')
$downloads = [ordered]@{}
foreach ($abi in $abis) {
    $src = Join-Path $apkDir "app-$abi-release.apk"
    if (-not (Test-Path -LiteralPath $src)) { continue }
    $fileName = "mecard-$version-$abi.apk"
    $dst = Join-Path $outDir $fileName
    Copy-Item -LiteralPath $src -Destination $dst -Force
    $hash = (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash.ToLowerInvariant()
    $size = (Get-Item -LiteralPath $dst).Length
    $downloads[$abi] = [ordered]@{
        url    = $fileName
        sha256 = $hash
        size   = $size
    }
}

if ($downloads.Count -eq 0) {
    throw "未在 $apkDir 找到任何 release APK"
}

$manifest = [ordered]@{
    version        = $version
    displayVersion = $displayVersion
    build          = $build
    publishedAt    = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    notes          = $Notes
    downloads      = $downloads
}

$json = $manifest | ConvertTo-Json -Depth 4
[System.IO.File]::WriteAllText(
    (Join-Path $outDir 'latest.json'),
    $json + "`n",
    [System.Text.UTF8Encoding]::new($false)
)

Write-Host "已生成静态发布目录：$outDir"
Get-ChildItem -LiteralPath $outDir | Format-Table Name, Length, LastWriteTime -AutoSize
