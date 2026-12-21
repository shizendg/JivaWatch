# 机娃监控 · Windows 与 Linux 版

用 Rust 采样核心和 Tauri 2 做的桌面版，界面与 Mac 版一致。Mac 版仍是仓库根目录的 Swift 应用。

**[下载 Windows x64 绿色版 v0.1.0](https://github.com/shizendg/JivaWatch/releases/download/v0.1.0/JivaWatch-0.1.0-windows-x64-portable.zip)** · [SHA-256](https://github.com/shizendg/JivaWatch/releases/download/v0.1.0/JivaWatch-0.1.0-windows-x64-portable.zip.sha256) · [发布说明](https://github.com/shizendg/JivaWatch/releases/tag/v0.1.0)

**[下载 Linux amd64 DEB v0.1.0](https://github.com/shizendg/JivaWatch/releases/download/v0.1.0/JivaWatch_0.1.0_amd64.deb)** · [SHA-256](https://github.com/shizendg/JivaWatch/releases/download/v0.1.0/JivaWatch_0.1.0_amd64.deb.sha256)

macOS、Windows 和 Linux 共用 [v0.1.0 发布页](https://github.com/shizendg/JivaWatch/releases/tag/v0.1.0)。复现桌面版请检出 [`Windows-v0.1.0`](https://github.com/shizendg/JivaWatch/tree/Windows-v0.1.0) 或 [`Linux-v0.1.0`](https://github.com/shizendg/JivaWatch/tree/Linux-v0.1.0)。该页自动生成的源码包对应 Mac 版。

**Windows**　适用于 Windows 10 1809 及以上和 Windows 11。完整解压 ZIP 后运行 `JivaWatch.exe`，无需安装。程序未签名，SmartScreen 可能显示提示。请核对下载来源和 ZIP 的 SHA-256。

**Linux**　在 Ubuntu 26.04.1 LTS（amd64）上验证。将 DEB 和对应的校验文件下载到同一目录，在该目录中运行以下命令。校验成功后才会开始安装。

```bash
sha256sum -c JivaWatch_0.1.0_amd64.deb.sha256 && sudo apt install ./JivaWatch_0.1.0_amd64.deb
```

安装后从应用列表打开 JivaWatch。GNOME 需要启用 AppIndicator 扩展，请从顶栏图标的菜单选择「打开」或「设置」。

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
| `cargo tauri build --no-bundle` | Windows 本机 Release 程序，默认输出 `target/release/jiva-watch.exe` |
| `cargo tauri build` | 生成 Linux 的 DEB 安装包；Windows 只发绿色版，见下文 |

Windows 验证登录自启时使用 Release 程序。开发模式通过本地服务器加载界面，退出 `cargo tauri dev` 后单独启动调试程序可能无法连接该服务器。若工作区限制生成的程序写入用户临时目录，可将当前终端的 `CARGO_TARGET_DIR` 指向用户可写的本地构建目录，重新测试和构建。产物也会输出到该目录。

在 Mac 上可以运行 `cargo tauri build --debug --bundles app` 预览界面。macOS 采样实现只供预览，网卡选择做了简化，不显示热状态。

### 在 Windows 上构建绿色版

v0.1.0 使用本机 MSVC 从 `Windows-v0.1.0` 标签构建。在 x64 开发机的 PowerShell 中，从 `desktop/src-tauri/` 执行以下命令。路径映射用于避免把本机用户名写入编译产物。

```powershell
$env:RUSTFLAGS = "--remap-path-prefix=$env:USERPROFILE=C:\build\tools"
cargo tauri build --no-bundle -- --locked
```

用 `dumpbin /dependents` 核对 EXE 只依赖系统 DLL。把 EXE 重命名为 `JivaWatch.exe`，连同仓库的 `LICENSE`（改名为 `LICENSE.txt`）和 `desktop/THIRD-PARTY-NOTICES.txt` 放进 `JivaWatch-<版本>-windows-x64-portable` 文件夹。将整个文件夹打成同名 ZIP，另附 ZIP 的 `.sha256` 文件。发布后匿名下载两份附件，核对校验值和包内三份文件。

### 在 Mac 上交叉编译 Windows 绿色版

Windows 版只发免安装的绿色版：一个 zip，解压后直接运行 `JivaWatch.exe`，不需要 Windows 电脑来编译。在仓库根目录运行：

```bash
brew install llvm lld
rustup target add x86_64-pc-windows-msvc
cargo install cargo-xwin --locked
scripts/build-windows-portable.sh
```

产物是 `.build/release-windows/JivaWatch-<版本>-windows-x64-portable.zip` 及其 SHA-256，zip 内有 `JivaWatch.exe`、`LICENSE.txt` 与 `THIRD-PARTY-NOTICES.txt`。前端资源已嵌入程序；脚本会核对程序只依赖 Windows 自带的 DLL，不需要另装 VC++ 运行库。

[cargo-xwin](https://github.com/rust-cross/cargo-xwin) 会下载微软的 C 运行库与 Windows SDK 用于链接，使用即表示接受微软对这些文件的许可条款；这些文件不会打进 zip。

运行需要系统里有 Microsoft Edge WebView2 运行时：Windows 11 自带，Windows 10 通常已随 Edge 更新装好；没有时从微软官网安装。偏好仍保存在 `%APPDATA%\cn.nodejq.jivawatch`。开启登录自启时，启动项记录的是程序当前所在的路径，移动文件夹后需在设置里重新打开一次。

### 在 Ubuntu 上编译 DEB

```bash
sudo apt-get install -y libwebkit2gtk-4.1-dev libxdo-dev libssl-dev libayatana-appindicator3-dev librsvg2-dev build-essential file
```

检出 `Linux-v0.1.0` 后，在 Ubuntu amd64 的 `desktop/src-tauri/` 目录运行以下命令。路径映射可避免把本机用户目录写入程序。

```bash
RUSTFLAGS="--remap-path-prefix=$HOME=/build/home" cargo tauri build --bundles deb -- --locked
cd "${CARGO_TARGET_DIR:-../target}/release/bundle/deb"
sha256sum JivaWatch_0.1.0_amd64.deb > JivaWatch_0.1.0_amd64.deb.sha256
```

发布前核对 DEB 中的程序、桌面入口、图标、`LICENSE` 和 `THIRD-PARTY-NOTICES.txt`。发布后匿名下载 DEB 和校验文件，核对 SHA-256 与本地结果一致。

## 发布到 GitHub

按[发布流程](../CONTRIBUTING.md#合入-main-与发布)查找对应版本的 Release，将本平台的发行包（Windows 绿色 ZIP 或 Linux DEB）及同名 `.sha256` 文件追加到该页的 **Assets**。同一版本的各平台共用一个发布页。

## 第三方许可证清单

`THIRD-PARTY-NOTICES.txt` 列出 Windows 与 Linux 安装包编译进去的全部第三方库及其许可证全文，打包时随 `LICENSE` 一起放进安装包。增删或升级依赖后在本目录重新生成：

```bash
cargo install cargo-about --locked --features cli
cargo about generate -c about.toml about.hbs -o THIRD-PARTY-NOTICES.txt
```

新依赖的许可证不在 `about.toml` 的允许列表中时生成会失败，先核实许可证再决定是否加入；不引入 GPL 系许可证的依赖。

## 当前进度

主窗口显示实时读数和最近 60 秒的网速趋势。CPU、内存、磁盘、热状态、网速各占一个托盘图标，可分别开关。五项全关时保留应用图标。托盘菜单提供打开、设置和退出，Windows 另有悬停提示和浮层。关闭主窗口后继续采样，再次启动会唤回原窗口。

设置分为常规、托盘、告警、关于四类，支持登录自启、偏好保存、告警着色，以及九种语言和三种外观的即时切换。

Windows 0.1.0 绿色版已发布。本机 Release 在 Windows 11 企业版 26H2 上完成界面和采样验证。公开 ZIP 已匿名下载并校验，首次启动的 SmartScreen 表现、真实注销重登和睡眠唤醒仍待实测。

Linux 0.1.0 已发布 amd64 DEB。在 Ubuntu 26.04.1 LTS 的 GNOME 50.1（Wayland、100% 缩放）上验证了顶栏、窗口、设置、告警和采样。登录自启通过系统用户服务验证，完整注销重登、睡眠唤醒与 deepin 25 任务栏兼容性仍待实测。

偏好保存在系统的应用配置目录下的 `preferences.json`（Windows 为 `%APPDATA%\cn.nodejq.jivawatch`，Linux 为 `~/.config/cn.nodejq.jivawatch`）。文件中某一项无效时只有该项回到默认值。

登录自启写入系统自己的启动项：Windows 为当前用户注册表的 Run 项，Linux 为 `~/.config/autostart` 下的 desktop 文件，macOS 预览为 `~/Library/LaunchAgents` 下的 plist。启动项带 `--autostart` 参数，此时只进托盘、不打开主窗口；设置中的开关每次都从系统回读。

### Windows 托盘与读数

- 在系统设置的「个性化 › 任务栏 › 其他系统托盘图标」中打开 JivaWatch。Windows 可能把多个图标合为一个开关。程序按实际可见位置分配 CPU、MEM、DISK、TMP、网速，横向从左到右，竖向从上到下。移动任务栏或展开折叠区后，等一次采样即可看到新排列。
- 托盘图标背景透明，文字跟随 Windows 任务栏明暗，独立于应用窗口的外观。100% 缩放下，CPU、内存和系统盘在 16 × 16 像素内显示 8 像素高的百分比和 7 像素高的灰色简称，两行之间留 1 像素空隙。达到告警阈值时两行都使用设置中的提醒颜色。主窗口和浮层的读数也会变色，并在指标名旁显示告警提示。
- 网速图标上行用橙色显示上传速率，下行用绿色显示下载速率。两位整数如 `84K` 使用全宽数字，带小数的读数如 `1.2M` 使用全宽单位。缺少读数时对应行显示 `—`。
- 左击图标打开浮层。浮层按图标所在屏幕的工作区和缩放比例定位，点别处、按 Esc 或再次单击图标收起。
- Windows 无可用热状态，主窗口显示「不可用」，TMP 默认关闭，手动打开显示 `—`。告警页只列 CPU、内存和系统盘。
- 主窗口显示系统盘可用空间，DISK 和磁盘告警按已用空间百分比计算。网速取默认出口网卡。对照下载时，网卡计数还包含同一时间的其他流量，不能直接视为单个文件的大小。

### Linux 窗口与托盘

- 主窗口默认 718 × 550，设置窗口 560 × 402。两扇窗口共用居中标题和右上角的圆形关闭按钮。拖动标题栏可移动窗口。缩小主窗口后可以滚动查看读数，每秒刷新时保留滚动位置，底栏的设置入口保持可见。
- 窗口按浅色或深色外观使用实色背景，圆角外透明。主窗口的指标卡使用线条图标，达到阈值时在指标名旁显示告警说明，磁盘卡同时列出已用百分比。趋势图纵轴仅在上限标明单位。
- GNOME 需要启用 AppIndicator 扩展，Ubuntu 默认启用。点击图标会弹出「打开 / 设置 / 退出」菜单。当前 Linux 后端不提供点击浮层或自定义悬停提示。
- GNOME 把新注册的图标插在左侧，应用按反序注册，使顶栏从左到右显示 CPU、MEM、DISK、TMP 和网速。其他桌面的实际排列由托盘宿主决定。
- 图标采用透明底。GNOME 在 100% 缩放下显示 16 × 16 像素，CPU、内存和磁盘的百分比高 8 像素，下方的浅灰色英文简称高 7 像素，两行之间留 1 像素。TMP 使用相同大小的简称。达到告警阈值时，读数和简称一起变为指定的告警色。主窗口显示根分区可用空间，DISK 和磁盘告警按总量减去普通用户可用空间计算已用比例。
- 网速图标的橙色上行显示上传速度，绿色下行显示下载速度。两行独立缩写为 K、M、G（十进制字节每秒），例如 `84K`、`1.2M`。缺少读数时对应行显示一条横线。
- 每个图标只注册一次。切换开关时通过 StatusNotifierItem 的 Active / Passive 状态显示或隐藏，避免重复注册同一 D-Bus 路径。五项全关时显示应用图标，关闭「在托盘显示」则全部隐藏。此时重新启动应用可唤回主窗口。
- 热状态需要系统提供可用的 thermal zone 和温度阈值。TMP 用四根柱表示等级，达到告警时柱和简称同步变色。缺少数据时，主窗口显示「不可用」，TMP 显示一条横线。
