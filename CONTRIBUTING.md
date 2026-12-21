# 分支与发布

[English](#branches-and-releases)

JivaWatch 只维护 macOS 客户端，仅通过 [GitHub Releases](https://github.com/shizendg/JivaWatch/releases) 分发。[App/JivaWatch.xcconfig](App/JivaWatch.xcconfig) 中的 `MARKETING_VERSION` 和 `CURRENT_PROJECT_VERSION` 分别定义版本号和构建号。

## 分支与验收

1. 从已同步的 `main` 创建 `version/mac/<版本>`。可从版本分支创建短期的 `fix/<说明>` 或 `feature/<说明>`，完成后合回版本分支。纯说明文档可以直接在 `main` 维护。
2. 发版前同步远端，执行 `git merge origin/main` 将最新主线合入版本分支。核对版本、构建号、两种语言的 README 下载链接和截图。界面文案变更须同步维护 `App/Resources/` 中的九种语言。
3. 按 [README](README.md#从源码构建与测试) 构建 Release，运行两组回归测试和沙盒探针。在 Mac 真机核对八项监控、缺测处理、七项告警和四个设置分类。确认主应用和探针保留沙盒与强化运行时，IOKit 例外仅含 `AppleSMCClient`。
4. 验收通过后，在 `main` 上执行 `git merge --no-ff version/mac/<版本>`。若合并改变代码或构建产物，重新构建和验收。禁止改写已推送的历史或强制推送。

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
3. Follow the [README](README.en.md#build-and-test) to build Release, run both regression suites, and run the sandboxed probe. On a physical Mac, check all eight readings, unavailable data, seven alert rules, and four Settings sections. Verify App Sandbox and Hardened Runtime on both targets. The only IOKit exception should be `AppleSMCClient`.
4. Once testing passes, run `git merge --no-ff version/mac/<version>` on `main`. Repeat the build and tests if merging changes the code or build output. Never rewrite published history or force-push.

## Releasing for Mac

1. Create an annotated `MacOS-v<version>` tag on the verified merge commit on `main`. Include the platform, version, and release date in the annotation. Verify that local `main` and the tag point to that commit. Never move, replace, or recreate published tags, including `v0.1.0` and `v0.1.1`.
2. From that commit, run [`scripts/release-mac.sh <Team ID>`](scripts/release-mac.sh) with your team ID. Sign in to Xcode with a paid developer account on that team. The script signs with Developer ID, submits the app to Apple for notarization, exports the app with its ticket, and checks the version, signing team, ticket, and Gatekeeper assessment.
3. Each run creates a fresh `.build/release-mac/run.XXXXXXXX/` directory. Use the path printed by the script to locate the archive, logs, `JivaWatch-<version>-macOS.zip`, and matching `.zip.sha256` file. Check the exported app’s architectures and entitlements. Unzip it and verify that it launches. The script leaves tagging and publication to the maintainer.
4. Once notarization and package checks pass, push `main` and the annotated tag. Verify that both point to the build commit on the remote. Create one GitHub Release titled `v<version>` for each version, attached to its `MacOS-v<version>` tag. Upload that run’s ZIP and checksum to **Assets** and include links to the download, checksum, and source tag in the release notes. Mark the newest stable version as `Latest`. Preserve existing releases, assets, checksums, and tags.
5. While signed out, check the release page and download both files from the links in each README. Compare their names, contents, and SHA-256 with the local output. After verification, delete the local and remote version branches.
