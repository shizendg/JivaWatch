#!/bin/bash
# 在 Mac 上交叉编译 Windows 绿色版：不生成安装程序，把程序与许可证打成 zip，解压即可运行。
# 用法：scripts/build-windows-portable.sh
# 前提：brew install llvm lld；rustup target add x86_64-pc-windows-msvc；cargo install cargo-xwin --locked；
# 以及 Tauri 命令行（cargo install tauri-cli --version "^2" --locked）。
# cargo-xwin 会下载微软的 C 运行库与 Windows SDK 用于链接，使用即表示接受微软对这些文件的许可条款；
# 这些文件不会打进 zip。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DESKTOP="${ROOT}/desktop"
TARGET="x86_64-pc-windows-msvc"
OUT="${ROOT}/.build/release-windows"

fail() { echo "✗ $*" >&2; exit 1; }

export PATH="$(brew --prefix llvm)/bin:$(brew --prefix lld)/bin:${HOME}/.cargo/bin:${PATH}"
for tool in cargo-xwin lld-link llvm-rc; do
  command -v "${tool}" >/dev/null || fail "缺少 ${tool}，按脚本开头的前提安装"
done

VERSION="$(sed -n 's/^version = "\(.*\)"/\1/p' "${DESKTOP}/Cargo.toml" | head -1)"
[[ -n "${VERSION}" ]] || fail "读不到 desktop/Cargo.toml 中的版本号"
NAME="JivaWatch-${VERSION}-windows-x64-portable"

# 先清空输出目录：失败的运行只留下空目录，不会把上一次的产物当成新的。
rm -rf "${OUT}"
mkdir -p "${OUT}/${NAME}"

echo "== 交叉编译 ${TARGET}（只编程序，不打安装包）"
# 用 tauri build 而不是 cargo build：前者把前端资源嵌进程序，并启用正式版的资源协议。
(cd "${DESKTOP}/src-tauri" && cargo tauri build --runner cargo-xwin --target "${TARGET}" --no-bundle)
EXE="${DESKTOP}/target/${TARGET}/release/jiva-watch.exe"
[[ -f "${EXE}" ]] || fail "没有生成 ${EXE}"

echo "== 核对程序依赖的 DLL"
# 只允许系统自带的 DLL；出现 VCRUNTIME 或 MSVCP 说明需要另装 VC++ 运行库，绿色版不能这样发。
DLLS="$(llvm-objdump -p "${EXE}" | awk '/DLL Name/ {print tolower($3)}')"
if grep -qE '^(vcruntime|msvcp)' <<<"${DLLS}"; then
  fail "程序依赖 VC++ 运行库：$(grep -E '^(vcruntime|msvcp)' <<<"${DLLS}" | tr '\n' ' ')"
fi

echo "== 打包"
cp "${EXE}" "${OUT}/${NAME}/JivaWatch.exe"
cp "${ROOT}/LICENSE" "${OUT}/${NAME}/LICENSE.txt"
cp "${DESKTOP}/THIRD-PARTY-NOTICES.txt" "${OUT}/${NAME}/THIRD-PARTY-NOTICES.txt"
(cd "${OUT}" && zip -qrX "${NAME}.zip" "${NAME}" && shasum -a 256 "${NAME}.zip" | tee "${NAME}.zip.sha256")
echo "✓ ${OUT}/${NAME}.zip"
