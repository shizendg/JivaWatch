# 分支与发布

[English](#branches-and-releases)

JivaWatch 只维护 macOS 客户端。版本号和构建号由 [App/JivaWatch.xcconfig](App/JivaWatch.xcconfig) 中的 `MARKETING_VERSION` 和 `CURRENT_PROJECT_VERSION` 定义。

## 分支

- `main` 只接收已验证的稳定代码。只改说明文档的提交可直接进 `main`。
- 从 `main` 创建 `version/mac/<版本>`。需要短期分支时，从该版本分支创建 `fix/<说明>` 或 `feature/<说明>`，完成后合回版本分支。
- 合入前先用 `git merge origin/main` 同步最新主线。在 Mac 真机上构建并验收，合并引起代码或产物变化时重新构建和验收。
- 验收通过后，在 `main` 上执行 `git merge --no-ff version/mac/<版本>`。禁止改写已推送的历史或强制推送。

## 发布 Mac 版

1. 在合并后的 `main` 提交上创建附注标签 `MacOS-v<版本>`，附注写明平台、版本和发布日期。从同一提交运行 `scripts/release-mac.sh <Team ID>` 生成已签名并公证的 ZIP 和同名 `.sha256` 文件。
2. 在 [Releases](https://github.com/shizendg/JivaWatch/releases) 按版本号查找或创建标题为 `v<版本>` 的发布页，将这两个文件上传到 **Assets**。每个版本号只建一页，保留已有附件、校验值和标签。`Latest` 始终指向最新版本。
3. 发布说明列出下载链接、校验文件和源码标签。中英文 README 同步指向最新正式版，直链使用对应发布页绑定的标签。
4. 匿名打开发布页，检查附件列表，从 README 链接下载 ZIP 和校验文件，核对文件名及 SHA-256 与本地出包结果一致。发布后删除本地和远端的版本分支。

已推送的标签不得移动、覆盖或重打，包括 `v0.1.0` 和 `v0.1.1`。

---

# Branches and releases

JivaWatch is maintained for macOS only. [App/JivaWatch.xcconfig](App/JivaWatch.xcconfig) defines the release version in `MARKETING_VERSION` and the build number in `CURRENT_PROJECT_VERSION`.

## Branches

- Keep `main` stable and tested. Documentation-only commits may go directly to `main`.
- Create `version/mac/<version>` from `main`. Optional `fix/<topic>` and `feature/<topic>` branches start from the version branch and merge back into it.
- Merge the latest `origin/main` into the version branch. Build and test on a physical Mac. Repeat these checks if a merge changes the code or build output.
- After testing passes, run `git merge --no-ff version/mac/<version>` on `main`. Never rewrite published history or force-push.

## Releasing for Mac

1. Create an annotated `MacOS-v<version>` tag on the merged `main` commit. Include the platform, version and release date in the message. Run `scripts/release-mac.sh <Team ID>` from that commit to produce the signed, notarized ZIP and its matching `.sha256` file.
2. Find or create the [release](https://github.com/shizendg/JivaWatch/releases) titled `v<version>` and upload both files to **Assets**. Use one page per version. Preserve existing files, checksums and tags. Keep `Latest` on the newest version.
3. List the download, checksum and source tag in the release notes. Update both READMEs with direct links to the latest stable release using the tag attached to that page.
4. While signed out, check the release assets and download the ZIP and checksum from the README links. Compare the filenames and SHA-256 with the local build. Delete the local and remote version branches after release.

Never move, replace or recreate published tags, including `v0.1.0` and `v0.1.1`.
