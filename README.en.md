# JivaWatch

English · [简体中文](README.md)

JivaWatch shows CPU, memory and disk usage, thermal state, and upload and download speeds in your Mac’s menu bar.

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

## Download and install

Requires **macOS 13 or later**.

[Download JivaWatch v0.1.1 (ZIP)](https://github.com/shizendg/JivaWatch/releases/download/v0.1.1/JivaWatch-0.1.1-macOS.zip) · [SHA-256](https://github.com/shizendg/JivaWatch/releases/download/v0.1.1/JivaWatch-0.1.1-macOS.zip.sha256) · [Release notes](https://github.com/shizendg/JivaWatch/releases/tag/v0.1.1) · [All releases](https://github.com/shizendg/JivaWatch/releases)

Unzip the download and drag `JivaWatch.app` into Applications. The app is signed with Developer ID and notarized by Apple.

A Mac App Store release is in preparation. The GitHub download omits the Support page for tips. All other features are the same.

## Privacy

- All readings are sampled locally. Nothing is uploaded, tracked, or collected.
- The Mac app runs in the App Sandbox and does not request network access.
- Display preferences are stored on your computer; the network trend lives only in memory and is cleared when you quit.

## Build from source

Requires Xcode 26 or later (Liquid Glass uses the macOS 26 SDK). Open `JivaWatch.xcodeproj` and run the `JivaWatch` scheme, or build from the command line:

```bash
xcodebuild -project JivaWatch.xcodeproj -scheme JivaWatch -configuration Release -derivedDataPath .build build
```

The app is written to `.build/Build/Products/Release/JivaWatch.app`. The project uses ad hoc signing, so it runs locally without a developer account.

Maintainers build the Releases download with `scripts/release-mac.sh <Team ID>`. Xcode must be signed in to a paid developer account on that team; the script signs, notarizes, and verifies the app, then writes the zip and its SHA-256.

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

Keep all nine languages in sync when changing interface text. Running the `JivaWatch` scheme in Xcode loads `JivaWatch.storekit` from the repository root, so the tip flow can be tried with local test products.

## Community

JivaWatch shares its community with Nova Retro. Feedback and ideas are welcome:

- [Discord](https://discord.gg/mHXajXZzaM)
- QQ group 153194510
- Or open an issue in this repository

Before contributing, read [Branches and releases](CONTRIBUTING.md#branches-and-releases).

## License

JivaWatch is licensed under the [Apache License 2.0](LICENSE) and has no third-party dependencies.
