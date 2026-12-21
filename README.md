# 机娃监控 · JivaWatch

[English](README.en.md) · 简体中文

机娃监控在 Mac 菜单栏显示八项读数，涵盖 CPU 和 GPU 使用率、内存和启动盘占用、上下行网速、CPU 和 GPU 温度，以及风扇转速。

![机娃监控主窗口](assets/screenshots/mac-main.png)

## 下载与安装

适用于 **macOS 13 及以上版本**。机娃监控仅通过 GitHub Releases 发布。

[下载 v0.1.2（构建 3，ZIP）](https://github.com/shizendg/JivaWatch/releases/download/MacOS-v0.1.2/JivaWatch-0.1.2-macOS.zip) · [SHA-256](https://github.com/shizendg/JivaWatch/releases/download/MacOS-v0.1.2/JivaWatch-0.1.2-macOS.zip.sha256) · [发布说明](https://github.com/shizendg/JivaWatch/releases/tag/MacOS-v0.1.2) · [所有版本](https://github.com/shizendg/JivaWatch/releases)

解压后将 `JivaWatch.app` 拖入「应用程序」。如需校验，请把 ZIP 和校验文件放在同一目录，在该目录运行 `shasum -a 256 -c JivaWatch-0.1.2-macOS.zip.sha256`。

## 查看读数

初装时菜单栏显示全部八项，网速在最右侧。点按读数查看详情，右键或按住 Control 点按可打开主窗口、设置或退出。关窗后继续采样，登录时自动启动不会弹出主窗口。

- **网速**取自当前 Wi-Fi 或以太网接口。主窗口和详情顶部显示最近 60 秒的趋势，橙色实线为上传，绿色虚线为下载。断网、切换网卡或睡眠造成的缺口会留空。
- **GPU 使用率**取有效读数最高的显卡。**CPU 和 GPU 温度**各取已识别测点中的最高有效温度，单位为 °C。
- **风扇**按编号分别显示，菜单栏取最高有效转速。0 RPM 表示停转，确认没有风扇时显示「无风扇」。缺失的读数显示「—」，不会触发告警。
- **告警**覆盖网速以外的七项，初装时全部关闭。可为每项单独设置阈值与颜色。显示值达到阈值时变色，多风扇机型只突出达到阈值的风扇。

![告警设置](assets/screenshots/mac-alerts.png)

## 设置

主窗口和详情里的齿轮打开同一个设置窗口。

升级时会保留原有的菜单栏选择。已勾选的热状态会映射为 CPU 和 GPU 两项温度，原等级阈值不沿用。可在「菜单栏」中补选 GPU 使用率和风扇转速。

| 分类 | 可调整或查看的内容 |
|---|---|
| 常规 | 登录时自动启动、界面语言、浅色／深色／自动外观 |
| 菜单栏 | 总开关和八项读数的独立开关。保持总开关开启并取消全部读数可只显示图标 |
| 告警 | 七项读数各自的开关、阈值和提醒颜色 |
| 关于 | 版本、数据说明、GitHub Releases 和社区入口 |

界面支持简体中文、繁體中文、English、日本語、Español、Português (Brasil)、한국어、Français 和 Deutsch。切换语言即时生效。

## 隐私与硬件兼容性

读数仅在本机处理。应用不申请网络访问权限，偏好保存在本机，网速历史仅保留在内存中，退出即清除。

应用和探针都启用 App Sandbox 和 Hardened Runtime。唯一的 IOKit 临时例外为 `AppleSMCClient`，用来读取温度和风扇转速，不会调节风扇。GPU 统计和传感器依赖非公开接口，可用性因机型和 macOS 版本而异，某项无法读取时其余指标仍可用。

## 从源码构建与测试

使用 Xcode 26 或更新版本，在仓库根目录运行以下命令。本机构建使用临时签名。

```bash
xcodebuild -project JivaWatch.xcodeproj -scheme JivaWatch -configuration Release -derivedDataPath .build/app build
open .build/app/Build/Products/Release/JivaWatch.app
```

要检查当前 Mac 能提供哪些读数，运行与应用共用采样代码和沙盒授权的探针。

```bash
xcodebuild -project MetricsProbe.xcodeproj -scheme MetricsProbe -configuration Release -derivedDataPath .build/probe build
.build/probe/Build/Products/Release/MetricsProbe.app/Contents/MacOS/MetricsProbe
```

探针每秒输出一行 JSON，共六行。首行的 CPU 使用率和网速等待下一次采样计算。退出码 2 表示有项目未能验证，具体原因见标准错误输出。

[硬件解码测试](Tests/HardwareMetricsTests.m)和[监控逻辑测试](Tests/MonitorLogicTests.swift)的文件开头列有独立运行命令。维护者请参阅[分支与发布](CONTRIBUTING.md)。

## 社区与许可证

欢迎提交 [Issue](https://github.com/shizendg/JivaWatch/issues)，或加入与 Nova Retro 共用的 [Discord](https://discord.gg/mHXajXZzaM) 和 QQ 群 153194510。

项目采用 [Apache License 2.0](LICENSE)，无第三方依赖。
