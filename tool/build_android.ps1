param(
    [switch]$DebugBuild,
    [switch]$Arm64Only,
    [switch]$CleanAlias,
    [string]$BuildName,
    [string]$UpdateUrl
)
$ErrorActionPreference = 'Stop'
$projectRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$localProperties = Get-Content -LiteralPath (Join-Path $projectRoot 'android/local.properties')
$sdkLine = $localProperties | Where-Object { $_.StartsWith('flutter.sdk=') } | Select-Object -First 1
$flutterSdk = $sdkLine.Substring('flutter.sdk='.Length).Replace('\\', '\')

# 仅路径含空格或非 ASCII 字符时需要 Junction。其他工作树的别名不能删除或改指向。
$buildRoot = $projectRoot
$temporaryAlias = $null
if ($projectRoot -match '[^\x21-\x7e]') {
    $aliasPath = Join-Path ([IO.Path]::GetTempPath()) 'mecard-build'
    $existing = Get-Item -LiteralPath $aliasPath -Force -ErrorAction SilentlyContinue
    if (-not $CleanAlias -and $existing.LinkType -eq 'Junction' -and $existing.Target -contains $projectRoot) {
        $buildRoot = $aliasPath
    } else {
        if ($existing) {
            $aliasPath = Join-Path ([IO.Path]::GetTempPath()) "mecard-build-$PID"
        }
        $temporaryAlias = New-Item -ItemType Junction -Path $aliasPath -Target $projectRoot
        $buildRoot = $temporaryAlias.FullName
    }
}

Push-Location -LiteralPath $buildRoot
try {
    $dart = Join-Path $flutterSdk 'bin/cache/dart-sdk/bin/dart.exe'
    $flutterTools = Join-Path $flutterSdk 'bin/cache/flutter_tools.snapshot'
    # 保留 Flutter 的依赖检查与插件注册生成步骤，已有旧注册文件也可能缺少新增依赖。
    $buildArgs = @($flutterTools, 'build', 'apk')
    if ($BuildName) { $buildArgs += @('--build-name', $BuildName) }
    if ($UpdateUrl) { $buildArgs += "--dart-define=MECARD_UPDATE_URL=$UpdateUrl" }
    if ($DebugBuild) {
        $buildArgs += '--debug'
    } elseif ($Arm64Only) {
        # 日常真机测试单编 arm64-v8a，避免重复三遍 Dart AOT 编译，产物与全量分包中的 arm64 包完全一致。
        $buildArgs += @('--release', '--split-per-abi', '--target-platform', 'android-arm64')
    } else {
        $buildArgs += @('--release', '--split-per-abi')
    }
    & $dart @buildArgs
    $buildResult = $LASTEXITCODE
} finally {
    Pop-Location
    if ($null -ne $temporaryAlias) {
        # 非递归，仅移除本次创建的目录联接。
        [IO.Directory]::Delete($temporaryAlias.FullName)
    }
}
if ($buildResult -ne 0) { exit $buildResult }
