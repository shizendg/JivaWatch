# JivaWatch

English · [简体中文](README.md)

See CPU, memory, disk usage and network speeds in the menu bar or system tray. Thermal state is available on macOS and on Linux devices that report temperature thresholds. Windows comes as a portable ZIP and Linux as an amd64 DEB.

![JivaWatch main window](assets/screenshots/mac-main.png)

## Features

- **Menu bar readings**: Show any of the five metrics, each with its value on top and a short label below; network speed is split into upload and download.
- **Details and trend**: Click the menu bar item for all readings and the last 60 seconds of network traffic — orange for upload, green for download.
- **Alert colors**: Set a threshold and color for CPU, memory, disk, and thermal state; the menu bar reading changes color when a threshold is reached.
- **Runs in the background**: Sampling continues after the main window is closed. Optionally start at login without opening a window.
- **Network changes and sleep**: Speeds show "—" while offline or switching interfaces and resume automatically; sampling pauses during sleep and the chart leaves an honest gap.
- **Appearance and languages**: Light, dark, or automatic. Available in English, 简体中文, 繁體中文, 日本語, 한국어, Español, Português (Brasil), Français, and Deutsch.

The screenshots show the Simplified Chinese interface.

![Alert settings](assets/screenshots/mac-alerts.png)

## Platforms

| Platform | Status |
|---|---|
| macOS 13 or later | [v0.1.1](https://github.com/shizendg/JivaWatch/releases/tag/v0.1.1) is available. A Mac App Store release is in preparation. |
| Windows 10 (1809 or later) / 11, x64 | [Portable v0.1.0](https://github.com/shizendg/JivaWatch/releases/tag/v0.1.0), no installation required |
| Linux amd64 | [v0.1.0 DEB](https://github.com/shizendg/JivaWatch/releases/tag/v0.1.0), tested on Ubuntu 26.04.1 LTS |

## Download

The latest version may differ by platform. The links below download files directly from **Assets** for the listed version. For other versions, find the version number under [Releases](https://github.com/shizendg/JivaWatch/releases). All platforms share one page per version.

| Platform | File | Install |
|---|---|---|
| macOS 13 or later | [v0.1.1 ZIP](https://github.com/shizendg/JivaWatch/releases/download/v0.1.1/JivaWatch-0.1.1-macOS.zip) · [SHA-256](https://github.com/shizendg/JivaWatch/releases/download/v0.1.1/JivaWatch-0.1.1-macOS.zip.sha256) | Unzip and drag `JivaWatch.app` into Applications. It is signed with Developer ID and notarized by Apple, so it opens directly |
| Windows x64 | [v0.1.0 portable ZIP](https://github.com/shizendg/JivaWatch/releases/download/v0.1.0/JivaWatch-0.1.0-windows-x64-portable.zip) · [SHA-256](https://github.com/shizendg/JivaWatch/releases/download/v0.1.0/JivaWatch-0.1.0-windows-x64-portable.zip.sha256) | Extract the entire ZIP and run `JivaWatch.exe`. Microsoft Edge WebView2 is required. The app is unsigned, so SmartScreen may display a warning on first launch. |
| Linux amd64 | [v0.1.0 DEB](https://github.com/shizendg/JivaWatch/releases/download/v0.1.0/JivaWatch_0.1.0_amd64.deb) · [SHA-256](https://github.com/shizendg/JivaWatch/releases/download/v0.1.0/JivaWatch_0.1.0_amd64.deb.sha256) | Verify the checksum, then run `sudo apt install ./JivaWatch_0.1.0_amd64.deb` in the download directory. |

To keep readings visible on Windows 11, enable JivaWatch in Settings → Personalization → Taskbar → Other system tray icons.

On GNOME, enable the AppIndicator extension. Click a top bar icon and choose **Open** to see the readings and network graph.

The Mac download omits the Support page for tips. All other Mac features match the App Store version.

## Privacy

- All readings are sampled locally. Nothing is uploaded, tracked, or collected.
- The Mac app runs in the App Sandbox and does not request network access.
- Display preferences are stored on your computer; the network trend lives only in memory and is cleared when you quit.

## Build from source

### macOS

Requires Xcode 26 or later (Liquid Glass uses the macOS 26 SDK). Open `JivaWatch.xcodeproj` and run the `JivaWatch` scheme, or build from the command line:

```bash
xcodebuild -project JivaWatch.xcodeproj -scheme JivaWatch -configuration Release -derivedDataPath .build build
```

The app is written to `.build/Build/Products/Release/JivaWatch.app`. The project uses ad hoc signing, so it runs locally without a developer account.

Maintainers build the Releases download with `scripts/release-mac.sh <Team ID>`. Xcode must be signed in to a paid developer account on that team; the script signs, notarizes, and verifies the app, then writes the zip and its SHA-256.

### Windows and Linux

Requires stable Rust and the Tauri 2 CLI. See [desktop/README.md](desktop/README.md) for platform dependencies and build commands.

## Usage

Left-click the menu bar reading to open the details popover. Right-click or Control-click it for **Open**, **Settings**, and **Quit**. The gear in the main window and the popover both open the same Settings window.

| Settings | What you can change |
|---|---|
| General | Start at login, interface language, appearance |
| Menu Bar | Whether to show the menu bar item, and each of the five metrics |
| Alerts | Threshold, alert color, and on/off for four metrics |
| About | Version, privacy note, and community links |
| Support | Optional one-time tips (App Store in-app purchase) |

## Project layout

| Path | Contents |
|---|---|
| `JivaWatch.xcodeproj` | Mac app: AppKit for windows, menu bar, and Dock; SwiftUI for the interface |
| `App/` | Mac app source and resources; strings for all nine languages in `App/Resources/<language>.lproj/` |
| `SystemMetrics.*`, `NetworkMetrics.*` | System metric and network counter queries for the Mac app |
| `MetricsProbe.xcodeproj` | Command-line probe that samples six times and prints raw counters and computed values |
| `desktop/` | Windows and Linux versions: Rust sampling core and Tauri 2 shell |

Keep all nine languages in sync when changing interface text. Running the `JivaWatch` scheme in Xcode loads `JivaWatch.storekit` from the repository root, so the tip flow can be tried with local test products.

## Community

JivaWatch shares its community with Nova Retro. Feedback and ideas are welcome:

- [Discord](https://discord.gg/mHXajXZzaM)
- QQ group 153194510
- Or open an issue in this repository

Before contributing, read [Branches and releases](CONTRIBUTING.md#branches-and-releases).

## License

Licensed under the [Apache License 2.0](LICENSE). The Mac app has no third-party dependencies. Third-party Rust crates used by the Windows and Linux versions, with their licenses, are listed in [desktop/THIRD-PARTY-NOTICES.txt](desktop/THIRD-PARTY-NOTICES.txt), which also ships with the installers.
