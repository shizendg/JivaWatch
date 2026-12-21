# 机娃监控 · JivaWatch

[English](README.en.md) · 简体中文

在菜单栏或系统托盘里实时查看电脑的 CPU、内存、磁盘和上下行网速。Mac 版和支持温度阈值的 Linux 设备还可查看系统热状态。Windows 版提供免安装的绿色 ZIP，Linux 版提供 amd64 DEB 安装包。

![机娃监控主窗口](assets/screenshots/mac-main.png)

## 功能

- **菜单栏读数**：五项指标可逐项显示，上行放数值、下行放标签，网速分上传和下载。
- **详情与趋势**：点击菜单栏查看全部读数和最近 60 秒的网速曲线，橙色为上传，绿色为下载。
- **告警配色**：CPU、内存、磁盘和热状态可分别设置阈值与颜色，超过阈值时菜单栏读数变色。
- **后台运行**：关闭主窗口后继续采样；可设为登录时自动启动，启动后不弹出窗口。
- **断网与睡眠**：断网或切换网卡时网速显示「—」，恢复后自动接上；睡眠期间暂停采样，曲线如实留白。
- **外观与语言**：浅色、深色、跟随系统三种外观；支持简体中文、繁體中文、English、日本語、한국어、Español、Português (Brasil)、Français、Deutsch。

![告警设置](assets/screenshots/mac-alerts.png)

## 平台与进度

| 平台 | 状态 |
|---|---|
| macOS 13 及以上 | [v0.1.1](https://github.com/shizendg/JivaWatch/releases/tag/v0.1.1) 已发布，Mac App Store 上架准备中 |
| Windows 10（1809 及以上）/ 11，x64 | [v0.1.0 绿色版](https://github.com/shizendg/JivaWatch/releases/tag/v0.1.0)，无需安装 |
| Linux amd64 | [v0.1.0 DEB](https://github.com/shizendg/JivaWatch/releases/tag/v0.1.0)，已在 Ubuntu 26.04.1 LTS 上验证 |

## 下载

各平台的最新版本可能不同。下表直达对应版本的 **Assets**。如需其他版本，请在 [Releases](https://github.com/shizendg/JivaWatch/releases) 中按版本号查找，同一版本的各平台文件都在同一页。

| 平台 | 下载文件 | 安装 |
|---|---|---|
| macOS 13 及以上 | [v0.1.1 ZIP](https://github.com/shizendg/JivaWatch/releases/download/v0.1.1/JivaWatch-0.1.1-macOS.zip) · [SHA-256](https://github.com/shizendg/JivaWatch/releases/download/v0.1.1/JivaWatch-0.1.1-macOS.zip.sha256) | 解压后把 `JivaWatch.app` 拖进「应用程序」。已用 Developer ID 签名并经苹果公证，可以直接打开 |
| Windows x64 | [v0.1.0 绿色 ZIP](https://github.com/shizendg/JivaWatch/releases/download/v0.1.0/JivaWatch-0.1.0-windows-x64-portable.zip) · [SHA-256](https://github.com/shizendg/JivaWatch/releases/download/v0.1.0/JivaWatch-0.1.0-windows-x64-portable.zip.sha256) | 完整解压后运行 `JivaWatch.exe`。需要 Microsoft Edge WebView2 运行时。程序未签名，首次启动可能出现 SmartScreen 提示 |
| Linux amd64 | [v0.1.0 DEB](https://github.com/shizendg/JivaWatch/releases/download/v0.1.0/JivaWatch_0.1.0_amd64.deb) · [SHA-256](https://github.com/shizendg/JivaWatch/releases/download/v0.1.0/JivaWatch_0.1.0_amd64.deb.sha256) | 在下载目录核对 SHA-256 后运行 `sudo apt install ./JivaWatch_0.1.0_amd64.deb` |

Windows 11 可能把图标放进折叠区。要让读数常驻任务栏，请在「设置 → 个性化 → 任务栏 → 其他系统托盘图标」中打开 JivaWatch。[Windows 托盘与读数说明](desktop/README.md#windows-托盘与读数)

GNOME 桌面需要启用 AppIndicator 扩展。点击顶栏图标，在菜单中选择「打开」查看详情。[Linux 窗口与托盘说明](desktop/README.md#linux-窗口与托盘)

Mac 下载版不含「支持」打赏页，其余功能与 Mac App Store 版相同。

## 隐私

- 所有读数都在本机采样，不上传、不统计、不收集任何数据。
- Mac 版运行在 App Sandbox 中，没有申请网络访问权限。
- 显示偏好保存在本机；网速趋势只存在内存里，退出应用即清除。

## 从源码构建

### macOS

需要 Xcode 26 或更新版本（Liquid Glass 使用 macOS 26 SDK）。打开 `JivaWatch.xcodeproj`，选择 `JivaWatch` 方案运行；或在命令行构建：

```bash
xcodebuild -project JivaWatch.xcodeproj -scheme JivaWatch -configuration Release -derivedDataPath .build build
```

构建结果在 `.build/Build/Products/Release/JivaWatch.app`。工程默认使用 ad hoc 签名，可在本机直接运行。

维护者生成 Releases 下载包时运行 `scripts/release-mac.sh <Team ID>`：需要 Xcode 已登录该团队的付费开发者账号，脚本完成签名、公证和核对后输出 zip 与 SHA-256。

### Windows 与 Linux

需要稳定版 Rust 和 Tauri 2 命令行，平台依赖与构建命令见 [desktop/README.md](desktop/README.md)。

## 使用

左键点菜单栏读数打开详情浮层；右键或按住 Control 点按，菜单提供「打开」「设置」「退出」。主窗口右上角、浮层左下角的齿轮都会打开同一个设置窗口。

| 设置分类 | 可调整内容 |
|---|---|
| 常规 | 登录时自动启动、界面语言、外观 |
| 菜单栏 | 是否显示菜单栏读数，以及五项指标各自的开关 |
| 告警 | 四项指标的阈值、提醒颜色与开关 |
| 关于 | 版本、隐私说明与社区入口 |
| 支持 | 自愿的一次性打赏（App Store 内购） |

## 项目结构

| 路径 | 内容 |
|---|---|
| `JivaWatch.xcodeproj` | Mac 应用：AppKit 管理窗口、菜单栏与 Dock，SwiftUI 绘制界面 |
| `App/` | Mac 应用源码与资源，九种语言的文案在 `App/Resources/<语言>.lproj/` |
| `SystemMetrics.*`、`NetworkMetrics.*` | Mac 版的系统指标与网卡计数查询 |
| `MetricsProbe.xcodeproj` | 命令行验证程序：连续采样六次并输出原始计数和计算值 |
| `desktop/` | Windows 与 Linux 版：Rust 采样核心与 Tauri 2 外壳 |

修改界面文案时，九种语言需同步维护。在 Xcode 中运行 `JivaWatch` 方案会加载根目录的 `JivaWatch.storekit`，用本地测试商品演示打赏流程。

## 社区

机娃监控与 Nova Retro 共用社区，欢迎反馈问题和建议：

- [Discord](https://discord.gg/mHXajXZzaM)
- QQ 群 153194510
- 也可以直接在本仓库提交 Issue

参与开发前请先读 [分支与发布](CONTRIBUTING.md)。

## 许可证

本项目以 [Apache License 2.0](LICENSE) 授权。Mac 版没有第三方依赖；Windows 与 Linux 版使用的第三方 Rust 库及其许可证见 [desktop/THIRD-PARTY-NOTICES.txt](desktop/THIRD-PARTY-NOTICES.txt)，该文件随安装包一同分发。
