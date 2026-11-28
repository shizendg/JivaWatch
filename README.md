# 诺娃监视器 · Nova Monitor

原生 macOS 本机监控工具。主窗口与菜单栏详情共用 CPU、内存、启动盘、上下行网速和系统热状态的读数。最近 60 秒的网络趋势保存在内存中。

## 工程入口

| Xcode 工程 / 共享方案 | 用途 |
|---|---|
| NovaMonitor.xcodeproj / NovaMonitor | Mac 应用。AppKit 管理窗口、菜单栏与 Dock，SwiftUI 绘制概览、趋势与设置。 |
| MetricsProbe.xcodeproj / MetricsProbe | 单独运行六次采样，将原始计数、计算值和沙盒声明写到标准输出。程序自动退出。 |

在桌面工作区的 NovaMonitor 目录中开发。两个工程共用 SystemMetrics 和 NetworkMetrics 的系统查询。应用配置以 macOS 13 为最低部署目标，使用本地开发标识和 ad hoc 签名。在准备商店分发时配置正式的 Bundle ID 和团队签名。

## 查看和使用

在访达中打开构建好的 NovaMonitor.app 可显示主窗口。在窗口中设置是否显示菜单栏、选择摘要指标或启用登录启动。点击菜单栏状态项查看详情。关闭主窗口后采样继续，从访达或菜单栏可重开。按 ⌘Q 退出应用。

Wi-Fi 断开或物理网卡切换时，上下行网速显示为「—」，取得同一接口的两次连续读数后自动恢复。系统准备睡眠时，应用暂停采样。完整唤醒后，内存、启动盘和系统热状态重新读取，CPU 和网速重新建立差分基线。最近 60 秒的曲线按实际经过的时间为中断留白。

登录开关显示系统实际授权状态。macOS 要求批准时，使用设置旁的按钮前往系统登录项。应用在本机保存显示偏好，退出后清除内存中的网络趋势。

[确认版原型、技术方案与验收记录](https://github.com/shizendg/AiWorkFolder/tree/main/docs/状态栏监控)
