# 机娃监控 · JivaWatch

[English](README.en.md) · 简体中文

机娃监控在 Mac 菜单栏实时显示 CPU、内存、磁盘、系统热状态和上下行网速。

![机娃监控主窗口](assets/screenshots/mac-main.png)

## 功能

- **菜单栏读数**：五项指标可逐项显示，上行放数值、下行放标签，网速分上传和下载。
- **详情与趋势**：点击菜单栏查看全部读数和最近 60 秒的网速曲线，橙色为上传，绿色为下载。
- **告警配色**：CPU、内存、磁盘和热状态可分别设置阈值与颜色，超过阈值时菜单栏读数变色。
- **后台运行**：关闭主窗口后继续采样；可设为登录时自动启动，启动后不弹出窗口。
- **断网与睡眠**：断网或切换网卡时网速显示「—」，恢复后自动接上；睡眠期间暂停采样，曲线如实留白。
- **外观与语言**：浅色、深色、跟随系统三种外观；支持简体中文、繁體中文、English、日本語、한국어、Español、Português (Brasil)、Français、Deutsch。

![告警设置](assets/screenshots/mac-alerts.png)

## 下载与安装

适用于 **macOS 13 及以上版本**。

[下载 JivaWatch v0.1.1（ZIP）](https://github.com/shizendg/JivaWatch/releases/download/v0.1.1/JivaWatch-0.1.1-macOS.zip) · [SHA-256](https://github.com/shizendg/JivaWatch/releases/download/v0.1.1/JivaWatch-0.1.1-macOS.zip.sha256) · [发布说明](https://github.com/shizendg/JivaWatch/releases/tag/v0.1.1) · [所有版本](https://github.com/shizendg/JivaWatch/releases)

解压后把 `JivaWatch.app` 拖进「应用程序」。应用已用 Developer ID 签名并经苹果公证，可以直接打开。

Mac App Store 版正在准备上架。GitHub 下载版不含「支持」打赏页，其余功能相同。

## 隐私

- 所有读数都在本机采样，不上传、不统计、不收集任何数据。
- Mac 版运行在 App Sandbox 中，没有申请网络访问权限。
- 显示偏好保存在本机；网速趋势只存在内存里，退出应用即清除。

## 从源码构建

需要 Xcode 26 或更新版本（Liquid Glass 使用 macOS 26 SDK）。打开 `JivaWatch.xcodeproj`，选择 `JivaWatch` 方案运行；或在命令行构建：

```bash
xcodebuild -project JivaWatch.xcodeproj -scheme JivaWatch -configuration Release -derivedDataPath .build build
```

构建结果在 `.build/Build/Products/Release/JivaWatch.app`。工程默认使用 ad hoc 签名，可在本机直接运行。

维护者生成 Releases 下载包时运行 `scripts/release-mac.sh <Team ID>`：需要 Xcode 已登录该团队的付费开发者账号，脚本完成签名、公证和核对后输出 zip 与 SHA-256。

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

修改界面文案时，九种语言需同步维护。在 Xcode 中运行 `JivaWatch` 方案会加载根目录的 `JivaWatch.storekit`，用本地测试商品演示打赏流程。

## 社区

机娃监控与 Nova Retro 共用社区，欢迎反馈问题和建议：

- [Discord](https://discord.gg/mHXajXZzaM)
- QQ 群 153194510
- 也可以直接在本仓库提交 Issue

参与开发前请先读 [分支与发布](CONTRIBUTING.md)。

## 许可证

本项目以 [Apache License 2.0](LICENSE) 授权，没有第三方依赖。
