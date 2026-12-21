# 分支与发布

[English](#branches-and-releases)

Mac、Windows、Linux 三个平台在不同电脑上并行开发，分别验收和出包。同一版本的下载集中在一个 GitHub Release。

## 分支

| 分支 | 用途 |
|---|---|
| `main` | 已验证的稳定代码。正式发布标签只打在 `main` 上 |
| `version/<平台>/<版本>` | 某个平台某个版本的开发线，平台名为 `mac`、`windows`、`linux`，如 `version/windows/0.1.0`。从 `main` 拉出，在该平台真机验收通过后合入 `main` |
| `fix/<说明>`、`feature/<说明>` | 可选的短分支，从所在的平台分支拉出，完成后合回该平台分支 |

- 平台的版本号各自独立，不要求三个平台相同。版本号写在 Mac 的 Xcode 工程或 `desktop/` 的 `Cargo.toml` 与 `tauri.conf.json` 中。
- 只改说明文档、不改代码与构建配置的提交，可以直接提交到 `main`。
- 禁止改写已推送的历史，禁止强制推送。

## 共用代码

`desktop/` 由 Windows 与 Linux 共用。

- 平台专属代码放在 `#[cfg(target_os = "...")]` 隔开的文件中（如 `crates/monitor-core/src/platform/`），在各自的平台分支上修改。
- 共用文件（`crates/monitor-core` 中平台目录以外的部分、`src-tauri/src` 中不分平台的代码、`ui/`、`Cargo.toml`、`Cargo.lock`、`tauri.conf.json`）同一时间只由一个平台分支修改。改完推送后，另一个平台分支用 `git merge` 合入这条分支并重跑测试；不用 cherry-pick 复制提交，以免出现两份不同的共用代码。
- `main` 前进后（例如另一个平台发布），平台分支用 `git merge origin/main` 同步。

## 合入 main 与发布

1. 先把最新的 `origin/main` 合入平台分支。如果合并改变了代码，原来的验收结论作废，要重新构建并验收。
2. 验收通过后，在 `main` 上执行 `git merge --no-ff version/<平台>/<版本>`。
3. 在合并后的 `main` 提交上打附注标签，用这个提交出包。标签格式为 `<平台>-v<版本>`，平台名为 `MacOS`、`Windows`、`Linux`，例如 `Windows-v0.1.0`、`Linux-v0.1.0`、`MacOS-v0.1.2`。附注中写明平台、版本和发布日期。
4. 在 [Releases](https://github.com/shizendg/JivaWatch/releases) 中查找标题为 `v<版本>` 的发布页。每个版本号只建一个 Release，首个平台创建，后续平台复用。按版本号选页，不能依赖 `Latest`。
5. 把本平台的发行包和同名 `.sha256` 文件追加到该页的 **Assets**。保留已有附件、校验值和标签。给旧版本补包时，保持 `Latest` 指向最新版。
6. 在发布说明中按平台列出下载链接、校验文件和源码标签。中英文 README 分别列出各平台的最新正式版。下载直链使用对应发布页绑定的标签。GitHub 自动生成的 `Source code` 只对应该标签。例如，[v0.1.0 的 Windows 绿色 ZIP](https://github.com/shizendg/JivaWatch/releases/download/v0.1.0/JivaWatch-0.1.0-windows-x64-portable.zip) 的下载地址含 `v0.1.0`，源码标签为 [Windows-v0.1.0](https://github.com/shizendg/JivaWatch/tree/Windows-v0.1.0)。
7. 匿名打开该版本页，确认原有附件齐全。从 **Assets** 下载新增的发行包和校验文件，核对文件名和 SHA-256 与本地出包结果一致。检查 README 的下载链接是否与对应版本的附件地址一致。
8. 发布后删除本地和远端的平台分支，发布点由标签保留。

已推送的标签不得移动、覆盖或重打。`v0.1.0`、`v0.1.1` 是采用本规则之前的 Mac 版标签，保持不变。

---

# Branches and releases

The Mac, Windows and Linux versions are developed, tested and built independently. All platforms share a single GitHub Release for each version.

## Branches

| Branch | Purpose |
|---|---|
| `main` | Tested, stable code. Release tags go only on `main` |
| `version/<platform>/<version>` | Development line for one platform's version; platform is `mac`, `windows` or `linux`, e.g. `version/windows/0.1.0`. Branched from `main`; merged back after testing on real devices |
| `fix/<topic>`, `feature/<topic>` | Optional short branches off a platform branch, merged back into it |

- Each platform has its own version number.
- Commits that only change documentation, not code or build configuration, may go straight to `main`.
- Never rewrite pushed history or force-push.

## Shared code

`desktop/` is shared by Windows and Linux. Platform-only code lives in files isolated by `#[cfg(target_os = "...")]` and is changed on that platform's branch. Shared files (everything outside the platform directories, `ui/`, `Cargo.toml`, `Cargo.lock`, `tauri.conf.json`) are changed by one platform branch at a time; the other branch then merges it with `git merge` and reruns the tests. Don't cherry-pick shared changes. When `main` moves, merge `origin/main` into platform branches.

## Merging and releasing

1. Merge the latest `origin/main` into the platform branch. If that changes code, rebuild and retest.
2. After testing passes, run `git merge --no-ff version/<platform>/<version>` on `main`.
3. Put an annotated tag `<Platform>-v<version>` (`MacOS`, `Windows`, `Linux`, e.g. `Windows-v0.1.0`) on the merged `main` commit and build the release from that commit. Include the platform, version and release date in the tag message.
4. Look for `v<version>` under [Releases](https://github.com/shizendg/JivaWatch/releases). Use one release per version. The first platform creates the page and subsequent platforms reuse it. Select by version number, even when another release is marked `Latest`.
5. Add the platform package and its matching `.sha256` file to **Assets**. Preserve existing files, checksums and tags. When adding files to an older version, keep `Latest` on the newest release.
6. List each platform’s download, checksum file and source tag in the release notes. Keep both READMEs on the latest stable version for each platform. Use the tag attached to the corresponding release for direct downloads. GitHub’s automatic `Source code` archives cover only that tag. For example, the [Windows portable ZIP for v0.1.0](https://github.com/shizendg/JivaWatch/releases/download/v0.1.0/JivaWatch-0.1.0-windows-x64-portable.zip) is hosted under `v0.1.0`. Its source is tagged [Windows-v0.1.0](https://github.com/shizendg/JivaWatch/tree/Windows-v0.1.0).
7. Open the release page while signed out and check that all platforms’ files are present. Download the new package and checksum file from **Assets** and verify the filename and SHA-256 against the local build. Check that the README links match the asset URLs for the listed versions.
8. Delete the platform branch locally and on the remote. The tag records the release commit.

Pushed tags are never moved or recreated. `v0.1.0` and `v0.1.1` are earlier Mac tags and stay as they are.
