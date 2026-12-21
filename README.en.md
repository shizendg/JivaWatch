# JivaWatch

English · [简体中文](README.md)

JivaWatch puts eight readings in your Mac’s menu bar. Track CPU and GPU usage, memory and startup disk usage, upload and download speeds, CPU and GPU temperatures, and fan speed.

![JivaWatch main window in Simplified Chinese](assets/screenshots/mac-main.png)

## Download and install

Requires **macOS 13 or later**. JivaWatch is distributed exclusively through GitHub Releases.

[Download v0.1.2 (build 3, ZIP)](https://github.com/shizendg/JivaWatch/releases/download/MacOS-v0.1.2/JivaWatch-0.1.2-macOS.zip) · [SHA-256](https://github.com/shizendg/JivaWatch/releases/download/MacOS-v0.1.2/JivaWatch-0.1.2-macOS.zip.sha256) · [Release notes](https://github.com/shizendg/JivaWatch/releases/tag/MacOS-v0.1.2) · [All releases](https://github.com/shizendg/JivaWatch/releases)

Unzip the download and drag `JivaWatch.app` into Applications. To verify the download, save both files in the same directory and run `shasum -a 256 -c JivaWatch-0.1.2-macOS.zip.sha256` there.

## Reading the monitor

A fresh install shows all eight readings with network speeds on the right. Click the menu bar item for details. Right-click or Control-click to open the main window, open Settings, or quit. Sampling continues when you close the window. Starting at login keeps the window closed.

- **Network speed** comes from the active Wi-Fi or Ethernet interface. The main window and details popover show the last 60 seconds at the top. The solid orange line shows uploads and the dashed green line shows downloads. Gaps mark interruptions such as a lost connection, an interface change, or sleep.
- **GPU usage** shows the highest utilization reported by any GPU. **CPU and GPU temperatures** each show the highest valid reading from the sensors JivaWatch recognizes, in °C.
- **Fans** are listed individually. The menu bar shows the highest available RPM. A stopped fan reads 0 RPM. The app shows “No fans” when it detects a fanless Mac. Missing readings appear as “—” and never trigger alerts.
- **Color alerts** are available for all seven readings other than network speed. They start off disabled. Set a threshold and color for each reading. The color changes when the displayed value reaches the threshold. On Macs with multiple fans, only fans that reach the threshold are highlighted.

![Alert settings in Simplified Chinese](assets/screenshots/mac-alerts.png)

## Settings

The gear in the main window and the one in the popover open the same Settings window.

Upgrading preserves your menu bar selections. If you selected thermal state, both CPU and GPU temperatures will appear. The old thermal threshold does not carry over. You can add GPU usage and fan speed in Menu Bar settings.

| Section | Options |
|---|---|
| General | Start at login, interface language, and light, dark, or automatic appearance |
| Menu Bar | Show or hide the menu bar item and choose individual readings. Leave the item on and deselect all readings to show just the icon |
| Alerts | Enable each rule and choose its threshold and color |
| About | Version, local data handling, GitHub Releases, and community links |

Switch instantly between English, 简体中文, 繁體中文, 日本語, Español, Português (Brasil), 한국어, Français, and Deutsch.

## Privacy and hardware compatibility

JivaWatch processes readings on your Mac and requests no network access. Preferences stay on your Mac. Network history lives in memory and clears when you quit.

The app and probe both use App Sandbox and Hardened Runtime. The only temporary IOKit exception is for `AppleSMCClient`. JivaWatch reads temperatures and fan speeds without changing fan settings. GPU statistics and sensors rely on undocumented interfaces, so availability varies by Mac model and macOS version. Other readings continue to work if one is unavailable.

## Build and test

With Xcode 26 or later, run these commands from the repository root. Local builds use ad hoc signing.

```bash
xcodebuild -project JivaWatch.xcodeproj -scheme JivaWatch -configuration Release -derivedDataPath .build/app build
open .build/app/Build/Products/Release/JivaWatch.app
```

To check which readings your Mac provides, run the probe. It shares the app’s sampling code and sandbox entitlements.

```bash
xcodebuild -project MetricsProbe.xcodeproj -scheme MetricsProbe -configuration Release -derivedDataPath .build/probe build
.build/probe/Build/Products/Release/MetricsProbe.app/Contents/MacOS/MetricsProbe
```

The probe prints six lines of JSON, one per second. CPU usage and network speeds need two samples, so the first line leaves them empty. Exit code 2 means some checks were inconclusive. See standard error for details.

The [hardware decoding tests](Tests/HardwareMetricsTests.m) and [monitor logic tests](Tests/MonitorLogicTests.swift) include standalone commands at the top of each file. Maintainers can find the release workflow in [Branches and releases](CONTRIBUTING.md#branches-and-releases).

## Community and license

[Open an issue](https://github.com/shizendg/JivaWatch/issues) or join the [Discord server](https://discord.gg/mHXajXZzaM) or QQ group 153194510 that JivaWatch shares with Nova Retro.

JivaWatch uses the [Apache License 2.0](LICENSE) and has no third-party dependencies.
