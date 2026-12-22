# 机娃监控 · JivaWatch

[English](README.en.md) · 简体中文

机娃监控在 Mac 菜单栏显示八项读数，涵盖 CPU 和 GPU 使用率、内存和启动盘占用、上下行网速、CPU 和 GPU 温度，以及风扇转速。

| 系统菜单栏 · 默认白字 | 系统菜单栏 · 七色告警示例 |
|---|---|
| ![深色系统菜单栏上八项读数均为白色，网速在最右](assets/screenshots/mac-menu-bar.png) | ![相同顺序下七项读数达到阈值后分别变色，网速仍为白色](assets/screenshots/mac-menu-bar-colors.png) |

两张图均为 Mac 实拍，使用相同的深色菜单栏和默认顺序。读数默认跟随系统，在深色背景上显示白字。七项告警可分别选色，启用后只有达到阈值的读数才会变色。网速始终使用系统文字色。

## 下载与安装

当前正式版为 **v0.1.3（构建 4）**，适用于 **macOS 13 及以上版本**，支持 Apple 芯片和 Intel Mac。应用已使用 Developer ID 签名并通过苹果公证，仅通过 GitHub Releases 分发。

[下载 v0.1.3（构建 4，ZIP）](https://github.com/shizendg/JivaWatch/releases/download/MacOS-v0.1.3/JivaWatch-0.1.3-macOS.zip) · [SHA-256](https://github.com/shizendg/JivaWatch/releases/download/MacOS-v0.1.3/JivaWatch-0.1.3-macOS.zip.sha256) · [发布说明](https://github.com/shizendg/JivaWatch/releases/tag/MacOS-v0.1.3) · [所有版本](https://github.com/shizendg/JivaWatch/releases)

如已安装旧版，请先退出。解压 ZIP，将 `JivaWatch.app` 拖入「应用程序」，按提示替换旧版。如需校验，请把 ZIP 和校验文件放在同一目录，在该目录运行 `shasum -a 256 -c JivaWatch-0.1.3-macOS.zip.sha256`。

## 查看读数

初装时显示全部八项。点按读数查看详情，右键或按住 Control 点按可打开主窗口、设置或退出。关窗后继续采样，登录时自动启动不会弹出主窗口。

- **网速**取自当前 Wi-Fi 或以太网接口。主窗口和详情顶部显示最近 60 秒的趋势，橙色实线为上传，绿色虚线为下载。断网、切换网卡或睡眠造成的缺口会留空。
- **GPU 使用率**取有效读数最高的显卡。**CPU 和 GPU 温度**各取已识别测点中的最高有效温度，单位为 °C。
- **内存和磁盘**同时显示已用百分比、已用量、总量和剩余量。内存的剩余量包含系统可回收的缓存。
- **风扇**按编号分别显示，菜单栏取最高有效转速。0 RPM 表示停转，确认没有风扇时显示「无风扇」。缺失的读数显示「—」，不会触发告警。

![机娃监控主窗口，顶部为 60 秒上下行曲线，下方显示使用率、温度和两只风扇的转速](assets/screenshots/mac-main.png)

## 设置

点按主窗口或详情中的齿轮，或右键点按菜单栏读数并选择「设置...」。设置分为「常规」「菜单栏」「告警」「更新」和「关于」五类。

在「常规」中可设置登录时自动启动、外观和语言。外观有浅色、深色、自动三种。界面支持简体中文、繁體中文、English、日本語、Español、Português (Brasil)、한국어、Français 和 Deutsch，切换即时生效。

### 菜单栏

可单独显示或隐藏每项读数。保持总开关开启并取消全部勾选，菜单栏就只显示图标。

拖动指标或点按上下箭头即可调整顺序。下图把「网络」从末尾移到了「磁盘」之后。隐藏项保留位置，也能移动，重启后仍按保存的顺序显示。「还原默认顺序」只重排菜单栏，保留显隐和告警设置。

![菜单栏设置，网络已移到磁盘与 CPU 温度之间，每行都有拖动柄、上下箭头和显示开关](assets/screenshots/mac-menu-settings.png)

升级时保留原有选择。已勾选的热状态会映射为 CPU 和 GPU 两项温度，原等级阈值不沿用。可在「菜单栏」中补选 GPU 使用率和风扇转速。

### 告警

七项告警默认关闭。启用后可逐项设置阈值和颜色，达到阈值时数值与标签同时变色。多风扇机型仅突出达到阈值的风扇。下图的阈值和七种颜色仅用于演示。

![告警设置，CPU、GPU、内存、磁盘、两项温度和风扇分别使用七种示例颜色](assets/screenshots/mac-alerts.png)

### 更新

- 启动时检查和定时检查相互独立，默认都开启。定时间隔默认为 24 小时，可设为 1–168 小时。关闭两项后仍可点「检查更新」。
- 默认「不使用代理」，也可选「系统代理」或自定义 HTTP 代理。已有的有效选择会保留。恢复默认、缺少设置或代理模式无效时使用直连。
- 自定义 HTTP 代理可启用身份认证。用户名和密码仅在本次运行有效。切换代理类型、更改服务器或端口、关闭认证都会清空凭据。
- 发现更高的 GitHub 正式版时，设置齿轮和「更新」分类会出现提示。点「保存 ZIP…」才会下载 Mac 安装包。应用按 GitHub 发布信息核对字节数和 SHA-256，通过后再请你选择保存位置。退出应用，解压并手动替换 `JivaWatch.app`。

![更新设置，启动和定时检查均已开启，间隔 24 小时，不使用代理，0.1.4 未发现更新](assets/screenshots/mac-updates.png)

## 隐私与硬件兼容性

监控读数只在本机处理，不会随更新请求上传。偏好保存在本机，网速历史只保留在内存中，退出即清除。0.1.3 仅为主应用增加出站联网和用户选定文件读写权限，用于查询 GitHub 和保存更新包。采样探针的权限保持不变。

应用和探针都启用 App Sandbox 和 Hardened Runtime。唯一的 IOKit 临时例外为 `AppleSMCClient`，用来读取温度和风扇转速，不会调节风扇。GPU 统计和传感器依赖非公开接口，可用性因机型和 macOS 版本而异，某项无法读取时其余指标仍可用。

## 从源码构建与测试

使用 Xcode 26 或更新版本，在仓库根目录运行以下命令。本机构建使用临时签名。

```bash
xcodebuild -project JivaWatch.xcodeproj -scheme JivaWatch -configuration Release -derivedDataPath .build/app build
open .build/app/Build/Products/Release/JivaWatch.app
```

要检查当前 Mac 能提供哪些读数，运行与应用共用采样代码的沙盒探针。

```bash
xcodebuild -project MetricsProbe.xcodeproj -scheme MetricsProbe -configuration Release -derivedDataPath .build/probe build
.build/probe/Build/Products/Release/MetricsProbe.app/Contents/MacOS/MetricsProbe
```

探针每秒输出一行 JSON，共六行。首行的 CPU 使用率和网速等待下一次采样计算。退出码 2 表示有项目未能验证，具体原因见标准错误输出。

硬件解码、监控逻辑、更新服务与更新调度的[四组回归命令](CONTRIBUTING.md#regression-commands)可离线执行。真机检查与发布流程见[贡献指南](CONTRIBUTING.md)。

## 社区与许可证

欢迎提交 [Issue](https://github.com/shizendg/JivaWatch/issues)，或加入与 Nova Retro 共用的 [Discord](https://discord.gg/mHXajXZzaM)。在「关于」中，点按 [QQ 群 1001778967](https://qm.qq.com/q/oq0zp3xZv2) 打开邀请页，点按右侧复制图标只复制群号数字，并显示操作结果。

项目采用 [Apache License 2.0](LICENSE)，无第三方依赖。
