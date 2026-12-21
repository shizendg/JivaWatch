# 分支与发布

[English](#branches-and-releases)

JivaWatch 只维护 macOS 客户端，仅通过 [GitHub Releases](https://github.com/shizendg/JivaWatch/releases) 分发。[App/JivaWatch.xcconfig](App/JivaWatch.xcconfig) 中的 `MARKETING_VERSION` 和 `CURRENT_PROJECT_VERSION` 分别定义版本号和构建号。

## 分支与验收

1. 从已同步的 `main` 创建 `version/mac/<版本>`。可从版本分支创建短期的 `fix/<说明>` 或 `feature/<说明>`，完成后合回版本分支。纯说明文档可以直接在 `main` 维护。
2. 发版前同步远端，执行 `git merge origin/main` 将最新主线合入版本分支。核对版本、构建号、两种语言的 README 下载链接和截图。界面文案变更须同步维护 `App/Resources/` 中的九种语言。
3. 按 [README](README.md#从源码构建与测试) 构建 Release 和沙盒探针，运行[四组回归测试](#regression-commands)，完成下列真机检查。
4. 验收通过后，在 `main` 上执行 `git merge --no-ff version/mac/<版本>`。若合并改变代码或构建产物，重新构建和验收。禁止改写已推送的历史或强制推送。

### Mac 真机检查

- 核对八项读数、缺测与七项独立告警。对照深色系统菜单栏的默认白字和七色告警，网速应保留系统颜色。逐一切换九种语言检查五类设置。
- 在「菜单栏」拖动网络、用箭头移动隐藏项，重启后核对位置。「还原默认顺序」应保留显隐与提醒。在「关于」分别验证 QQ 邀请入口和复制按钮，剪贴板应只有群号数字。
- 确认更新默认直连、已选代理重启后保留、认证凭据不保留。分别检查启动、定时和手动检查，验证同版或更高版本不提示降级。用独立测试应用模拟旧版，检查新版提示、取消、校验失败和成功保存。核对 ZIP 与正式包一致，无需替换已安装应用。
- 按架构核对沙盒、强化运行时和唯一的 IOKit 例外 `AppleSMCClient`。仅主应用具有出站联网与用户选定文件读写权限，探针只采样。记录实测系统与机型。

## 发布 Mac 版

1. 在验收通过的合并后 `main` 提交上创建附注标签 `MacOS-v<版本>`，附注写明平台、版本和发布日期。先核对本地 `main` 和标签均指向该提交。已发布标签不得移动、覆盖或重打，包括 `v0.1.0` 和 `v0.1.1`。
2. 从该提交运行 [`scripts/release-mac.sh <Team ID>`](scripts/release-mac.sh)，将参数替换为团队 ID。Xcode 需已登录该团队的付费开发者账号。脚本用 Developer ID 签名，上传苹果公证并导出带票据的应用，核验版本、签名团队、公证票据及 Gatekeeper 结果。
3. 每次运行都会新建 `.build/release-mac/run.XXXXXXXX/`。按脚本打印的目录核对本轮归档、日志、`JivaWatch-<版本>-macOS.zip` 和同名 `.zip.sha256`。检查导出应用的架构和授权，解压 ZIP 验证应用可启动。脚本不创建标签或 GitHub Release。
4. 公证与出包检查通过后，推送 `main` 和附注标签，核对远端主线和标签均指向出包提交。每个版本只创建一个标题为 `v<版本>` 的 GitHub Release，绑定对应的 `MacOS-v<版本>` 标签。在 **Assets** 上传本轮 ZIP 和校验文件，说明中列出下载链接、校验文件和源码标签。最新正式版标为 `Latest`。保留已有版本、附件、校验文件和标签。
5. 匿名打开发布页，从两份 README 的直链下载 ZIP 和校验文件，核对文件名、字节内容及 SHA-256 与本地结果一致。验证通过后删除本地和远端的版本分支。

---

# Branches and releases

JivaWatch is maintained for macOS only and distributed exclusively through [GitHub Releases](https://github.com/shizendg/JivaWatch/releases). [App/JivaWatch.xcconfig](App/JivaWatch.xcconfig) defines the release version in `MARKETING_VERSION` and the build number in `CURRENT_PROJECT_VERSION`.

## Branches and testing

1. Create `version/mac/<version>` from an up-to-date `main`. Optional `fix/<topic>` and `feature/<topic>` branches start from the version branch and merge back into it. Documentation-only commits may go directly to `main`.
2. Fetch remote changes and run `git merge origin/main` on the version branch. Check the version, build number, download links, and screenshots in both READMEs. Keep all nine languages in `App/Resources/` in sync when changing interface text.
3. Follow the [README](README.en.md#build-and-test) to build Release and run the sandboxed probe. Run the [four regression suites](#regression-commands) and complete the on-device checks below.
4. Once testing passes, run `git merge --no-ff version/mac/<version>` on `main`. Repeat the build and tests if merging changes the code or build output. Never rewrite published history or force-push.

### On-device checks

- Check all eight readings, unavailable data, and seven independent alerts. Compare white text on a dark menu bar with the seven alert colors. Network speeds should retain the system text color. Check the five Settings sections in all nine languages.
- Drag Network and move hidden readings with the arrows. Restart to check the order. **Reset Order** must preserve visibility and alerts. In **About**, check the QQ invitation and the copy button separately. The clipboard should contain only the digits.
- Verify that **No proxy** is the default, an explicit choice survives a restart, and credentials do not. Test checks at launch, on a schedule, and on demand. Confirm there is no downgrade prompt. With an isolated test build reporting an older version, check the update badge, cancellation, failed verification, and saving a valid ZIP. Compare it with the published package without replacing the installed app.
- Verify App Sandbox, Hardened Runtime, and the sole IOKit exception `AppleSMCClient` on each architecture. Only the main app should have outbound network access and read/write access to user-selected files. Record the Mac model and macOS version tested.

## Releasing for Mac

1. Create an annotated `MacOS-v<version>` tag on the verified merge commit on `main`. Include the platform, version, and release date in the annotation. Verify that local `main` and the tag point to that commit. Never move, replace, or recreate published tags, including `v0.1.0` and `v0.1.1`.
2. From that commit, run [`scripts/release-mac.sh <Team ID>`](scripts/release-mac.sh) with your team ID. Sign in to Xcode with a paid developer account on that team. The script signs with Developer ID, submits the app to Apple for notarization, exports the app with its ticket, and checks the version, signing team, ticket, and Gatekeeper assessment.
3. Each run creates a fresh `.build/release-mac/run.XXXXXXXX/` directory. Use the path printed by the script to locate the archive, logs, `JivaWatch-<version>-macOS.zip`, and matching `.zip.sha256` file. Check the exported app’s architectures and entitlements. Unzip it and verify that it launches. The script leaves tagging and publication to the maintainer.
4. Once notarization and package checks pass, push `main` and the annotated tag. Verify that both point to the build commit on the remote. Create one GitHub Release titled `v<version>` for each version, attached to its `MacOS-v<version>` tag. Upload that run’s ZIP and checksum to **Assets** and include links to the download, checksum, and source tag in the release notes. Mark the newest stable version as `Latest`. Preserve existing releases, assets, checksums, and tags.
5. While signed out, check the release page and download both files from the links in each README. Compare their names, contents, and SHA-256 with the local output. After verification, delete the local and remote version branches.

## Regression commands

在 Mac 上安装 Xcode 26 或更新版本后，从仓库根目录运行以下四组离线测试。覆盖[硬件解码](Tests/HardwareMetricsTests.m)、[监控逻辑](Tests/MonitorLogicTests.swift)、[更新服务](Tests/UpdateServiceTests.swift)和[更新调度](Tests/UpdateControllerTests.swift)。

Run these four offline suites from the repository root on a Mac with Xcode 26 or later. They cover hardware decoding, monitoring logic, the update service, and update scheduling.

```bash
(
  set -e
  mkdir -p .build/native-tests

  xcrun clang -fobjc-arc -Wall -Wextra -Werror -framework Foundation -framework IOKit \
    Tests/HardwareMetricsTests.m -o .build/hardware-tests
  .build/hardware-tests

  for name in HardwareMetrics SystemMetrics NetworkMetrics; do
    xcrun clang -fobjc-arc -c "$name.m" -o ".build/native-tests/$name.o"
  done
  xcrun swiftc -swift-version 5 -import-objc-header App/MetricsBridge.h \
    App/Localization.swift App/Metrics.swift App/Settings.swift Tests/MonitorLogicTests.swift \
    .build/native-tests/*.o -framework IOKit -framework SystemConfiguration \
    -o .build/native-tests/monitor-tests
  .build/native-tests/monitor-tests

  xcrun swiftc -O -swift-version 5 -warnings-as-errors App/UpdateService.swift \
    Tests/UpdateServiceTests.swift -o .build/update-tests
  .build/update-tests

  xcrun swiftc -O -swift-version 5 -warnings-as-errors App/UpdateService.swift \
    App/UpdateController.swift Tests/UpdateControllerTests.swift -o .build/update-controller-tests
  .build/update-controller-tests
)
```

可选的联网复测会模拟本机版本 0.1.1，从 GitHub 获取最新稳定版，在内存中验证 ZIP，不执行安装。

The optional live test reports version 0.1.1 locally and verifies the latest stable GitHub ZIP in memory without installing it.

```bash
.build/update-tests --live
```
