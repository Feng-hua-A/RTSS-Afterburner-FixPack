# 微星小飞机 (MSI Afterburner) + RTSS 排坑修复 & 全中文汉化包

用微星小飞机 + RTSS 看帧数的人，多半都被下面这几个毛病折磨过：

1. **电脑用着用着，微信 / 飞书 / ChatGPT / 托盘图标突然全打不开了**，内存硬盘都没满，只能重启电脑；
2. **开 HDR 玩游戏，左上角帧数文字要么亮瞎眼、橙色爆成荧光红，要么发灰发暗**；
3. **显卡明明够用，开着小飞机打游戏却莫名隔一下抽一下、1% Low 掉帧**；
4. **点软件里的「检查更新」永远告诉你“已是最新”**，结果官网早就更新大半年了；
5. **RTSS 这么多年主界面还是全英文，连小飞机自带的中文设置菜单也缺了 600 多条翻译（半中半英）**，网上流传的老汉化补丁要么不翻 RTSS 主界面，要么缺 4.6.6/4.6.7 新选项。

这个工具包把上面几个坑从底层一个个扒出来做成了**纯明文脚本 + 官方规范配置文件**，双击就能一键修好。  
**不动任何官方 EXE/DLL**（不会破坏签名，不会触发反作弊），修改前**自动把原配置完整备份**，不满意随时一键还原。

---

## 怎么用（3 步完事）

1. 点右侧 **[Releases](../../releases)** 下载最新的 `RTSS-Afterburner-FixPack-v*.zip`，解压到任意目录。
2. 双击 **`一键修复.bat`**（会自动弹管理员权限，因为要改安装目录里的配置并重启 RTSS）。
3. 输入 **`1`** 回车，按提示选 `y` / `n`，等它自动备份、改完、重启小飞机和 RTSS，3 秒后自动关闭窗口。

---

## 每个坑到底怎么回事？（附实机排查证据）

### 坑 1：电脑突然各种软件打不开、后台托盘点不动

这不是系统坏了，是 **RTSS 的全局钩子 `RTSSHooks64.dll` 死锁了**。

RTSS 为了自动检测游戏，会把 `RTSSHooks64.dll` 挂到几乎所有窗口软件里，而且所有进程共用同一把全局互斥锁 `Access_Hook_xxxxxxxx`。RTSS 官方自己给 `chrome.exe`、`msedge.exe` 都写了屏蔽，**却漏掉了 `msedgewebview2.exe`**（以及飞书、微信、QQ、ChatGPT、代理工具、火绒托盘等）。只要任意一个 WebView2 子进程拿着锁卡住，全电脑软件就会跟着排队卡死。

![Windows 线程等待链与 RTSSHooks64.dll 死锁实锤](assets/proof-deadlock.png)

**本工具怎么修**：
- 把 `blacklist.txt` 里 40+ 个常见 WebView2 / 聊天 / AI / 代理 / 托盘软件批量写入 `RTSS\Profiles\*.cfg`（`EnableHooking=0`），以后不再被 RTSS 乱插钩子；
- 把全局 `Global` 设为安全的 `Low`（游戏照样自动出帧率，不用一个个加白名单）；
- **已经卡死怎么办？** 直接双击根目录的 **`紧急解锁与拉回窗口.bat`**——会自动揪出占着 `Access_Hook` 锁的进程干掉解锁，顺便把解锁后掉到屏幕外 `(-32000,-32000)` 导致“有图标没画面”的窗口拉回主屏。

---

### 坑 2：HDR 游戏里文字爆亮荧光红 / 发灰暗淡 & 1% Low 掉帧

- **HDR 偏色过曝**：翻 RTSS 自己的默认模板 `ProfileTemplates\Global` 第 211 行，出厂默认写了 **`HDR = 0`**，也就是完全不做色彩空间转换，直接把普通 SDR 橙字糊到 HDR 画面上——遇到 HDR10 游戏就爆成荧光红刺眼，遇到 scRGB / Auto HDR 就发灰暗淡。
- **1% Low 莫名微卡顿**：MSI Afterburner 的著名老毛病——配置里的 `+GPU1 power` 功耗监控只要开着（**哪怕你根本没勾选在屏幕上显示**），后台就会每 1 秒轮询一次显卡功耗，周期性打断渲染让 1% Low 掉帧。
- **DLSS 帧生成 / Smooth Motion 闪退**：开启微软 Detours API 挂钩（`UseDetours=1`，RTSS 7.3.8 Beta 起已正式改为默认）即可大幅减少叠加层冲突。

![HDR 默认参数与 GPU 功耗轮询配置修改对比](assets/proof-hdr-and-stutter.png)

**本工具怎么修**：
- 在 `RTSS\Profiles\Global` 的 D3D11 / D3D12 渲染器下写入 **`HDR=-1`**（半自动识别 scRGB / HDR10）；如果某款特定游戏还不准，运行 `一键修复.bat` 选 **`[4]`** 输入游戏 `.exe` 名，单独设 `HDR=2`（治爆亮荧光红）或 `HDR=1`（治发灰暗淡）；
- 自动把 Afterburner 里的 `+GPU* power` 轮询改成 `-` 关闭（温度、占用、频率、帧率显示全不受影响）；
- 自动开启 `UseDetours=1` 并保留 15 秒安全注入延迟。

---

### 坑 3：小飞机设置菜单半中半英 + RTSS 主界面全英文

- **MSI Afterburner 4.6.7 自带汉化严重滞后**：拿官方俄文主表（作者维护最全）和小飞机自带 `Localization\CHN` 逐条比对，发现自带中文一共缺了 **629 条翻译**（551 条完全缺失 + 78 条留空），包括常规/风扇固件曲线/OSD 布局/警报/帧率基准测试/1% Low 监控项、AIDA64/HWiNFO/PerfCounter/Ping/SMART 插件，以及 4.6.7 新加的 `12VHPWR` 与 `GPU Safeguard+` 供电保护。
- **RTSS 主界面全英文**：RTSS 主界面的英文文字是画死在皮肤位图 `default.usf` 里的，只放语言包只能翻设置页，主界面照样是英文。

**本工具怎么修**：
- **小飞机全量补齐 629 条缺失翻译**（对比官方主表 **0 遗漏**，全部按原版 GBK + 精确字节规范生成，不丢原有译文）；
- **RTSS 官方 SDK 皮肤重绘**：用 `RTSS.exe -cs` 基于原版 Metro 皮肤编译了**全简体中文主界面皮肤 `default_chn.usf`**（Win32 原生 GDI 像素网格对齐 `Microsoft YaHei UI`，拒绝发糊）+ 80 个官方规范 GBK 语言包文件（设置页、快捷键插件、OverlayEditor 310 条、编码器及 49 项主界面按钮悬停中文提示）。

<p align="center">
  <img src="assets/rtss-zh-preview.png" alt="RTSS 全中文锐利主界面皮肤实机效果" width="420">
</p>

> 不习惯的话，随时可以在 RTSS「设置 → 用户界面 → 皮肤」里切回英文原版。

---

### 坑 4：软件自带「检查更新」永远报最新 & 实机运行界面

小飞机和 RTSS 自带的更新检测接口长期滞后，经常本机还是 7.3.5，点检测却告诉你“已是最新”。

本工具附带 **`检查官方更新.bat`**（主菜单选 **`[8]`** 也能进）：不碰官方 EXE，直接走**微软官方 Winget 源**（`Guru3D.RTSS` / `Guru3D.Afterburner` / `Guru3D.Afterburner.Beta`）对比本机与官方最新版，一键升级前自动退软件防 DLL 占用，升完自动保留你的黑名单和中文皮肤。

![一键修复体检报告与 Winget 官方源更新实机运行界面](assets/proof-toolkit-cli.png)

---

## 目录里这几个文件分别是干嘛的？

| 文件 | 干嘛用 |
|---|---|
| `一键修复.bat` | 主菜单：全套修复 / 单项修复 / 单游戏 HDR 微调 / 装中文皮肤和语言包 / 查更新 / 还原备份 / 体检 |
| `检查官方更新.bat` | 单独查官方最新版，一键走 Winget 官方源安全升级或直达官网 |
| `紧急解锁与拉回窗口.bat` | 电脑已经卡死打不开软件、或窗口掉到屏幕外没画面时双击急救 |
| `blacklist.txt` | RTSS 屏蔽名单，一行一个 `.exe`，想屏蔽啥自己加进去再跑一遍 `[2]` 就行 |
| `localization/` | 小飞机 4.6.7 补全汉化包（892 条全覆盖）+ RTSS 简体中文语言包 + 锐利全中文主界面皮肤 `default_chn.usf` |

---

## 几个常见问题

- **会封号或报毒吗？**  
  不会。全是明文脚本，只改 RTSS/小飞机官方支持的 `.cfg` 配置、官方语言包和官方皮肤格式，**一个官方 EXE/DLL 都不动**。
- **改坏了想退回原样？**  
  每次改动前都会把原配置带时间戳备份在 `backups\` 里，双击 `一键修复.bat` 选 **`[9]`** 就能一键还原。
- **想手动去官网下安装包（防搜索引擎假冒钓鱼站）**：
  - MSI Afterburner 官网：https://www.msi.com/Landing/afterburner/graphics-cards
  - RTSS 官方下载（Guru3D）：https://www.guru3d.com/download/rtss-rivatuner-statistics-server-download/

## License

[MIT](LICENSE) — 遇到其他会被 RTSS 搞卡死的软件，欢迎直接提 Issue 或 PR 往 `blacklist.txt` 里加。
