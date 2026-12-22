# AGENTS.md — RTSS-Afterburner-FixPack

本文件供接入本仓库的 AI 编程助手（Antigravity、Codex、Cursor、GitHub Copilot、Claude Code 等）快速对齐项目目标、目录结构、技术红线与校验流程。

## 1. 项目定位与安全红线

本项目是面向 Windows 10/11 用户的 **MSI Afterburner + RivaTuner Statistics Server (RTSS)** 配置级排坑修复、急救与官方规范简体中文汉化工具包。

**不可违反的红线：**
1. **绝不修改任何官方二进制文件**：不得篡改、打补丁或替换 `RTSS.exe`、`MSIAfterburner.exe`、`RTSSHooks*.dll` 等带官方数字签名的程序，避免触发反作弊（EAC / Vanguard / VAC）或杀毒拦截。
2. **修改前必须全量备份、支持一键还原**：所有写入 `RTSS\Profiles`、`RTSS\Localization`、`RTSS\Skins` 或 `MSI Afterburner\Profiles` 的操作，均需通过 `New-ConfigBackup` 留存备份并在 `Restore-FromBackup` 中可完整回滚。
3. **修改配置前必须先退出目标进程**：修改 `Profiles` 前必须先关闭 `MSIAfterburner` 再关闭 `RTSS` / `RTSSHooksLoader64`（顺序不能反，否则 Afterburner 会自动拉起 RTSS），改完再按原运行状态重启，否则运行中的程序退出时会用内存旧配置覆盖磁盘修改。
4. **严禁提交个人隐私/本机备份**：`backups/`、`dist/`、`*.zip` 已被 `.gitignore` 忽略，不得提交任何本机硬件 PCI ID（`VEN_*`）、个人配置或用户名路径。

## 2. 仓库结构

```text
├── VERSION                      # 工具包当前语义化版本号（如 v1.4.0，供自动升级与打包脚本读取）
├── 一键修复.bat                  # 纯 ASCII 启动器 -> scripts/fix_toolkit.ps1
├── 检查官方更新.bat               # 纯 ASCII 启动器 -> scripts/official_updater.ps1
├── 更新本工具包.bat               # 纯 ASCII 启动器 -> scripts/update_pack.ps1
├── 紧急解锁与拉回窗口.bat          # 纯 ASCII 启动器 -> scripts/emergency_unlock.ps1
├── blacklist.txt                # RTSS 防误注入桌面软件屏蔽名单（一行一个 .exe，# 注释）
├── scripts/
│   ├── fix_toolkit.ps1          # 主交互工具（黑名单/HDR/GPU功耗微卡顿/Detours/汉化/备份还原/体检/启动版本提示）
│   ├── official_updater.ps1     # 微软 Winget 官方源检测与安全升级（自动保留黑名单与汉化皮肤）
│   ├── update_pack.ps1          # 本工具包自动升级脚本（查 GitHub Releases API + 302 兜底，保留 backups/ 与自定义黑名单）
│   ├── emergency_unlock.ps1     # Wait Chain 扫描 Access_Hook 死锁解锁 + 拉回 (-32000,-32000) 屏幕外窗口
│   └── build_release.ps1        # 打包纯净 Release ZIP（自动读取 VERSION，排除 backups/、.git/ 与打包脚本自身）
├── localization/
│   ├── AB_CHN/                  # MSI Afterburner 4.6.7 补全简体中文语言包（892 条 0 遗漏，#src CP1252 / #dst GBK）
│   ├── CHN/                     # RTSS 官方原生简体中文语言包（GBK / Codepage 936）
│   └── default_chn.usf          # RTSS 官方 SDK 编译的锐利全中文主界面皮肤
├── assets/                      # README 展示图与实锤证据图
├── README.md                    # 面向玩家的大白话使用说明与实锤展示
├── AGENTS.md                    # 本文件（AI 协作规范）
└── llms.txt                     # 在线 AI 快速索引
```

## 3. 关键编码与 Windows 兼容性铁律（极易踩坑）

改任何脚本或汉化文件时必须遵守，否则在中文 Windows 10/11 上会直接报错或乱码：

1. **`.bat` 文件必须 100% 纯 ASCII + CRLF（`\r\n`）**：
   - 不要在 `.bat` 里写任何中文字符（包括注释）。Windows `cmd.exe` 在 `chcp 65001` 下解析含多字节 UTF-8 或 LF 换行的 `.bat` 时会出现文件指针偏移错乱，把命令截断报错。
   - 所有中文提示与 UAC 管理员自提权逻辑统一放在 `.ps1` 内完成。
2. **`.ps1` 文件必须 UTF-8 with BOM（`EF BB BF`）+ CRLF，且兼容 Windows PowerShell 5.1**：
   - 无 BOM 的 UTF-8 会被 Windows PowerShell 5.1 按 GBK 解析导致中文报错。
   - 禁止在双引号字符串内使用中文弯引号 `“` `”`（PS 5.1 会误判为字符串结束符），请改用 `「」`。
   - `Add-Type` 内联 C# 必须遵守 **C# 5 语法**（用 `string.Format(...)`，禁止 `$""` 插值和 `?.` 运算符）。
3. **`localization/CHN/**` 与 `localization/AB_CHN/**` 必须为 GBK（Codepage 936，无 BOM）**：
   - RTSS / Afterburner 原生 `CLocalizationManager` 按 `Description` 中的 `Codepage = 936` 读取 `#src / #dst / #end`。
   - `#src` 必须与原版英文逐字节一致（包含上游原有拼写如 `Enable framerate limter`、`Overclocking is disabled due to debug mod`，以及温度符号 `°` 在 `#src` 中为单字节 `0xB0`），不可擅自“纠正” `#src`。
4. **交互规范**：
   - 所有是非确认必须统一使用 `Read-YesNo`（严格要求输入 `y` 或 `n`，不混用空回车默认是/否）。
   - 执行完实际操作后统一调用倒计时自动退出，避免卡在无效菜单。
5. **中文主界面皮肤 `default_chn.usf`**：
   - 通过 RTSS 官方 SDK 公开命令反编译/编译：`RTSS.exe -ds default,jsRfsgTd` / `RTSS.exe -cs -c default_chn`。
   - 重绘文字时使用 Win32 GDI `CreateFontW`（`ANTIALIASED_QUALITY = 4`）+ `Microsoft YaHei UI` 整数像素字号，避免 GDI+ 忽略 TrueType Hinting 导致文字发糊。

## 4. 常见改动与提交前必跑校验

### 常见贡献场景
- **补充 RTSS 冲突软件黑名单**：直接往 `blacklist.txt` 对应分组追加 `AppName.exe` 即可。
- **适配 RTSS 新版本汉化词条**：对比新版 RTSS `Localization\RUS\Translation\` 新增的 `#src`，以 GBK 编码补充到 `localization\CHN\Translation\`。
- **修改脚本逻辑**：改完必须跑下方校验脚本确认 BOM、PowerShell 5.1 AST 语法和 `.bat` 纯 ASCII。

### 提交前自检命令（PowerShell）

```powershell
# 1. 校验所有 .bat 为纯 ASCII + CRLF
Get-ChildItem *.bat | ForEach-Object {
    $b = [System.IO.File]::ReadAllBytes($_.FullName)
    if ($b | Where-Object { $_ -gt 127 }) { throw "Non-ASCII byte in $($_.Name)" }
}

# 2. 校验所有 .ps1 为 UTF-8 BOM 且通过 PS 5.1 AST 语法解析
Get-ChildItem scripts\*.ps1 | ForEach-Object {
    $b = [System.IO.File]::ReadAllBytes($_.FullName)
    if ($b[0] -ne 239 -or $b[1] -ne 187 -or $b[2] -ne 191) { throw "Missing UTF-8 BOM: $($_.Name)" }
    $t = $null; $e = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref]$t, [ref]$e)
    if ($e.Count -gt 0) { throw "AST error in $($_.Name): $($e[0].Message)" }
}

# 3. 只读冒烟测试（不提权、不改文件）
"10`nn`n" | cmd.exe /c "`".\一键修复.bat`" -NoElevate"
```

### 打包 Release

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\build_release.ps1 -Version "v1.2.x"
```
产物位于 `dist\RTSS-Afterburner-FixPack-v1.2.x.zip`（自动排除 `backups/`、`.git/` 与打包脚本本身）。
