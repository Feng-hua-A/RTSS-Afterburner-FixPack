#Requires -Version 5.1
param([switch]$NoElevate, [switch]$NoPause)

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8
$Host.UI.RawUI.WindowTitle = "MSI Afterburner + RTSS 官方渠道检查与升级"

if (-not $NoElevate) {
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin) {
        Write-Host "正在请求管理员权限以安全升级并保留配置..." -ForegroundColor Yellow
        Start-Process -FilePath "powershell.exe" -Verb RunAs -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$PSCommandPath`"")
        exit 0
    }
}

$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$PackRoot  = Split-Path -Parent $ScriptDir
$BackupDir = Join-Path $PackRoot "backups"
$ChnSource = Join-Path $PackRoot "localization\CHN"

$MsiOfficialUrl  = "https://www.msi.com/Landing/afterburner/graphics-cards"
$RtssOfficialUrl = "https://www.guru3d.com/download/rtss-rivatuner-statistics-server-download/"
$AbBetaOfficialUrl = "https://www.guru3d.com/download/msi-afterburner-beta-download/"

function Write-Title([string]$Text) {
    Write-Host ""
    Write-Host "============================================================" -ForegroundColor Cyan
    Write-Host "  $Text" -ForegroundColor Cyan
    Write-Host "============================================================" -ForegroundColor Cyan
}
function Write-Ok([string]$Text)   { Write-Host "  [OK] $Text" -ForegroundColor Green }
function Write-Warn([string]$Text) { Write-Host "  [!]  $Text" -ForegroundColor Yellow }
function Write-Err([string]$Text)  { Write-Host "  [X]  $Text" -ForegroundColor Red }
function Write-Info([string]$Text) { Write-Host "  [-]  $Text" -ForegroundColor Gray }

function Find-AppDir([string]$ExeName, [string[]]$DefaultSubs) {
    $procName = [System.IO.Path]::GetFileNameWithoutExtension($ExeName)
    $running = Get-Process -Name $procName -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($running -and $running.Path -and (Test-Path $running.Path)) {
        return (Split-Path -Parent $running.Path)
    }
    $drives = Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue | Where-Object { $_.Root -match '^[A-Z]:\\$' }
    foreach ($d in $drives) {
        foreach ($sub in $DefaultSubs) {
            $cand = Join-Path $d.Root $sub
            if (Test-Path (Join-Path $cand $ExeName)) { return $cand }
        }
    }
    return $null
}

function Get-WingetLatestVersion([string]$PackageId) {
    try {
        $out = & winget show --id $PackageId --exact --source winget --accept-source-agreements 2>&1
        foreach ($line in $out) {
            if ($line -match '^\s*(Version|版本)\s*:\s*(.+)$') {
                return $Matches[2].Trim()
            }
        }
    } catch {}
    return $null
}

function Backup-BeforeUpgrade([string]$RtssDir, [string]$AbDir) {
    $stamp = (Get-Date -Format "yyyyMMdd_HHmmss") + "_PreUpgrade"
    $dest = Join-Path $BackupDir $stamp
    New-Item -ItemType Directory -Path $dest -Force | Out-Null
    if ($RtssDir -and (Test-Path (Join-Path $RtssDir "Profiles"))) {
        Copy-Item -Path (Join-Path $RtssDir "Profiles") -Destination (Join-Path $dest "RTSS_Profiles") -Recurse -Force
    }
    if ($RtssDir -and (Test-Path (Join-Path $RtssDir "Localization\CHN"))) {
        Copy-Item -Path (Join-Path $RtssDir "Localization\CHN") -Destination (Join-Path $dest "RTSS_CHN") -Recurse -Force
    }
    if ($RtssDir -and (Test-Path (Join-Path $RtssDir "Skins\default_chn.usf"))) {
        Copy-Item -Path (Join-Path $RtssDir "Skins\default_chn.usf") -Destination (Join-Path $dest "default_chn.usf") -Force
    }
    if ($AbDir -and (Test-Path (Join-Path $AbDir "Profiles"))) {
        Copy-Item -Path (Join-Path $AbDir "Profiles") -Destination (Join-Path $dest "AB_Profiles") -Recurse -Force
    }
    if ($AbDir -and (Test-Path (Join-Path $AbDir "Localization\CHN\Translation"))) {
        Copy-Item -Path (Join-Path $AbDir "Localization\CHN\Translation") -Destination (Join-Path $dest "AB_CHN_Translation") -Recurse -Force
    }
    Write-Ok "升级前已自动备份全部配置与汉化包 -> $dest"
    return $dest
}

function Invoke-SafeWingetInstall([string]$PackageId, [string]$Label, [string]$RtssDir, [string]$AbDir) {
    Write-Title "正在通过微软 Winget 官方源升级 $Label ($PackageId)"
    $bak = Backup-BeforeUpgrade -RtssDir $RtssDir -AbDir $AbDir

    $abWas = [bool](Get-Process -Name "MSIAfterburner" -ErrorAction SilentlyContinue)
    $rtssWas = [bool](Get-Process -Name "RTSS" -ErrorAction SilentlyContinue)

    Write-Info "先安全退出 MSI Afterburner 与 RTSS（避免 RTSSHooks64.dll 被占用）..."
    Stop-Process -Name "MSIAfterburner" -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 600
    Stop-Process -Name "RTSS", "RTSSHooksLoader64", "RTSSHooksLoader" -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 1200

    Write-Info "开始从官方 Winget 源下载并安装（已带官方数字签名与 SHA256 校验）..."
    & winget install --id $PackageId --exact --source winget --accept-package-agreements --accept-source-agreements --force
    $code = $LASTEXITCODE
    if ($code -eq 0 -or $code -eq -1978335189) {
        Write-Ok "$Label 官方安装流程已完成！"
    } else {
        Write-Warn "Winget 返回代码 $code（如安装界面已完成，或提示已装同版则属正常；若下载受网络影响，请选 [4] 用浏览器直下官网）。"
    }

    # 重新定位目录，确保汉化包和屏蔽配置完好保留
    $newRtssDir = Find-AppDir "RTSS.exe" @("Program Files (x86)\RivaTuner Statistics Server", "Program Files\RivaTuner Statistics Server")
    if ($newRtssDir) {
        if ((Test-Path (Join-Path $bak "RTSS_CHN")) -and -not (Test-Path (Join-Path $newRtssDir "Localization\CHN"))) {
            Copy-Item -Path (Join-Path $bak "RTSS_CHN") -Destination (Join-Path $newRtssDir "Localization\CHN") -Recurse -Force
            Write-Ok "已自动补回 RTSS 简体中文汉化包"
        }
        if ((Test-Path (Join-Path $bak "default_chn.usf")) -and -not (Test-Path (Join-Path $newRtssDir "Skins\default_chn.usf"))) {
            Copy-Item -Path (Join-Path $bak "default_chn.usf") -Destination (Join-Path $newRtssDir "Skins\default_chn.usf") -Force
            Write-Ok "已自动补回 RTSS 简体中文主界面皮肤 (default_chn.usf)"
        }
        $bakProf = Join-Path $bak "RTSS_Profiles"
        if (Test-Path $bakProf) {
            $dstProf = Join-Path $newRtssDir "Profiles"
            if (-not (Test-Path $dstProf)) { New-Item -ItemType Directory -Path $dstProf -Force | Out-Null }
            Get-ChildItem $bakProf -Filter "*.cfg" | ForEach-Object {
                if (-not (Test-Path (Join-Path $dstProf $_.Name))) {
                    Copy-Item $_.FullName -Destination $dstProf -Force
                }
            }
            Write-Ok "已核对保留 RTSS 桌面软件屏蔽名单 (.cfg)"
        }
    }

    $newAbDir = Find-AppDir "MSIAfterburner.exe" @("Program Files (x86)\MSI Afterburner", "Program Files\MSI Afterburner")
    if ($newAbDir -and (Test-Path (Join-Path $bak "AB_CHN_Translation"))) {
        $abChnDst = Join-Path $newAbDir "Localization\CHN\Translation"
        if (-not (Test-Path (Join-Path $abChnDst "Plugins\Monitoring\PSU.dll\Internal"))) {
            Copy-Item -Path (Join-Path $bak "AB_CHN_Translation\*") -Destination $abChnDst -Recurse -Force
            Write-Ok "已自动补回 MSI Afterburner 完整设置菜单汉化包"
        }
    }
    if ($abWas -and $newAbDir -and (Test-Path (Join-Path $newAbDir "MSIAfterburner.exe"))) {
        Start-Process -FilePath (Join-Path $newAbDir "MSIAfterburner.exe") -ArgumentList "/m"
        Start-Sleep -Milliseconds 1200
    }
    if ($rtssWas -and $newRtssDir -and (Test-Path (Join-Path $newRtssDir "RTSS.exe"))) {
        if (-not (Get-Process -Name "RTSS" -ErrorAction SilentlyContinue)) {
            Start-Process -FilePath (Join-Path $newRtssDir "RTSS.exe") -ArgumentList "/m"
        }
    }
}

# ==================== 主逻辑 ====================

Write-Title "MSI Afterburner + RTSS 官方渠道更新检测"
Write-Info "说明：不修改官方签名 EXE，绕过滞后的软件内置更新器，直接走微软官方 Winget / 官网下载。"
Write-Host ""

$RtssDir = Find-AppDir "RTSS.exe" @("Program Files (x86)\RivaTuner Statistics Server", "Program Files\RivaTuner Statistics Server")
$AbDir   = Find-AppDir "MSIAfterburner.exe" @("Program Files (x86)\MSI Afterburner", "Program Files\MSI Afterburner")

$localAb   = if ($AbDir)   { (Get-Item (Join-Path $AbDir "MSIAfterburner.exe")).VersionInfo.FileVersion } else { "未安装" }
$localRtss = if ($RtssDir) { (Get-Item (Join-Path $RtssDir "RTSS.exe")).VersionInfo.FileVersion } else { "未安装" }

Write-Host "  本机 MSI Afterburner : $localAb" -ForegroundColor White
Write-Host "  本机 RTSS            : $localRtss" -ForegroundColor White
Write-Host ""

$hasWinget = [bool](Get-Command winget -ErrorAction SilentlyContinue)
if ($hasWinget) {
    Write-Info "正在查询微软官方 Winget 源最新版本号（约需 3-5 秒）..."
    $wingetRtss   = Get-WingetLatestVersion "Guru3D.RTSS"
    $wingetAb     = Get-WingetLatestVersion "Guru3D.Afterburner"
    $wingetAbBeta = Get-WingetLatestVersion "Guru3D.Afterburner.Beta"

    Write-Host ""
    Write-Host ("  官方源 RTSS 正式版            : {0}" -f ($(if($wingetRtss){$wingetRtss}else{"查询失败"}))) -ForegroundColor Green
    Write-Host ("  官方源 Afterburner 正式版     : {0}" -f ($(if($wingetAb){$wingetAb}else{"查询失败"}))) -ForegroundColor Green
    Write-Host ("  官方源 Afterburner 最新 Beta  : {0}" -f ($(if($wingetAbBeta){$wingetAbBeta}else{"查询失败"}))) -ForegroundColor Green
} else {
    Write-Warn "本机未检测到 Windows Winget，可直接选 [4] 用浏览器打开官方下载页手动下载。"
}

Write-Host ""
Write-Host "请选择更新方式：" -ForegroundColor Cyan
if ($hasWinget) {
    Write-Host "  [1] 一键升级 RTSS 到官方最新正式版（Guru3D.RTSS）" -ForegroundColor Green
    Write-Host "  [2] 一键升级 MSI Afterburner 到官方正式版（Guru3D.Afterburner）"
    Write-Host "  [3] 一键升级 MSI Afterburner 到官方最新 Beta 版（Guru3D.Afterburner.Beta）"
}
Write-Host "  [4] 在浏览器中打开唯一官方下载页（MSI 官网 + Guru3D 官方 RTSS 页）"
Write-Host "  [5] 检查并升级本修复工具包自身（同步 GitHub 最新版）" -ForegroundColor Yellow
Write-Host "  [0] 返回 / 退出"
Write-Host ""

$ans = (Read-Host "请输入编号").Trim()
switch ($ans) {
    "1" { if ($hasWinget) { Invoke-SafeWingetInstall "Guru3D.RTSS" "RTSS" $RtssDir $AbDir } }
    "2" { if ($hasWinget) { Invoke-SafeWingetInstall "Guru3D.Afterburner" "MSI Afterburner" $RtssDir $AbDir } }
    "3" { if ($hasWinget) { Invoke-SafeWingetInstall "Guru3D.Afterburner.Beta" "MSI Afterburner Beta" $RtssDir $AbDir } }
    "4" {
        Start-Process $MsiOfficialUrl
        Start-Process $RtssOfficialUrl
        Start-Process $AbBetaOfficialUrl
        Write-Ok "已用默认浏览器打开 MSI 官网与 Guru3D 官方下载页。"
    }
    "5" {
        $packUpd = Join-Path $ScriptDir "update_pack.ps1"
        if (Test-Path $packUpd) {
            & powershell -NoProfile -ExecutionPolicy Bypass -File $packUpd -NoPause
        } else {
            Write-Err "未找到 update_pack.ps1"
        }
    }
    "0" { Write-Info "已退出更新检测。" }
    default { Write-Warn "无效选项。" }
}
if (-not $NoPause) {
    Write-Host ""
    for ($i = 3; $i -ge 1; $i--) {
        Write-Host ("`r  窗口将在 {0} 秒后自动关闭..." -f $i) -NoNewline -ForegroundColor Gray
        Start-Sleep -Seconds 1
    }
    Write-Host ""
}
