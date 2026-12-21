# 机娃监控 · Windows 与 Linux 版

用 Rust 采样核心和 Tauri 2 做的桌面版，界面与 Mac 版一致。Mac 版仍是仓库根目录的 Swift 应用。

## 目录

| 路径 | 内容 |
|---|---|
| `crates/monitor-core/` | 采样核心。`sampler.rs` 是与 Mac 版一致的差分规则；`platform/` 下按系统读取原始计数 |
| `src-tauri/` | Tauri 外壳：托盘、主窗口、浮层、设置窗口、偏好读写，每秒推送 `snapshot` 事件 |
| `ui/` | 静态前端，不需要打包工具。主窗口与浮层共用 `index.html`（浮层带 `?view=popover`）；`common.js` 读取偏好并应用语言和外观；`i18n.js` 是九种界面语言的词条 |

## 构建与运行

需要稳定版 Rust 和 Tauri 命令行（`cargo install tauri-cli --version "^2" --locked`）。Windows 另需 Visual Studio C++ 生成工具与 WebView2；Linux 另需 WebKitGTK 4.1 与 libayatana-appindicator 开发包。

在本目录运行：

| 命令 | 用途 |
|---|---|
| `cargo test --workspace` | 核心差分规则与 procfs 解析的单元测试 |
| `cargo run -p monitor-core --example probe` | 连续采样六次并输出 JSON，与系统工具对照 |
| `cargo tauri dev` | 启动应用 |
| `cargo tauri build` | 生成安装包：Windows 为 NSIS，Linux 为 DEB |

在 Mac 上可以运行 `cargo tauri build --debug --bundles app` 预览界面。macOS 采样实现只供预览，网卡选择做了简化，不显示热状态。

## 第三方许可证清单

`THIRD-PARTY-NOTICES.txt` 列出 Windows 与 Linux 安装包编译进去的全部第三方库及其许可证全文，打包时随 `LICENSE` 一起放进安装包。增删或升级依赖后在本目录重新生成：

```bash
cargo install cargo-about --locked --features cli
cargo about generate -c about.toml about.hbs -o THIRD-PARTY-NOTICES.txt
```

新依赖的许可证不在 `about.toml` 的允许列表中时生成会失败，先核实许可证再决定是否加入；不引入 GPL 系许可证的依赖。

## 当前进度

已完成：采样核心与单元测试；主窗口实时读数与 60 秒趋势；动态托盘图标（所选指标的百分比，达到告警时用告警色）与五项悬停提示；托盘浮层与右键菜单；登录自启；设置窗口的常规、托盘、告警、关于四个分类；偏好保存；九种语言与三种外观即时切换；告警着色；关闭主窗口后继续采样；单实例。

目前暂停开发。待完成：Windows 与 Linux 真机验收与安装包；平台代码只在 Mac 上做过交叉编译检查，尚未在 Windows 与 Linux 上运行。

偏好保存在系统的应用配置目录下的 `preferences.json`（Windows 为 `%APPDATA%\cn.nodejq.jivawatch`，Linux 为 `~/.config/cn.nodejq.jivawatch`）。文件中某一项无效时只有该项回到默认值。

登录自启写入系统自己的启动项：Windows 为当前用户注册表的 Run 项，Linux 为 `~/.config/autostart` 下的 desktop 文件，macOS 预览为 `~/Library/LaunchAgents` 下的 plist。启动项带 `--autostart` 参数，此时只进托盘、不打开主窗口；设置中的开关每次都从系统回读。

Linux 的 StatusNotifierItem 托盘不向应用传递点击事件，左键点托盘图标会弹出菜单而不是浮层；可从菜单打开主窗口和设置。
