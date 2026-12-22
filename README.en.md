# JivaWatch

English · [简体中文](README.md)

JivaWatch puts eight readings in your Mac’s menu bar. Track CPU and GPU usage, memory and startup disk usage, upload and download speeds, CPU and GPU temperatures, and fan speed.

| macOS menu bar · Default | macOS menu bar · Seven alert colors |
|---|---|
| ![Eight white readings on a dark menu bar with network speeds on the right](assets/screenshots/mac-menu-bar.png) | ![The same layout with seven readings in their alert colors and network speeds still in white](assets/screenshots/mac-menu-bar-colors.png) |

Both screenshots show the same dark macOS menu bar and default order. Readings use the system text color, which is white here. You can assign a color to each of seven alerts. An enabled alert changes the reading’s color only when the value reaches its threshold. Network speeds keep the system text color.

## Download and install

The current release, **v0.1.4 (build 5)**, runs on Apple silicon and Intel Macs with **macOS 13 or later**. JivaWatch is signed with Developer ID, notarized by Apple, and distributed exclusively through GitHub Releases.

[Download v0.1.4 (build 5, ZIP)](https://github.com/shizendg/JivaWatch/releases/download/MacOS-v0.1.4/JivaWatch-0.1.4-macOS.zip) · [SHA-256](https://github.com/shizendg/JivaWatch/releases/download/MacOS-v0.1.4/JivaWatch-0.1.4-macOS.zip.sha256) · [Release notes](https://github.com/shizendg/JivaWatch/releases/tag/MacOS-v0.1.4) · [All releases](https://github.com/shizendg/JivaWatch/releases)

Quit any running copy of JivaWatch. Unzip the download, drag `JivaWatch.app` into Applications, and replace the previous version if prompted. To verify the download, save both files in the same directory and run `shasum -a 256 -c JivaWatch-0.1.4-macOS.zip.sha256` there.

## Reading the monitor

A fresh install shows all eight readings. Click the menu bar item for details. Right-click or Control-click to open the main window, open Settings, or quit. Sampling continues when you close the window. Starting at login keeps the window closed.

- **Network speed** comes from the active Wi-Fi or Ethernet interface. The main window and details popover show the last 60 seconds at the top. The solid orange line shows uploads and the dashed green line shows downloads. Gaps mark interruptions such as a lost connection, an interface change, or sleep.
- **GPU usage** shows the highest utilization reported by any GPU. **CPU and GPU temperatures** each show the highest valid reading from the sensors JivaWatch recognizes, in °C.
- **Memory and disk** show the percentage used, the amount used, the total, and the space left. Free memory includes cache that macOS can reclaim.
- **Fans** are listed individually. The menu bar shows the highest available RPM. A stopped fan reads 0 RPM. The app shows “No fans” when it detects a fanless Mac. Missing readings appear as “—” and never trigger alerts.

![Main window with a 60-second network graph, utilization, temperatures, and two fans](assets/screenshots/mac-main.png)

## Settings

Click the gear in the main window or details popover, or right-click the menu bar item and choose **Settings...**. The five sections are General, Menu Bar, Alerts, Updates, and About. The screenshots below show the Simplified Chinese interface.

In **General**, choose whether to start at login and select light, dark, or automatic appearance. Switch instantly between English, 简体中文, 繁體中文, 日本語, Español, Português (Brasil), 한국어, Français, and Deutsch.

### Menu Bar

Choose which readings to show. Leave the menu bar item enabled and deselect every reading to show just the icon.

Drag a row or use its up and down arrows to change the order. The example moves Network from the end to just after Disk. Hidden readings keep their place and can also be moved. Your order survives a restart. **Reset Order** preserves visibility and alerts. Reordering affects only the menu bar.

![Menu Bar settings with Network between Disk and CPU Temperature, plus drag handles, arrows, and visibility switches](assets/screenshots/mac-menu-settings.png)

Upgrading preserves your selections. If you selected thermal state, both CPU and GPU temperatures will appear. The old thermal threshold does not carry over. You can add GPU usage and fan speed in Menu Bar settings.

### Alerts

All seven alerts are off by default. Enable a rule to set its threshold and color. When a reading reaches the threshold, its value and label change color. On Macs with multiple fans, only fans that reach the threshold are highlighted. The thresholds and seven colors below are examples.

![Alerts settings with separate sample colors for CPU, GPU, memory, disk, both temperatures, and fan speed](assets/screenshots/mac-alerts.png)

### Updates

- Checks at launch and scheduled checks are independent and both enabled by default. The interval defaults to 24 hours and accepts 1–168 hours. **Check for updates** works even with both switches off.
- **No proxy** is the default. You can also select **System proxy** or configure an **HTTP proxy**. Valid choices are preserved. Restoring defaults or loading a missing or invalid proxy mode selects **No proxy**.
- HTTP proxy authentication is optional. Credentials stay in memory for this session only. Switching modes, changing the server or port, or turning off authentication clears both fields.
- When GitHub has a newer stable release, a badge appears on the Settings gear and Updates section. Click **Save ZIP…** to download the Mac package. JivaWatch verifies its size and SHA-256 against GitHub’s release metadata before asking where to save it. Quit the app, unzip the file, and replace `JivaWatch.app` manually.

![Updates settings with checks at launch and every 24 hours, No proxy selected, and no newer version for 0.1.4](assets/screenshots/mac-updates.png)

## Privacy and hardware compatibility

Monitoring data stays on your Mac. Update checks send no readings. Preferences are stored locally and network history clears from memory when you quit. Only the main app has outbound network access and read/write access to user-selected files, which it uses to check GitHub and save updates. The probe only reads hardware status.

The app and probe both use App Sandbox and Hardened Runtime. The only temporary IOKit exception is for `AppleSMCClient`. JivaWatch reads temperatures and fan speeds without changing fan settings. GPU statistics and sensors rely on undocumented interfaces, so availability varies by Mac model and macOS version. Other readings continue to work if one is unavailable.

## Build and test

With Xcode 26 or later, run these commands from the repository root. Local builds use ad hoc signing.

```bash
xcodebuild -project JivaWatch.xcodeproj -scheme JivaWatch -configuration Release -derivedDataPath .build/app build
open .build/app/Build/Products/Release/JivaWatch.app
```

To check which readings your Mac provides, run the probe. It runs in the sandbox and uses the same sampling code as the app.

```bash
xcodebuild -project MetricsProbe.xcodeproj -scheme MetricsProbe -configuration Release -derivedDataPath .build/probe build
.build/probe/Build/Products/Release/MetricsProbe.app/Contents/MacOS/MetricsProbe
```

The probe prints six lines of JSON, one per second. CPU usage and network speeds need two samples, so the first line leaves them empty. Exit code 2 means some checks were inconclusive. See standard error for details.

The [four offline regression suites](CONTRIBUTING.md#regression-commands) cover hardware decoding, monitoring logic, the update service, and update scheduling. See [Branches and releases](CONTRIBUTING.md#branches-and-releases) for on-device checks and release instructions.

## Community and license

[Open an issue](https://github.com/shizendg/JivaWatch/issues) or join the [Discord server](https://discord.gg/mHXajXZzaM) shared with Nova Retro. Click [QQ Group 1001778967](https://qm.qq.com/q/oq0zp3xZv2) in **About** to open the invitation. The copy icon on the right copies just the digits and tells you whether it succeeded.

JivaWatch uses the [Apache License 2.0](LICENSE) and has no third-party dependencies.
