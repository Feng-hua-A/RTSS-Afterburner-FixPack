#Requires -Version 5.1
param([string]$Version = "v1.2.0")
$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$PackRoot  = Split-Path -Parent $ScriptDir
$DistDir   = Join-Path $PackRoot "dist"
$StageDir  = Join-Path $DistDir "RTSS-Afterburner-FixPack"
$ZipPath   = Join-Path $DistDir "RTSS-Afterburner-FixPack-$Version.zip"

if (Test-Path $StageDir) { Remove-Item $StageDir -Recurse -Force }
if (Test-Path $ZipPath)  { Remove-Item $ZipPath -Force }
New-Item -ItemType Directory -Path $StageDir -Force | Out-Null

$includeItems = @(
    "一键修复.bat",
    "检查官方更新.bat",
    "紧急解锁与拉回窗口.bat",
    "blacklist.txt",
    "README.md",
    "LICENSE",
    "localization",
    "scripts",
    "assets"
)

foreach ($item in $includeItems) {
    $src = Join-Path $PackRoot $item
    if (Test-Path $src) {
        Copy-Item -Path $src -Destination (Join-Path $StageDir $item) -Recurse -Force
    }
}

# 发行包内不需要打包脚本本身
$buildScriptInStage = Join-Path $StageDir "scripts\build_release.ps1"
if (Test-Path $buildScriptInStage) { Remove-Item $buildScriptInStage -Force }

Compress-Archive -Path $StageDir -DestinationPath $ZipPath -CompressionLevel Optimal
Remove-Item $StageDir -Recurse -Force

$fi = Get-Item $ZipPath
Write-Output "Built clean release zip: $($fi.FullName) ($($fi.Length) bytes)"
