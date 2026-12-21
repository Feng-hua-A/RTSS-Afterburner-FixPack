# MSI Afterburner + RTSS 一键排雷修复 & 全中文汉化包

[![Platform](https://img.shields.io/badge/Platform-Windows%2010%20%2F%2011-0078D6?logo=windows)](https://github.com)
[![RTSS](https://img.shields.io/badge/RTSS-7.3.5%20~%207.3.7%2B-0394FD)](https://www.guru3d.com/download/rtss-rivatuner-statistics-server-download/)
[![Afterburner](https://img.shields.io/badge/MSI%20Afterburner-4.6.6%20%2F%204.6.7%2B-E60012)](https://www.msi.com/Landing/afterburner/graphics-cards)
[![License](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

一套面向 Windows 10/11 玩家的 **MSI Afterburner（微星小飞机）+ RivaTuner Statistics Server (RTSS)** 一键排雷修复、急救与全简体中文汉化工具包。

> **安全原则**：全部采用 **官方规范配置文件 + 官方 SDK 皮肤/语言包机制**，**绝不修改任何 `RTSS.exe` / `MSIAfterburner.exe` / `.dll` 官方签名程序**（不破坏数字签名、不触发 EAC / Vanguard 等反作弊）；所有修改前**自动全量备份**，随时**一键还原**。

---

## 效果图（RTSS 真·全中文锐利主界面皮肤 `default_chn.usf`）

<p align="center">
  <img src="assets/rtss-zh-preview.png" alt="RTSS 简体中文主界面皮肤预览" width="420">
</p>

- 使用 RTSS 官方 SDK 编译器（`RTSS.exe -cs`）基于 Metro 默认皮肤重绘，采用 Win32 GDI 像素级网格对齐字体（`Microsoft YaHei UI`），在高分屏 / 125%~150% 缩放下依旧锐利清晰；
- 同时内置 80 个官方规范 GBK（CP936）语言包文件，覆盖 **设置页、托盘菜单、弹窗、HotkeyHandler 快捷键插件、OverlayEditor 叠加层编辑器（310 条）、NVENC/QSV/VCE 编码器** 及 **49 项主界面按钮中文悬停提示**。

---

## 解决了哪 7 大真实高频痛点？

| # | 常见症状 | 底层根因 | 本修复包的解决方案 |
|---|---|---|---|
| **1** | **电脑各种软件突然打不开、托盘点不动、全盘假死** | RTSS 全局注入 `RTSSHooks64.dll` 漏屏蔽 `msedgewebview2.exe` 及大量 Electron/办公软件；任一子进程持全局互斥锁 `Access_Hook_xxxxxxxx` 卡死就会拖垮全系统 GUI 软件。 | 自动将 `blacklist.txt` 内 40+ 个高频 WebView2 / 聊天 / AI / 代理 / 托盘程序写入 `RTSS\Profiles\*.cfg`（`EnableHooking=0`），并将 `Global` 设为安全的 `Low`（游戏仍自动识别）。 |
| **2** | **HDR 游戏里监控文字超亮荧光红，或暗淡发灰无色** | RTSS 出厂默认 `HDR=0`，不做色彩空间转换直接把 SDR 像素糊到 HDR 帧缓冲上。 | 全局开启 D3D11/D3D12 `HDR=-1`（半自动识别 scRGB / HDR10）；内置**单游戏 HDR 强制微调**（`HDR=2` 治荧光爆亮、`HDR=1` 治暗淡发灰），可选护眼中灰白配色 `#C0C0C0`。 |
| **3** | **开着小飞机玩游戏周期性微卡顿、1% Low 暴跌** | 著名 GPU 功耗轮询 Bug：勾选 **GPU Power / Power %** 监控后（即使没在 OSD 显示），后台定时轮询会周期性打断渲染引发 frametime 尖刺。 | 自动扫描 Afterburner 用户配置 `Profiles\MSIAfterburner.cfg`，一键关闭 `+GPU* power` / `+GPU* power percent` 轮询（不影响温度、占用、频率、帧率显示）。 |
| **4** | **DLSS 帧生成 / Smooth Motion / 叠加层冲突闪退** | 传统挂钩与新版帧生成/第三方叠加层冲突，或过早抢在反作弊前注入。 | 全局开启微软 Detours API 挂钩（`UseDetours=1`，RTSS 7.3.8 Beta 起已改为默认）并保持 `InjectionDelay=15000`。 |
| **5** | **RTSS 官方缺失简体中文界面** | 官方自带俄/德/法等语言，但无简体中文，且主界面皮肤为英文位图。 | 一键安装**全中文主界面皮肤 (`default_chn.usf`) + 官方规范简体中文语言包 (`Localization\CHN\`)**，随时可在设置里切回英文原版皮肤。 |
| **6** | **内置“检查更新”永远报最新，长期卡在旧版** | 内置更新器查静态缓存清单且默认不查 Beta，长期滞后。 | 附带 **`检查官方更新.bat`**：直连**微软官方 Winget 源**（`Guru3D.RTSS` / `Guru3D.Afterburner` / `Guru3D.Afterburner.Beta`）一键官方签名升级，且**自动保留屏蔽名单和汉化皮肤**。 |
| **7** | **已经发生死锁卡死，或解锁后窗口“有图标没画面”** | 进程被 `Access_Hook` 锁死，或窗口坐标卡在最小化隐藏坐标 `(-32000, -32000)`。 | 附带 **`紧急解锁与拉回窗口.bat`**：通过 Windows Wait Chain 精准定位持锁卡死进程一键解锁，并把掉到屏幕外的窗口自动拉回主屏中央。 |

---

## 快速使用（小白 3 步上手）

1. 前往本仓库右侧 **[Releases](../../releases)** 下载最新 `RTSS-Afterburner-FixPack-v*.zip` 并解压到任意文件夹。
2. 双击 **`一键修复.bat`**（会自动请求管理员权限，用于写入软件目录并安全重启 RTSS / Afterburner）。
3. 输入 **`1`** 回车执行**一键推荐全套修复**（统一 `y/n` 交互，完成后自动备份、重启生效并 3 秒倒计时退出）。

### 三个快捷入口说明
- **`一键修复.bat`**：主菜单（全套修复 / 分项修复 / 单游戏 HDR 微调 / RTSS 全中文汉化 / 官方更新 / 一键还原备份 / 系统体检）。
- **`检查官方更新.bat`**：对比本机与微软 Winget 官方源最新版，一键安全升级或浏览器直达官网。
- **`紧急解锁与拉回窗口.bat`**：遇到软件打不开或窗口掉到屏幕外没画面时双击急救。

### 自定义屏蔽名单
编辑根目录下的 `blacklist.txt`（每行一个 `.exe` 名称，支持 `#` 注释），保存后重新运行 `一键修复.bat` 选 **`2`** 即可同步写入 RTSS 屏蔽配置。

---

## 常见问题（FAQ）

<details>
<summary><b>1. 会不会被反作弊（EAC / Vanguard / VAC）误封或被杀毒报毒？</b></summary>

不会。本工具全部是纯明文 PowerShell / BAT 脚本，仅写入 RTSS/Afterburner 官方支持的 `.cfg` 配置文件、官方 `Localization\CHN` 语言包以及官方 SDK 编译的 `.usf` 皮肤文件，**不修改、不注入、不替换任何官方 EXE/DLL**。

</details>

<details>
<summary><b>2. 改完之后想恢复原样怎么办？</b></summary>

每次修改前都会把原来的 `Profiles` 与汉化状态完整带时间戳备份在 `backups\` 目录中。双击 `一键修复.bat` → 选 **`[9] 一键还原历史备份`** 即可秒还原。

</details>

<details>
<summary><b>3. 某些 HDR 游戏开启全局 HDR=-1 后依然偏色或过亮？</b></summary>

双击 `一键修复.bat` → 选 **`[4] 单个游戏 HDR 强制微调`**，输入该游戏主程序名（如 `Cyberpunk2077.exe`）：
- 依然**超亮/荧光红** → 选 **`HDR=2`**（强制 HDR10 转换）
- 依然**暗淡/发灰** → 选 **`HDR=1`**（强制 scRGB 转换）

</details>

---

## 官方唯一安全下载源（谨防搜索广告假冒钓鱼站）

- **MSI Afterburner 官网**：https://www.msi.com/Landing/afterburner/graphics-cards
- **RTSS 官方独立版（Guru3D）**：https://www.guru3d.com/download/rtss-rivatuner-statistics-server-download/
- **MSI Afterburner Beta（Guru3D）**：https://www.guru3d.com/download/msi-afterburner-beta-download/

## License

[MIT License](LICENSE) — 欢迎 Fork、PR 补充 `blacklist.txt` 常见冲突软件名单或提出改进建议。
