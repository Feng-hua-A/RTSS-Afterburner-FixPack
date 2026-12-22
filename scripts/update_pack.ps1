#Requires -Version 5.1
param(
    [switch]$CheckOnly,
    [switch]$AutoYes,
    [switch]$NoPause,
    [switch]$Force
)

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8
$Host.UI.RawUI.WindowTitle = "RTSS-Afterburner-FixPack 自动检查与升级（GitHub 同步）"
$ErrorActionPreference = "Stop"

# Windows PowerShell 5.1 默认可能只开 TLS 1.0，必须显式启用 TLS 1.2 访问 GitHub
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
} catch {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
}

$RepoOwner   = "Feng-hua-A"
$RepoName    = "RTSS-Afterburner-FixPack"
$ApiLatest   = "https://api.github.com/repos/$RepoOwner/$RepoName/releases/latest"
$WebLatest   = "https://github.com/$RepoOwner/$RepoName/releases/latest"
$ReleasesUrl = "https://github.com/$RepoOwner/$RepoName/releases"

$ScriptDir   = Split-Path -Parent $MyInvocation.MyCommand.Path
$PackRoot    = Split-Path -Parent $ScriptDir
$VersionFile = Join-Path $PackRoot "VERSION"
$CacheFile   = Join-Path $env:TEMP "rtss_fixpack_update_cache.json"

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

function Exit-WithCountdown([int]$Seconds = 3, [int]$Code = 0) {
    if (-not $NoPause) {
        Write-Host ""
        for ($i = $Seconds; $i -ge 1; $i--) {
            Write-Host ("`r  窗口将在 {0} 秒后自动关闭..." -f $i) -NoNewline -ForegroundColor Gray
            Start-Sleep -Seconds 1
        }
        Write-Host ""
    }
    exit $Code
}

function Get-LocalVersion {
    if (Test-Path $VersionFile) {
        $v = (Get-Content $VersionFile -Encoding UTF8 -ErrorAction SilentlyContinue | Select-Object -First 1)
        if ($v) { return $v.Trim() }
    }
    return "v0.0.0"
}

function Parse-SemVer([string]$Tag) {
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

function Compare-SemVer([string]$LocalTag, [string]$RemoteTag) {
    $lv = Parse-SemVer $LocalTag
    $rv = Parse-SemVer $RemoteTag
    return $lv.CompareTo($rv)
}

function Test-DirWritable([string]$DirPath) {
    try {
        $probe = Join-Path $DirPath (".write_test_" + [Guid]::NewGuid().ToString("N"))
        [System.IO.File]::WriteAllText($probe, "ok")
        Remove-Item $probe -Force -ErrorAction SilentlyContinue
        return $true
    } catch {
        return $false
    }
}

function Save-UpdateCache([string]$LatestTag, [string]$HtmlUrl) {
    try {
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        $obj = @{
            CheckedAt = (Get-Date).ToString("o")
            LatestTag = $LatestTag
            HtmlUrl   = $HtmlUrl
        }
        [System.IO.File]::WriteAllText($CacheFile, ($obj | ConvertTo-Json -Compress), $utf8NoBom)
    } catch {}
}

function Get-LatestReleaseInfo {
    $headers = @{
        "User-Agent" = "RTSS-Afterburner-FixPack-Updater"
        "Accept"     = "application/vnd.github+json"
    }

    # 1. 首选：GitHub 官方 Releases API（无需 Token，可拿完整更新说明与准确附件直链）
    try {
        $rel = Invoke-RestMethod -Uri $ApiLatest -Headers $headers -TimeoutSec 10 -ErrorAction Stop
        if ($rel -and $rel.tag_name) {
            $zipAsset = $null
            if ($rel.assets) {
                $zipAsset = $rel.assets | Where-Object { $_.name -match '^RTSS-Afterburner-FixPack.*\.zip$' } | Select-Object -First 1
                if (-not $zipAsset) {
                    $zipAsset = $rel.assets | Where-Object { $_.name -match '\.zip$' } | Select-Object -First 1
                }
            }
            $dlUrl = if ($zipAsset) {
                $zipAsset.browser_download_url
            } else {
                "https://github.com/$RepoOwner/$RepoName/releases/download/$($rel.tag_name)/RTSS-Afterburner-FixPack-$($rel.tag_name).zip"
            }
            $sizeBytes = if ($zipAsset -and $zipAsset.size) { [int64]$zipAsset.size } else { 0 }
            return @{
                Source      = "GitHub API"
                Tag         = [string]$rel.tag_name
                Name        = [string]$rel.name
                PublishedAt = [string]$rel.published_at
                Body        = [string]$rel.body
                HtmlUrl     = [string]$rel.html_url
                DownloadUrl = [string]$dlUrl
                AssetSize   = $sizeBytes
            }
        }
    } catch {
        Write-Info ("GitHub API 查询未成功（可能受限流或网络波动），正在尝试网页跳转方式... ({0})" -f $_.Exception.Message)
    }

    # 2. 备用：跟踪 /releases/latest 的 302 跳转（不消耗 API 额度）
    try {
        $req = [System.Net.HttpWebRequest]::Create($WebLatest)
        $req.Method = "HEAD"
        $req.AllowAutoRedirect = $true
        $req.Timeout = 10000
        $req.UserAgent = "RTSS-Afterburner-FixPack-Updater"
        $resp = $req.GetResponse()
        $finalUrl = $resp.ResponseUri.AbsoluteUri
        $resp.Close()

        if ($finalUrl -match '/releases/tag/([^/?#]+)') {
            $tag = $Matches[1]
            return @{
                Source      = "GitHub Releases 跳转"
                Tag         = $tag
                Name        = $tag
                PublishedAt = ""
                Body        = ""
                HtmlUrl     = $finalUrl
                DownloadUrl = "https://github.com/$RepoOwner/$RepoName/releases/download/$tag/RTSS-Afterburner-FixPack-$tag.zip"
                AssetSize   = 0
            }
        }
    } catch {
        throw ("无法连接到 GitHub 检查更新：{0}" -f $_.Exception.Message)
    }

    throw "未能从 GitHub 解析到最新版本号。"
}

function Merge-BlacklistFile([string]$OldFile, [string]$NewFile, [string]$DestFile) {
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    if (-not (Test-Path $OldFile)) {
        Copy-Item -Path $NewFile -Destination $DestFile -Force
        return 0
    }

    $newRaw   = [System.IO.File]::ReadAllText($NewFile, $utf8NoBom)
    $newLines = $newRaw -split "`r?`n"
    $newSet   = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($l in $newLines) {
        $t = $l.Trim()
        if ($t -ne "" -and -not $t.StartsWith("#")) {
            [void]$newSet.Add($t)
        }
    }

    $oldRaw   = [System.IO.File]::ReadAllText($OldFile, $utf8NoBom)
    $oldLines = $oldRaw -split "`r?`n"
    $custom   = New-Object System.Collections.Generic.List[string]
    $seenCustom = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($l in $oldLines) {
        $t = $l.Trim()
        if ($t -ne "" -and -not $t.StartsWith("#")) {
            if (-not $newSet.Contains($t) -and $seenCustom.Add($t)) {
                $custom.Add($t)
            }
        }
    }

    if ($custom.Count -eq 0) {
        [System.IO.File]::WriteAllText($DestFile, ($newRaw.TrimEnd("`r", "`n") + "`r`n"), $utf8NoBom)
        return 0
    }

    $merged = $newRaw.TrimEnd("`r", "`n") + "`r`n`r`n# ===== 用户自定义保留项（升级自动合并） =====`r`n" + ($custom -join "`r`n") + "`r`n"
    [System.IO.File]::WriteAllText($DestFile, $merged, $utf8NoBom)
    return $custom.Count
}

function Invoke-PackUpgrade([hashtable]$ReleaseInfo) {
    # 若目录受权限保护（如放在 Program Files 下），自动提权后再升级
    if (-not (Test-DirWritable $PackRoot)) {
        Write-Warn "当前工具包目录需要管理员权限才能写入，正在请求提权..."
        $argList = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$PSCommandPath`"")
        if ($AutoYes) { $argList += "-AutoYes" }
        if ($NoPause) { $argList += "-NoPause" }
        if ($Force)   { $argList += "-Force" }
        Start-Process -FilePath "powershell.exe" -Verb RunAs -ArgumentList $argList
        exit 0
    }

    $tempRoot = Join-Path $env:TEMP ("RTSSFixPack_Upd_" + (Get-Date -Format "yyyyMMdd_HHmmss") + "_" + (Get-Random -Minimum 1000 -Maximum 9999))
    $zipFile  = Join-Path $tempRoot "update.zip"
    $extDir   = Join-Path $tempRoot "extracted"
    New-Item -ItemType Directory -Path $extDir -Force | Out-Null

    try {
        $sizeHint = if ($ReleaseInfo.AssetSize -gt 0) {
            " ({0:N1} KB)" -f ($ReleaseInfo.AssetSize / 1KB)
        } else { "" }
        Write-Info ("正在下载 {0}{1} ..." -f $ReleaseInfo.DownloadUrl, $sizeHint)

        $prevProgress = $ProgressPreference
        $ProgressPreference = 'SilentlyContinue'
        try {
            Invoke-WebRequest -Uri $ReleaseInfo.DownloadUrl -OutFile $zipFile -UseBasicParsing -Headers @{ "User-Agent" = "RTSS-Afterburner-FixPack-Updater" } -TimeoutSec 60 -ErrorAction Stop
        } finally {
            $ProgressPreference = $prevProgress
        }

        if (-not (Test-Path $zipFile) -or ((Get-Item $zipFile).Length -lt 10240)) {
            throw "下载的压缩包不完整或体积异常，已中止升级（未修改任何本地文件）。"
        }
        Write-Ok ("下载完成：{0:N1} KB" -f ((Get-Item $zipFile).Length / 1KB))

        Write-Info "正在解压并校验文件完整性..."
        Expand-Archive -Path $zipFile -DestinationPath $extDir -Force

        # 兼容压缩包内带顶层文件夹或平铺两种结构
        $payloadRoot = $extDir
        $nested = Join-Path $extDir "RTSS-Afterburner-FixPack"
        if (Test-Path (Join-Path $nested "scripts\fix_toolkit.ps1")) {
            $payloadRoot = $nested
        } else {
            $subDirs = Get-ChildItem $extDir -Directory
            if ($subDirs.Count -eq 1 -and (Test-Path (Join-Path $subDirs[0].FullName "scripts\fix_toolkit.ps1"))) {
                $payloadRoot = $subDirs[0].FullName
            }
        }

        $required = @(
            "scripts\fix_toolkit.ps1",
            "localization\CHN\Description",
            "localization\AB_CHN\Translation"
        )
        foreach ($relPath in $required) {
            if (-not (Test-Path (Join-Path $payloadRoot $relPath))) {
                throw "压缩包结构校验失败（缺少 $relPath），已中止升级。"
            }
        }
        Write-Ok "完整性校验通过，开始同步文件（自动保留 backups 备份目录与你的自定义黑名单）..."

        # 1. 智能合并 blacklist.txt（保留用户自己加的软件）
        $oldBl = Join-Path $PackRoot "blacklist.txt"
        $newBl = Join-Path $payloadRoot "blacklist.txt"
        $customKept = 0
        if (Test-Path $newBl) {
            $customKept = Merge-BlacklistFile -OldFile $oldBl -NewFile $newBl -DestFile $oldBl
        }

        # 2. 替换 localization 目录（先清旧再拷新，避免残留废弃词条文件）
        $srcLoc = Join-Path $payloadRoot "localization"
        $dstLoc = Join-Path $PackRoot "localization"
        if (Test-Path $srcLoc) {
            if (Test-Path $dstLoc) { Remove-Item $dstLoc -Recurse -Force }
            Copy-Item -Path $srcLoc -Destination $dstLoc -Recurse -Force
        }

        # 3. 覆盖同步脚本、资源与根目录文档/启动器（不动 backups/、.git/、dist/）
        foreach ($dirName in @("scripts", "assets")) {
            $srcD = Join-Path $payloadRoot $dirName
            $dstD = Join-Path $PackRoot $dirName
            if (Test-Path $srcD) {
                if (-not (Test-Path $dstD)) { New-Item -ItemType Directory -Path $dstD -Force | Out-Null }
                Get-ChildItem $srcD -Force | ForEach-Object {
                    Copy-Item -Path $_.FullName -Destination (Join-Path $dstD $_.Name) -Recurse -Force
                }
            }
        }

        Get-ChildItem $payloadRoot -File | ForEach-Object {
            if ($_.Name -ieq "blacklist.txt") { return }
            Copy-Item -Path $_.FullName -Destination (Join-Path $PackRoot $_.Name) -Force
        }

        # 如果远端包里没带 VERSION 文件（例如更老的发行包），手动写入版本号
        if (-not (Test-Path (Join-Path $payloadRoot "VERSION"))) {
            $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
            [System.IO.File]::WriteAllText($VersionFile, ($ReleaseInfo.Tag + "`r`n"), $utf8NoBom)
        }

        Write-Ok ("工具包已成功升级到 {0}！" -f $ReleaseInfo.Tag)
        if ($customKept -gt 0) {
            Write-Ok ("已在 blacklist.txt 中自动保留你自定义的 {0} 条屏蔽软件。" -f $customKept)
        }
    } finally {
        if (Test-Path $tempRoot) {
            Remove-Item $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

# ==================== 主逻辑 ====================

$localVer = Get-LocalVersion
Write-Title "RTSS-Afterburner-FixPack 自动检查与升级"
Write-Host ("  当前本机版本 : {0}" -f $localVer) -ForegroundColor White
Write-Info ("正在连接 GitHub 仓库检查最新版 ({0}/{1})..." -f $RepoOwner, $RepoName)

try {
    $rel = Get-LatestReleaseInfo
} catch {
    Write-Err $_.Exception.Message
    Write-Host ""
    Write-Warn "提示：如果你在国内未开代理，GitHub 连接可能超时。"
    Write-Info "你也可以直接用浏览器打开 Releases 页面手动下载最新版："
    Write-Host "       $ReleasesUrl" -ForegroundColor Cyan
    if (-not $CheckOnly -and -not $AutoYes) {
        if (Read-YesNo "是否在浏览器中打开 GitHub Releases 页面？") {
            Start-Process $ReleasesUrl
        }
    }
    Exit-WithCountdown 4 1
}

Save-UpdateCache -LatestTag $rel.Tag -HtmlUrl $rel.HtmlUrl

Write-Host ("  GitHub 最新版: {0}  （来源：{1}）" -f $rel.Tag, $rel.Source) -ForegroundColor Green
if ($rel.PublishedAt) {
    try {
        $dt = [DateTime]::Parse($rel.PublishedAt).ToLocalTime().ToString("yyyy-MM-dd HH:mm")
        Write-Info ("发布时间     : {0}" -f $dt)
    } catch {}
}

$cmp = Compare-SemVer -LocalTag $localVer -RemoteTag $rel.Tag

if ($rel.Body) {
    Write-Host ""
    Write-Host "  --- 更新说明 ---" -ForegroundColor Cyan
    $bodyLines = ($rel.Body -split "`r?`n") | Where-Object { $_.Trim() -ne "" } | Select-Object -First 12
    foreach ($bl in $bodyLines) {
        Write-Host ("  " + $bl) -ForegroundColor Gray
    }
    Write-Host "  ----------------" -ForegroundColor Cyan
}

if ($CheckOnly) {
    Write-Host ""
    if ($cmp -lt 0) {
        Write-Warn ("发现新版本：{0} -> {1}！运行「更新本工具包.bat」即可自动升级。" -f $localVer, $rel.Tag)
    } elseif ($cmp -eq 0) {
        Write-Ok "当前已是最新版本。"
    } else {
        Write-Info ("当前本地版本（{0}）高于 GitHub 正式版（{1}）。" -f $localVer, $rel.Tag)
    }
    exit 0
}

Write-Host ""
$shouldUpdate = $false
if ($cmp -lt 0) {
    Write-Ok ("发现新版本：{0} -> {1}" -f $localVer, $rel.Tag)
    if ($AutoYes) {
        $shouldUpdate = $true
    } else {
        $shouldUpdate = Read-YesNo ("是否立即从 GitHub 下载并同步升级到 {0}？" -f $rel.Tag)
    }
} elseif ($cmp -eq 0) {
    Write-Ok ("当前已是最新版本（{0}），无需升级。" -f $localVer)
    if ($Force) {
        $shouldUpdate = $true
    } elseif (-not $AutoYes) {
        $shouldUpdate = Read-YesNo "是否仍要强制从 GitHub 重新同步覆盖一次？"
    }
} else {
    Write-Info ("当前本地版本（{0}）高于 GitHub 最新 Release（{1}），可能是本地开发版。" -f $localVer, $rel.Tag)
    if ($Force) {
        $shouldUpdate = $true
    } elseif (-not $AutoYes) {
        $shouldUpdate = Read-YesNo ("是否仍要回退同步到 GitHub 发行版 {0}？" -f $rel.Tag)
    }
}

if (-not $shouldUpdate) {
    Write-Info "已取消升级。"
    Exit-WithCountdown 2 0
}

# 如果目录本身是 git clone 出来的仓库，提醒一次避免误覆盖未提交开发内容
if ((Test-Path (Join-Path $PackRoot ".git")) -and -not $AutoYes) {
    Write-Warn "检测到当前目录包含 .git（Git 仓库）。开发者可直接运行 git pull 同步。"
    if (-not (Read-YesNo "确定要继续用 GitHub Release 压缩包覆盖当前目录文件吗？")) {
        Write-Info "已取消。"
        Exit-WithCountdown 2 0
    }
}

try {
    Invoke-PackUpgrade -ReleaseInfo $rel
} catch {
    Write-Err ("升级失败：{0}" -f $_.Exception.Message)
    Write-Warn "本地原有文件未被破坏。你可以检查网络/代理后重试，或手动前往："
    Write-Host "       $($rel.HtmlUrl)" -ForegroundColor Cyan
    Exit-WithCountdown 5 1
}

if (-not $AutoYes) {
    Write-Host ""
    if (Read-YesNo "是否立即启动新版「一键修复.bat」，把新版汉化/屏蔽名单应用到本机软件？") {
        $launcher = Join-Path $PackRoot "一键修复.bat"
        if (Test-Path $launcher) {
            Start-Process -FilePath $launcher
            exit 0
        }
    }
}

Exit-WithCountdown 3 0
