#Requires -Version 5.1
param([switch]$NoElevate)

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$PackRoot  = Split-Path -Parent $ScriptDir
$VersionFile = Join-Path $PackRoot "VERSION"
$PackVersion = if (Test-Path $VersionFile) { ((Get-Content $VersionFile -Encoding UTF8 -ErrorAction SilentlyContinue | Select-Object -First 1) -as [string]).Trim() } else { "v1.4.0" }
if ([string]::IsNullOrWhiteSpace($PackVersion)) { $PackVersion = "v1.4.0" }

$Host.UI.RawUI.WindowTitle = "MSI Afterburner + RTSS 一键排雷修复 & 全中文汉化包 $PackVersion"

if (-not $NoElevate) {
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin) {
        Write-Host "正在请求管理员权限以修改 RTSS / Afterburner 配置..." -ForegroundColor Yellow
        Start-Process -FilePath "powershell.exe" -Verb RunAs -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$PSCommandPath`"")
        exit 0
    }
}

$ErrorActionPreference = "Stop"

$BackupDir = Join-Path $PackRoot "backups"
$BlacklistFile = Join-Path $PackRoot "blacklist.txt"
$ChnSourceDir   = Join-Path $PackRoot "localization\CHN"
$ChnSkinFile    = Join-Path $PackRoot "localization\default_chn.usf"
$AbChnSourceDir = Join-Path $PackRoot "localization\AB_CHN\Translation"
$UpdaterScript     = Join-Path $ScriptDir "official_updater.ps1"
$PackUpdaterScript = Join-Path $ScriptDir "update_pack.ps1"

# ==================== 工具函数 ====================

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

function Read-YesNo([string]$Prompt) {
    while ($true) {
        $ans = (Read-Host "$Prompt (y/n)").Trim().ToLowerInvariant()
        if ($ans -eq "y") { return $true }
        if ($ans -eq "n") { return $false }
        Write-Warn "请输入 y（是）或 n（否）。"
    }
}

function Exit-WithCountdown([int]$Seconds = 3) {
    Write-Host ""
    for ($i = $Seconds; $i -ge 1; $i--) {
        Write-Host ("`r  窗口将在 {0} 秒后自动关闭..." -f $i) -NoNewline -ForegroundColor Gray
        Start-Sleep -Seconds 1
    }
    Write-Host ""
    exit 0
}

function Find-InstallDir {
    param(
        [string]$ExeName,
        [string[]]$DefaultSubPaths,
        [string]$UninstallPattern
    )
    # 1. 从运行中进程查找
    $procName = [System.IO.Path]::GetFileNameWithoutExtension($ExeName)
    $running = Get-Process -Name $procName -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($running -and $running.Path -and (Test-Path $running.Path)) {
        return (Split-Path -Parent $running.Path)
    }

    # 2. 从注册表卸载项查找
    $regPaths = @(
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*"
    )
    foreach ($rp in $regPaths) {
        $items = Get-ItemProperty $rp -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match $UninstallPattern }
        foreach ($item in $items) {
            if ($item.InstallLocation -and (Test-Path (Join-Path $item.InstallLocation $ExeName))) {
                return $item.InstallLocation.TrimEnd('\')
            }
            if ($item.DisplayIcon) {
                $iconPath = ($item.DisplayIcon -split ',')[0].Trim('"')
                if (Test-Path $iconPath) {
                    $dir = Split-Path -Parent $iconPath
                    if (Test-Path (Join-Path $dir $ExeName)) { return $dir }
                }
            }
            if ($item.UninstallString) {
                $uPath = ($item.UninstallString -replace '^"([^"]+)".*$', '$1').Trim('"')
                if (Test-Path $uPath) {
                    $dir = Split-Path -Parent $uPath
                    if (Test-Path (Join-Path $dir $ExeName)) { return $dir }
                }
            }
        }
    }

    # 3. 扫描本地所有固定盘符常见路径
    $drives = Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue | Where-Object { $_.Root -match '^[A-Z]:\\$' }
    foreach ($d in $drives) {
        foreach ($sub in $DefaultSubPaths) {
            $candidate = Join-Path $d.Root $sub
            if (Test-Path (Join-Path $candidate $ExeName)) {
                return $candidate
            }
        }
    }

    return $null
}

function Set-IniKey {
    param(
        [string]$FilePath,
        [string]$Section,
        [string]$Key,
        [string]$Value
    )
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $lines = New-Object System.Collections.Generic.List[string]
    if (Test-Path $FilePath) {
        $raw = [System.IO.File]::ReadAllText($FilePath, $utf8NoBom)
        if ($raw.Length -gt 0) {
            foreach ($l in ($raw -split "`r?`n")) { $lines.Add($l) }
            if ($lines.Count -gt 0 -and $lines[$lines.Count - 1] -eq "") {
                $lines.RemoveAt($lines.Count - 1)
            }
        }
    }

    $secHeader = "[$Section]"
    $secIndex = -1
    $nextSecIndex = $lines.Count
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $trim = $lines[$i].Trim()
        if ($trim -ieq $secHeader) {
            $secIndex = $i
            for ($j = $i + 1; $j -lt $lines.Count; $j++) {
                if ($lines[$j].Trim() -match '^\[.+\]$') {
                    $nextSecIndex = $j
                    break
                }
            }
            break
        }
    }

    if ($secIndex -eq -1) {
        $lines.Add($secHeader)
        $lines.Add("$Key=$Value")
    } else {
        $keyPattern = "^\s*" + [regex]::Escape($Key) + "\s*="
        $found = $false
        for ($i = $secIndex + 1; $i -lt $nextSecIndex; $i++) {
            if ($lines[$i] -match $keyPattern) {
                $lines[$i] = "$Key=$Value"
                $found = $true
                break
            }
        }
        if (-not $found) {
            $insertAt = $nextSecIndex
            while ($insertAt -gt ($secIndex + 1) -and $lines[$insertAt - 1].Trim() -eq "") {
                $insertAt--
            }
            $lines.Insert($insertAt, "$Key=$Value")
        }
    }

    $parent = Split-Path -Parent $FilePath
    if (-not (Test-Path $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
    [System.IO.File]::WriteAllText($FilePath, (($lines -join "`r`n") + "`r`n"), $utf8NoBom)
}

function Get-IniKey {
    param(
        [string]$FilePath,
        [string]$Section,
        [string]$Key
    )
    if (-not (Test-Path $FilePath)) { return $null }
    $inSec = $false
    $secHeader = "[$Section]"
    $keyPattern = "^\s*" + [regex]::Escape($Key) + "\s*=\s*(.*)$"
    foreach ($line in (Get-Content $FilePath -ErrorAction SilentlyContinue)) {
        $trim = $line.Trim()
        if ($trim -match '^\[.+\]$') {
            $inSec = ($trim -ieq $secHeader)
            continue
        }
        if ($inSec -and $line -match $keyPattern) {
            return $Matches[1].Trim()
        }
    }
    return $null
}

function New-ConfigBackup {
    param([string]$RtssDir, [string]$AbDir, [string]$Tag)
    $stamp = (Get-Date -Format "yyyyMMdd_HHmmss") + "_" + $Tag
    $dest = Join-Path $BackupDir $stamp
    New-Item -ItemType Directory -Path $dest -Force | Out-Null

    $manifest = @{
        Timestamp = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
        Tag       = $Tag
        RtssDir   = $RtssDir
        AbDir     = $AbDir
        Items     = @()
    }

    if ($RtssDir -and (Test-Path (Join-Path $RtssDir "Profiles"))) {
        $rtssBack = Join-Path $dest "RTSS_Profiles"
        Copy-Item -Path (Join-Path $RtssDir "Profiles") -Destination $rtssBack -Recurse -Force
        $manifest.Items += "RTSS_Profiles"
    }
    if ($RtssDir) {
        $chnPath = Join-Path $RtssDir "Localization\CHN"
        if (Test-Path $chnPath) {
            Copy-Item -Path $chnPath -Destination (Join-Path $dest "RTSS_CHN") -Recurse -Force
            $manifest.Items += "RTSS_CHN"
        } else {
            $manifest.Items += "RTSS_CHN_ABSENT"
        }
        $skinPath = Join-Path $RtssDir "Skins\default_chn.usf"
        if (Test-Path $skinPath) {
            Copy-Item -Path $skinPath -Destination (Join-Path $dest "default_chn.usf") -Force
            $manifest.Items += "RTSS_CHN_SKIN"
        } else {
            $manifest.Items += "RTSS_CHN_SKIN_ABSENT"
        }
    }
    if ($AbDir -and (Test-Path (Join-Path $AbDir "Profiles"))) {
        $abBack = Join-Path $dest "AB_Profiles"
        Copy-Item -Path (Join-Path $AbDir "Profiles") -Destination $abBack -Recurse -Force
        $manifest.Items += "AB_Profiles"
    }
    if ($AbDir -and (Test-Path (Join-Path $AbDir "Localization\CHN\Translation"))) {
        Copy-Item -Path (Join-Path $AbDir "Localization\CHN\Translation") -Destination (Join-Path $dest "AB_CHN_Translation") -Recurse -Force
        $manifest.Items += "AB_CHN_Translation"
    }

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText((Join-Path $dest "manifest.json"), ($manifest | ConvertTo-Json -Depth 4), $utf8NoBom)
    Write-Ok "已自动备份旧配置到: $dest"
    return $dest
}

function Stop-AppsForEdit {
    param([string]$RtssDir, [string]$AbDir)
    $state = @{
        AbWasRunning   = $false
        RtssWasRunning = $false
    }
    if (Get-Process -Name "MSIAfterburner" -ErrorAction SilentlyContinue) {
        $state.AbWasRunning = $true
        Write-Info "正在暂时关闭 MSI Afterburner（防止退出时覆盖新配置）..."
        Stop-Process -Name "MSIAfterburner" -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 600
    }
    if (Get-Process -Name "RTSS", "RTSSHooksLoader64", "RTSSHooksLoader" -ErrorAction SilentlyContinue) {
        $state.RtssWasRunning = $true
        Write-Info "正在暂时关闭 RTSS..."
        Stop-Process -Name "RTSS", "RTSSHooksLoader64", "RTSSHooksLoader" -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 1000
    }
    return $state
}

function Restart-AppsIfNeeded {
    param([hashtable]$State, [string]$RtssDir, [string]$AbDir)
    if ($State.AbWasRunning -and $AbDir -and (Test-Path (Join-Path $AbDir "MSIAfterburner.exe"))) {
        Write-Info "正在重新启动 MSI Afterburner..."
        Start-Process -FilePath (Join-Path $AbDir "MSIAfterburner.exe") -ArgumentList "/m"
        Start-Sleep -Milliseconds 1200
    }
    if ($State.RtssWasRunning -and $RtssDir -and (Test-Path (Join-Path $RtssDir "RTSS.exe"))) {
        if (-not (Get-Process -Name "RTSS" -ErrorAction SilentlyContinue)) {
            Write-Info "正在重新启动 RTSS..."
            Start-Process -FilePath (Join-Path $RtssDir "RTSS.exe") -ArgumentList "/m"
        }
    }
}

# ==================== 各项修复模块 ====================

function Apply-FixBlacklist {
    param([string]$RtssDir, [bool]$SetGlobalLow = $true)
    if (-not $RtssDir) { Write-Err "未检测到 RTSS 安装目录，跳过屏蔽名单写入。"; return }
    $profilesDir = Join-Path $RtssDir "Profiles"
    if (-not (Test-Path $profilesDir)) { New-Item -ItemType Directory -Path $profilesDir -Force | Out-Null }

    if (-not (Test-Path $BlacklistFile)) {
        Write-Err "未找到 blacklist.txt: $BlacklistFile"
        return
    }

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $entries = Get-Content $BlacklistFile -Encoding UTF8 | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne "" -and -not $_.StartsWith("#") }
    $created = 0
    $skipped = 0
    foreach ($exe in $entries) {
        $cfgPath = Join-Path $profilesDir "$exe.cfg"
        if (-not (Test-Path $cfgPath)) {
            [System.IO.File]::WriteAllText($cfgPath, "[Hooking]`r`nEnableHooking=0`r`n", $utf8NoBom)
            $created++
        } else {
            # 若已存在，仅更新 EnableHooking=0，保留其他自定义项
            $cur = Get-IniKey -FilePath $cfgPath -Section "Hooking" -Key "EnableHooking"
            if ($cur -ne "0") {
                Set-IniKey -FilePath $cfgPath -Section "Hooking" -Key "EnableHooking" -Value "0"
                $created++
            } else {
                $skipped++
            }
        }
    }
    Write-Ok "桌面软件防死锁屏蔽完成：新增/更新 $created 个，已存在保留 $skipped 个（来源 blacklist.txt）"

    if ($SetGlobalLow) {
        $globalPath = Join-Path $profilesDir "Global"
        Set-IniKey -FilePath $globalPath -Section "Hooking" -Key "EnableHooking" -Value "1"
        Set-IniKey -FilePath $globalPath -Section "Hooking" -Key "EnableFloatingInjectionAddress" -Value "0"
        Set-IniKey -FilePath $globalPath -Section "Hooking" -Key "EnableDynamicOffsetDetection" -Value "0"
        Set-IniKey -FilePath $globalPath -Section "Hooking" -Key "HookLoadLibrary" -Value "0"
        Write-Ok "已将 Global 检测级别设为安全的 Low（游戏自动识别，桌面软件已拉黑）"
    }
}

function Apply-FixHdrGlobal {
    param([string]$RtssDir, [bool]$NeutralColor = $false)
    if (-not $RtssDir) { Write-Err "未检测到 RTSS 安装目录，跳过 HDR 修复。"; return }
    $globalPath = Join-Path $RtssDir "Profiles\Global"
    Set-IniKey -FilePath $globalPath -Section "RendererDirect3D11" -Key "HDR" -Value "-1"
    Set-IniKey -FilePath $globalPath -Section "RendererDirect3D12" -Key "HDR" -Value "-1"
    Write-Ok "已在 Global 开启 HDR 半自动色彩空间转换（D3D11 / D3D12: HDR=-1）"

    if ($NeutralColor) {
        Set-IniKey -FilePath $globalPath -Section "OSD" -Key "BaseColor" -Value "00C0C0C0"
        Write-Ok "已将 OSD 默认基础颜色切换为低饱和护眼中灰白（#C0C0C0）"
    }
}

function Apply-FixSingleGameHdr {
    param([string]$RtssDir)
    if (-not $RtssDir) { Write-Err "未检测到 RTSS 安装目录。"; return }
    Write-Host ""
    $exe = Read-Host "请输入游戏主程序名（例如 Cyberpunk2077.exe 或 BlackMythWukong-Win64-Shipping.exe）"
    $exe = $exe.Trim().Trim('"')
    if ([string]::IsNullOrWhiteSpace($exe)) { Write-Warn "已取消。"; return }
    if ($exe -notmatch '\.exe$') { $exe = "$exe.exe" }

    Write-Host "请选择该游戏的 HDR 渲染模式：" -ForegroundColor Cyan
    Write-Host "  [1] HDR=2  强制 HDR10 转换  （治：文字超亮刺眼、橙变荧光红）"
    Write-Host "  [2] HDR=1  强制 scRGB 转换  （治：文字暗淡发灰、无色）"
    Write-Host "  [3] HDR=-1 半自动检测       （推荐默认）"
    Write-Host "  [4] HDR=0  强制关闭转换     （原样 SDR）"
    $c = Read-Host "请输入选项 (1-4)"
    $val = switch ($c.Trim()) {
        "1" { "2" }
        "2" { "1" }
        "3" { "-1" }
        "4" { "0" }
        default { $null }
    }
    if ($null -eq $val) { Write-Warn "无效选项，已取消。"; return }

    New-ConfigBackup -RtssDir $RtssDir -AbDir $null -Tag "SingleGameHDR" | Out-Null
    $state = Stop-AppsForEdit -RtssDir $RtssDir -AbDir $null
    $cfgPath = Join-Path $RtssDir "Profiles\$exe.cfg"
    Set-IniKey -FilePath $cfgPath -Section "RendererDirect3D11" -Key "HDR" -Value $val
    Set-IniKey -FilePath $cfgPath -Section "RendererDirect3D12" -Key "HDR" -Value $val
    Write-Ok "已为 $exe 写入 HDR=$val -> $cfgPath"
    Restart-AppsIfNeeded -State $state -RtssDir $RtssDir -AbDir $null
}

function Apply-FixGpuPowerStutter {
    param([string]$AbDir)
    if (-not $AbDir) { Write-Warn "未检测到 MSI Afterburner 安装目录，跳过功耗监控微卡顿修复。"; return }
    $abCfg = Join-Path $AbDir "Profiles\MSIAfterburner.cfg"
    if (-not (Test-Path $abCfg)) {
        Write-Warn "未找到 Afterburner 用户配置文件 ($abCfg)，可能尚未运行过或尚未保存设置。"
        return
    }
    $sources = Get-IniKey -FilePath $abCfg -Section "Settings" -Key "Sources"
    if (-not $sources) {
        Write-Warn "配置文件中未找到 Sources 列表，跳过。"
        return
    }

    $items = $sources -split ','
    $changed = @()
    $newItems = foreach ($it in $items) {
        if ($it -match '^\+(GPU\d*\s+power(\s+percent)?|Power(\s+percent)?)$') {
            $changed += $it
            "-" + $it.Substring(1)
        } else {
            $it
        }
    }

    if ($changed.Count -gt 0) {
        Set-IniKey -FilePath $abCfg -Section "Settings" -Key "Sources" -Value ($newItems -join ',')
        Write-Ok "已关闭易引发 1% Low 微卡顿的 GPU 功耗轮询项：$($changed -join ', ')"
    } else {
        Write-Ok "GPU Power 监控轮询已处于关闭状态，无需修改。"
    }

    # 检查轮询间隔是否过于激进 (<1000ms)
    $poll = Get-IniKey -FilePath $abCfg -Section "Settings" -Key "HwPollPeriod"
    if ($poll -and ([int]$poll -lt 1000)) {
        Set-IniKey -FilePath $abCfg -Section "Settings" -Key "HwPollPeriod" -Value "1000"
        Write-Ok "硬件轮询间隔 HwPollPeriod 由 ${poll}ms 调整为推荐值 1000ms（降低后台中断开销）"
    }
}

function Apply-FixHookCompat {
    param([string]$RtssDir, [string]$AbDir)
    if ($RtssDir) {
        $globalPath = Join-Path $RtssDir "Profiles\Global"
        Set-IniKey -FilePath $globalPath -Section "Hooking" -Key "UseDetours" -Value "1"
        Set-IniKey -FilePath $globalPath -Section "Hooking" -Key "InjectionDelay" -Value "15000"
        Write-Ok "RTSS 已启用 Microsoft Detours API 挂钩（UseDetours=1）与 15s 延迟注入（兼容帧生成/Smooth Motion/第三方叠加层）"

        $rtssCfg = Join-Path $RtssDir "Profiles\Config"
        Set-IniKey -FilePath $rtssCfg -Section "Settings" -Key "UpdateCheckingAllowBetas" -Value "1"
        Write-Ok "RTSS 已开启 Beta 更新检测通道"
    }
    if ($AbDir) {
        $abCfg = Join-Path $AbDir "Profiles\MSIAfterburner.cfg"
        if (Test-Path $abCfg) {
            Set-IniKey -FilePath $abCfg -Section "Settings" -Key "UpdateCheckingAllowBetas" -Value "1"
            Write-Ok "MSI Afterburner 已开启 Beta 更新检测通道"
        }
    }
}

function Apply-FixRtssChinese {
    param([string]$RtssDir)
    if (-not $RtssDir) { Write-Err "未检测到 RTSS 安装目录，跳过汉化安装。"; return }
    if (-not (Test-Path $ChnSourceDir)) {
        Write-Err "未找到汉化包目录: $ChnSourceDir"
        return
    }
    $targetChn = Join-Path $RtssDir "Localization\CHN"
    if (Test-Path $targetChn) { Remove-Item $targetChn -Recurse -Force }
    Copy-Item -Path $ChnSourceDir -Destination $targetChn -Recurse -Force

    $rtssCfg = Join-Path $RtssDir "Profiles\Config"
    Set-IniKey -FilePath $rtssCfg -Section "Settings" -Key "Language" -Value "CHN"
    Set-IniKey -FilePath $rtssCfg -Section "Settings" -Key "ShowTooltips" -Value "1"

    if (Test-Path $ChnSkinFile) {
        $skinsDir = Join-Path $RtssDir "Skins"
        if (-not (Test-Path $skinsDir)) { New-Item -ItemType Directory -Path $skinsDir -Force | Out-Null }
        Copy-Item -Path $ChnSkinFile -Destination (Join-Path $skinsDir "default_chn.usf") -Force
        Set-IniKey -FilePath $rtssCfg -Section "Settings" -Key "Skin" -Value "default_chn.usf"
        Write-Ok "已安装并启用 RTSS 真·简体中文主界面皮肤 -> $skinsDir\default_chn.usf"
    }
    Write-Ok "已安装 RTSS 官方规范简体中文语言包 -> $targetChn"
    Write-Ok "已启用界面语言 Language=CHN、全中文主界面皮肤与悬停中文提示（重启 RTSS 生效）"
}

function Apply-FixAbChinese {
    param([string]$AbDir)
    if (-not $AbDir) { Write-Warn "未检测到 MSI Afterburner 安装目录，跳过小飞机汉化补全。"; return }
    if (-not (Test-Path $AbChnSourceDir)) {
        Write-Err "未找到小飞机汉化补全目录: $AbChnSourceDir"
        return
    }
    $targetDir = Join-Path $AbDir "Localization\CHN\Translation"
    if (-not (Test-Path $targetDir)) { New-Item -ItemType Directory -Path $targetDir -Force | Out-Null }
    Copy-Item -Path "$AbChnSourceDir\*" -Destination $targetDir -Recurse -Force

    $abCfg = Join-Path $AbDir "Profiles\MSIAfterburner.cfg"
    if (Test-Path $abCfg) {
        Set-IniKey -FilePath $abCfg -Section "Settings" -Key "Language" -Value "CHN"
    }
    Write-Ok "已补全 MSI Afterburner 全部 629 条缺失/空白设置菜单与监控插件中文翻译 -> $targetDir"
    Write-Ok "覆盖：常规/风扇/监控/OSD布局/警报/基准测试/录像/AIDA64/HWiNFO/PerfCounter/PSU 12VHPWR 等全部菜单"
}

function Restore-FromBackup {
    if (-not (Test-Path $BackupDir)) { Write-Warn "目前没有任何备份记录。"; return }
    $dirs = Get-ChildItem $BackupDir -Directory | Sort-Object Name -Descending
    if (-not $dirs -or $dirs.Count -eq 0) { Write-Warn "目前没有任何备份记录。"; return }

    Write-Title "选择要还原的备份"
    for ($i = 0; $i -lt $dirs.Count; $i++) {
        $mFile = Join-Path $dirs[$i].FullName "manifest.json"
        $desc = $dirs[$i].Name
        if (Test-Path $mFile) {
            $m = Get-Content $mFile -Raw -Encoding UTF8 | ConvertFrom-Json
            $desc = "$($m.Timestamp)  [$($m.Tag)]  ($($m.Items -join ', '))"
        }
        Write-Host ("  [{0}] {1}" -f ($i + 1), $desc)
    }
    $pick = Read-Host "请输入要还原的编号（直接回车取消）"
    if ([string]::IsNullOrWhiteSpace($pick)) { return }
    $idx = 0
    if (-not [int]::TryParse($pick, [ref]$idx) -or $idx -lt 1 -or $idx -gt $dirs.Count) {
        Write-Err "编号无效。"
        return
    }
    $chosen = $dirs[$idx - 1]
    $mFile = Join-Path $chosen.FullName "manifest.json"
    $m = Get-Content $mFile -Raw -Encoding UTF8 | ConvertFrom-Json

    $state = Stop-AppsForEdit -RtssDir $m.RtssDir -AbDir $m.AbDir

    $rtssBack = Join-Path $chosen.FullName "RTSS_Profiles"
    if ($m.RtssDir -and (Test-Path $rtssBack)) {
        $target = Join-Path $m.RtssDir "Profiles"
        if (Test-Path $target) { Remove-Item $target -Recurse -Force }
        Copy-Item -Path $rtssBack -Destination $target -Recurse -Force
        Write-Ok "已还原 RTSS Profiles -> $target"
    }
    if ($m.RtssDir) {
        $chnBack = Join-Path $chosen.FullName "RTSS_CHN"
        $chnTarget = Join-Path $m.RtssDir "Localization\CHN"
        if (Test-Path $chnBack) {
            if (Test-Path $chnTarget) { Remove-Item $chnTarget -Recurse -Force }
            Copy-Item -Path $chnBack -Destination $chnTarget -Recurse -Force
            Write-Ok "已还原 RTSS 汉化包"
        } elseif ($m.Items -contains "RTSS_CHN_ABSENT" -and (Test-Path $chnTarget)) {
            Remove-Item $chnTarget -Recurse -Force
            Write-Ok "已移除修复包安装的 RTSS 汉化包"
        }
        $skinBack = Join-Path $chosen.FullName "default_chn.usf"
        $skinTarget = Join-Path $m.RtssDir "Skins\default_chn.usf"
        if (Test-Path $skinBack) {
            Copy-Item -Path $skinBack -Destination $skinTarget -Force
            Write-Ok "已还原 RTSS 中文主界面皮肤"
        } elseif ($m.Items -contains "RTSS_CHN_SKIN_ABSENT" -and (Test-Path $skinTarget)) {
            Remove-Item $skinTarget -Force
            Write-Ok "已移除修复包安装的 RTSS 中文主界面皮肤"
        }
    }
    $abBack = Join-Path $chosen.FullName "AB_Profiles"
    if ($m.AbDir -and (Test-Path $abBack)) {
        $target = Join-Path $m.AbDir "Profiles"
        if (Test-Path $target) { Remove-Item $target -Recurse -Force }
        Copy-Item -Path $abBack -Destination $target -Recurse -Force
        Write-Ok "已还原 Afterburner Profiles -> $target"
    }
    $abChnBack = Join-Path $chosen.FullName "AB_CHN_Translation"
    if ($m.AbDir -and (Test-Path $abChnBack)) {
        $target = Join-Path $m.AbDir "Localization\CHN\Translation"
        if (Test-Path $target) { Remove-Item $target -Recurse -Force }
        Copy-Item -Path $abChnBack -Destination $target -Recurse -Force
        Write-Ok "已还原 MSI Afterburner 原版中文翻译文件"
    }

    Restart-AppsIfNeeded -State $state -RtssDir $m.RtssDir -AbDir $m.AbDir
    Write-Ok "还原完成！"
}

function Run-HealthCheck {
    param([string]$RtssDir, [string]$AbDir)
    Write-Title "MSI Afterburner + RTSS 健康体检报告"

    if ($AbDir) {
        $abExe = Get-Item (Join-Path $AbDir "MSIAfterburner.exe")
        Write-Info "MSI Afterburner: v$($abExe.VersionInfo.FileVersion)  ($($abExe.LastWriteTime.ToString('yyyy-MM-dd')))  [$AbDir]"
        $abCfg = Join-Path $AbDir "Profiles\MSIAfterburner.cfg"
        $sources = Get-IniKey -FilePath $abCfg -Section "Settings" -Key "Sources"
        $poll = Get-IniKey -FilePath $abCfg -Section "Settings" -Key "HwPollPeriod"
        if ($sources -and ($sources -match '(^|,)\+(GPU\d*\s+power(\s+percent)?|Power(\s+percent)?)(,|$)')) {
            Write-Warn "检测到已启用 GPU 功耗监控轮询（易引发 1% Low 微卡顿），建议执行 [5] 关闭"
        } else {
            Write-Ok "GPU 功耗监控轮询已关闭（无 1% Low 功耗轮询风险）"
        }
        Write-Info "硬件轮询间隔 HwPollPeriod: ${poll}ms"
        if (Test-Path (Join-Path $AbDir "Localization\CHN\Translation\Plugins\Monitoring\PSU.dll\Internal")) {
            Write-Ok "MSI Afterburner 4.6.7 设置菜单与监控插件汉化补全已安装（0 遗漏）"
        } else {
            Write-Warn "MSI Afterburner 官方中文设置菜单缺失 600+ 条翻译（半中半英），建议执行 [7] 补全"
        }
    } else {
        Write-Warn "未检测到 MSI Afterburner 安装目录"
    }

    if ($RtssDir) {
        $rtssExe = Get-Item (Join-Path $RtssDir "RTSS.exe")
        $verStr = $rtssExe.VersionInfo.FileVersion
        Write-Info "RTSS: v$verStr  ($($rtssExe.LastWriteTime.ToString('yyyy-MM-dd')))  [$RtssDir]"
        try {
            $vObj = [version](($verStr -split '\.')[0..2] -join '.')
            if ($vObj -lt [version]"7.3.7") {
                Write-Warn "当前 RTSS 版本低于 7.3.7，建议前往 Guru3D 官方下载页更新至 7.3.7+"
            } else {
                Write-Ok "RTSS 版本较新"
            }
        } catch {}

        $globalPath = Join-Path $RtssDir "Profiles\Global"
        $eh = Get-IniKey -FilePath $globalPath -Section "Hooking" -Key "EnableHooking"
        $ud = Get-IniKey -FilePath $globalPath -Section "Hooking" -Key "UseDetours"
        $hdr11 = Get-IniKey -FilePath $globalPath -Section "RendererDirect3D11" -Key "HDR"
        $hdr12 = Get-IniKey -FilePath $globalPath -Section "RendererDirect3D12" -Key "HDR"
        $hasWebView = Test-Path (Join-Path $RtssDir "Profiles\msedgewebview2.exe.cfg")

        Write-Info "Global EnableHooking=$eh | UseDetours=$ud | D3D11 HDR=$hdr11 | D3D12 HDR=$hdr12"
        if ($hasWebView) {
            Write-Ok "msedgewebview2.exe 已在屏蔽名单中"
        } else {
            Write-Warn "msedgewebview2.exe 未屏蔽！极易引发 Access_Hook 全盘软件打不开，建议执行 [2]"
        }
        if ($hdr11 -eq "-1" -or $hdr12 -eq "-1") {
            Write-Ok "HDR 半自动色彩空间转换已开启"
        } else {
            Write-Warn "HDR 色彩空间转换未开启（默认 HDR=0 易导致 HDR 游戏文字爆亮或发灰），建议执行 [3]"
        }
        $rtssLang = Get-IniKey -FilePath (Join-Path $RtssDir "Profiles\Config") -Section "Settings" -Key "Language"
        $rtssSkin = Get-IniKey -FilePath (Join-Path $RtssDir "Profiles\Config") -Section "Settings" -Key "Skin"
        $hasChn = Test-Path (Join-Path $RtssDir "Localization\CHN\Description")
        $hasChnSkin = Test-Path (Join-Path $RtssDir "Skins\default_chn.usf")
        if ($hasChn -and $rtssLang -eq "CHN" -and $hasChnSkin -and $rtssSkin -eq "default_chn.usf") {
            Write-Ok "RTSS 简体中文语言包 + 全中文主界面皮肤 (default_chn.usf) 均已启用"
        } elseif ($hasChn -and $rtssLang -eq "CHN") {
            Write-Info "RTSS 已启用中文语言包，但尚未切换全中文主界面皮肤（执行 [7] 即可一键启用）"
        } else {
            Write-Info "RTSS 当前未启用简体中文汉化（如需全中文界面可执行 [7]）"
        }
    } else {
        Write-Warn "未检测到 RTSS 安装目录"
    }

    # 检查当前无响应窗口（排除 Windows 后台休眠挂起的 UWP 进程）
    $hung = Get-Process | Where-Object {
        $_.MainWindowHandle -ne 0 -and -not $_.Responding -and
        -not ($_.Threads | Where-Object { $_.WaitReason -eq 'Suspended' } | Select-Object -First 1)
    }
    if ($hung) {
        Write-Warn "检测到无响应窗口进程：$($hung.Name -join ', ')（可运行「紧急解锁与拉回窗口.bat」）"
    } else {
        Write-Ok "当前系统所有前台窗口响应正常"
    }
}

function Parse-PackSemVer([string]$Tag) {
    if (-not $Tag) { return [version]"0.0.0" }
    $clean = ($Tag.Trim() -replace '^[vV]', '')
    if ($clean -match '^(\d+)(?:\.(\d+))?(?:\.(\d+))?(?:\.(\d+))?') {
        $maj = [int]$Matches[1]
        $min = if ($Matches[2]) { [int]$Matches[2] } else { 0 }
        $pat = if ($Matches[3]) { [int]$Matches[3] } else { 0 }
        $rev = if ($Matches[4]) { [int]$Matches[4] } else { 0 }
        return (New-Object System.Version($maj, $min, $pat, $rev))
    }
    return [version]"0.0.0"
}

function Show-PackUpdateBanner {
    # 静默检查 GitHub 最新版本（带 6 小时本地缓存，超时 2.5 秒自动跳过，不影响离线使用）
    try {
        $cacheFile = Join-Path $env:TEMP "rtss_fixpack_update_cache.json"
        $latestTag = $null
        if (Test-Path $cacheFile) {
            $cache = Get-Content $cacheFile -Raw -Encoding UTF8 -ErrorAction SilentlyContinue | ConvertFrom-Json
            if ($cache -and $cache.CheckedAt -and $cache.LatestTag) {
                $age = ((Get-Date) - [DateTime]::Parse($cache.CheckedAt)).TotalHours
                if ($age -lt 6) {
                    $latestTag = [string]$cache.LatestTag
                }
            }
        }
        if (-not $latestTag) {
            try {
                [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            } catch {}
            $req = [System.Net.HttpWebRequest]::Create("https://api.github.com/repos/Feng-hua-A/RTSS-Afterburner-FixPack/releases/latest")
            $req.Method = "GET"
            $req.Timeout = 2500
            $req.ReadWriteTimeout = 2500
            $req.UserAgent = "RTSS-Afterburner-FixPack-Updater"
            $req.Accept = "application/vnd.github+json"
            $resp = $req.GetResponse()
            $sr = New-Object System.IO.StreamReader($resp.GetResponseStream(), [System.Text.Encoding]::UTF8)
            $json = $sr.ReadToEnd()
            $sr.Close()
            $resp.Close()
            $rel = $json | ConvertFrom-Json
            if ($rel -and $rel.tag_name) {
                $latestTag = [string]$rel.tag_name
                $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
                $cObj = @{ CheckedAt = (Get-Date).ToString("o"); LatestTag = $latestTag; HtmlUrl = [string]$rel.html_url }
                [System.IO.File]::WriteAllText($cacheFile, ($cObj | ConvertTo-Json -Compress), $utf8NoBom)
            }
        }
        if ($latestTag -and ((Parse-PackSemVer $PackVersion).CompareTo((Parse-PackSemVer $latestTag)) -lt 0)) {
            Write-Warn ("发现工具包新版本：{0}（当前 {1}）— 输入 [11] 或双击「更新本工具包.bat」即可自动同步 GitHub 最新版！" -f $latestTag, $PackVersion)
        }
    } catch {}
}

# ==================== 主程序 ====================

Write-Title "MSI Afterburner + RTSS 一键排雷修复 & 全中文汉化包 $PackVersion"
Show-PackUpdateBanner

$RtssDir = Find-InstallDir -ExeName "RTSS.exe" -DefaultSubPaths @(
    "Program Files (x86)\RivaTuner Statistics Server",
    "Program Files\RivaTuner Statistics Server"
) -UninstallPattern "RivaTuner Statistics Server"

$AbDir = Find-InstallDir -ExeName "MSIAfterburner.exe" -DefaultSubPaths @(
    "Program Files (x86)\MSI Afterburner",
    "Program Files\MSI Afterburner"
) -UninstallPattern "MSI Afterburner"

if ($RtssDir) { Write-Ok "检测到 RTSS：$RtssDir" } else { Write-Warn "未自动找到 RTSS 安装目录" }
if ($AbDir)   { Write-Ok "检测到 MSI Afterburner：$AbDir" } else { Write-Warn "未自动找到 MSI Afterburner 安装目录" }

if (-not $RtssDir -and -not $AbDir) {
    $manual = Read-Host "请手动粘贴 RTSS 安装目录（直接回车退出）"
    if ($manual -and (Test-Path (Join-Path $manual.Trim('"') "RTSS.exe"))) {
        $RtssDir = $manual.Trim('"')
    } else {
        Write-Err "未检测到有效目录，退出。"
        exit 1
    }
}

while ($true) {
    Write-Host ""
    Write-Host "请选择操作：" -ForegroundColor White
    Write-Host "  [1] 一键推荐全套修复（屏蔽桌面软件 + HDR适配 + 关GPU功耗卡顿 + Detours兼容 + 双软件完整汉化）" -ForegroundColor Green
    Write-Host "  [2] 仅修复：桌面软件死锁/打不开（写入 blacklist.txt 屏蔽名单 + Global设为Low）"
    Write-Host "  [3] 仅修复：HDR 画面文字过曝/暗淡（开启 Global HDR=-1，可选护眼灰白配色）"
    Write-Host "  [4] 单个游戏 HDR 强制微调（个别游戏指定 HDR=2 治爆亮 / HDR=1 治发灰）"
    Write-Host "  [5] 仅修复：GPU 功耗监控导致的 1% Low 游戏微卡顿"
    Write-Host "  [6] 仅修复：帧生成 / Smooth Motion 挂钩兼容（UseDetours=1 + 开启Beta更新）"
    Write-Host "  [7] 仅安装：小飞机设置菜单汉化补全 (629条) + RTSS 全中文锐利皮肤与语言包" -ForegroundColor Cyan
    Write-Host "  [8] 检查并走官方渠道更新（微软 Winget 官方源一键升级 / 官网直链）" -ForegroundColor Cyan
    Write-Host "  [9] 一键还原历史备份"
    Write-Host "  [10] 仅运行系统健康体检（只读，不改任何文件）"
    Write-Host "  [11] 检查并自动升级本工具包（同步 GitHub 最新版）" -ForegroundColor Yellow
    Write-Host "  [0] 退出"
    Write-Host ""
    $choice = (Read-Host "请输入编号").Trim()

    switch ($choice) {
        "1" {
            $useNeutral = Read-YesNo "是否同时把 OSD 字体改成 HDR 护眼中灰白 #C0C0C0？"
            $useChn = Read-YesNo "是否同时安装小飞机 4.6.7 设置汉化补全 + RTSS 全中文锐利皮肤？"
            New-ConfigBackup -RtssDir $RtssDir -AbDir $AbDir -Tag "FullFix" | Out-Null
            $state = Stop-AppsForEdit -RtssDir $RtssDir -AbDir $AbDir
            Apply-FixBlacklist -RtssDir $RtssDir -SetGlobalLow $true
            Apply-FixHdrGlobal -RtssDir $RtssDir -NeutralColor $useNeutral
            Apply-FixGpuPowerStutter -AbDir $AbDir
            Apply-FixHookCompat -RtssDir $RtssDir -AbDir $AbDir
            if ($useChn) {
                Apply-FixRtssChinese -RtssDir $RtssDir
                Apply-FixAbChinese -AbDir $AbDir
            }
            Restart-AppsIfNeeded -State $state -RtssDir $RtssDir -AbDir $AbDir
            Write-Host ""
            Write-Ok "全套推荐修复已应用并生效！所有旧配置均已备份在 backups 目录。"
            Exit-WithCountdown 3
        }
        "2" {
            $setLow = Read-YesNo "是否同时将 Global 检测级别设为 Low（让游戏自动生效）？"
            New-ConfigBackup -RtssDir $RtssDir -AbDir $null -Tag "Blacklist" | Out-Null
            $state = Stop-AppsForEdit -RtssDir $RtssDir -AbDir $null
            Apply-FixBlacklist -RtssDir $RtssDir -SetGlobalLow $setLow
            Restart-AppsIfNeeded -State $state -RtssDir $RtssDir -AbDir $null
            Exit-WithCountdown 3
        }
        "3" {
            $useNeutral = Read-YesNo "是否同时将 OSD 基础颜色改为低饱和中灰白 #C0C0C0？"
            New-ConfigBackup -RtssDir $RtssDir -AbDir $null -Tag "HDR" | Out-Null
            $state = Stop-AppsForEdit -RtssDir $RtssDir -AbDir $null
            Apply-FixHdrGlobal -RtssDir $RtssDir -NeutralColor $useNeutral
            Restart-AppsIfNeeded -State $state -RtssDir $RtssDir -AbDir $null
            Exit-WithCountdown 3
        }
        "4" {
            Apply-FixSingleGameHdr -RtssDir $RtssDir
            Exit-WithCountdown 3
        }
        "5" {
            New-ConfigBackup -RtssDir $null -AbDir $AbDir -Tag "GpuPowerStutter" | Out-Null
            $state = Stop-AppsForEdit -RtssDir $null -AbDir $AbDir
            Apply-FixGpuPowerStutter -AbDir $AbDir
            Restart-AppsIfNeeded -State $state -RtssDir $null -AbDir $AbDir
            Exit-WithCountdown 3
        }
        "6" {
            New-ConfigBackup -RtssDir $RtssDir -AbDir $AbDir -Tag "HookCompat" | Out-Null
            $state = Stop-AppsForEdit -RtssDir $RtssDir -AbDir $AbDir
            Apply-FixHookCompat -RtssDir $RtssDir -AbDir $AbDir
            Restart-AppsIfNeeded -State $state -RtssDir $RtssDir -AbDir $AbDir
            Exit-WithCountdown 3
        }
        "7" {
            New-ConfigBackup -RtssDir $RtssDir -AbDir $AbDir -Tag "FullCHN" | Out-Null
            $state = Stop-AppsForEdit -RtssDir $RtssDir -AbDir $AbDir
            Apply-FixRtssChinese -RtssDir $RtssDir
            Apply-FixAbChinese -AbDir $AbDir
            Restart-AppsIfNeeded -State $state -RtssDir $RtssDir -AbDir $AbDir
            Exit-WithCountdown 3
        }
        "8" {
            if (Test-Path $UpdaterScript) {
                & powershell -NoProfile -ExecutionPolicy Bypass -File $UpdaterScript -NoElevate -NoPause
                Exit-WithCountdown 3
            } else {
                Write-Err "未找到 official_updater.ps1"
            }
        }
        "9" {
            Restore-FromBackup
            Exit-WithCountdown 3
        }
        "10" {
            Run-HealthCheck -RtssDir $RtssDir -AbDir $AbDir
            if (-not (Read-YesNo "是否返回主菜单继续操作？（选 n 自动退出）")) {
                Exit-WithCountdown 2
            }
        }
        "11" {
            if (Test-Path $PackUpdaterScript) {
                & powershell -NoProfile -ExecutionPolicy Bypass -File $PackUpdaterScript -NoPause
                Exit-WithCountdown 2
            } else {
                Write-Err "未找到 update_pack.ps1"
            }
        }
        "0" {
            Write-Host "已退出。" -ForegroundColor Gray
            break
        }
        default {
            Write-Warn "无效输入，请输入 0-11。"
        }
    }
    if ($choice -eq "0") { break }
}
