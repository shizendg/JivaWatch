#!/bin/bash
# 生成 GitHub Releases 用的 Mac 下载版：Developer ID 签名、苹果公证、钉入公证票据后打成 zip。
# 用法：scripts/release-mac.sh <Team ID>
# 前提：Xcode 已登录该团队所属的付费开发者账号。分发证书与公证上传都由 Xcode 用已登录账号完成，
# 本脚本不读取、也不保存任何密码或密钥。
set -euo pipefail

TEAM="${1:?用法：scripts/release-mac.sh <Team ID>}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUNDLE_ID="cn.nodejq.jivawatch"
# 自定义 TOOLCHAINS 会让 xcodebuild 用到旧工具链，这里固定用当前 Xcode 自带的。
unset TOOLCHAINS

fail() { echo "✗ $*" >&2; exit 1; }

# 每次都用新目录，包括失败的归档和日志也保留，避免重试时误用旧包。
cd "${ROOT}"
mkdir -p "${ROOT}/.build/release-mac"
OUT="$(mktemp -d "${ROOT}/.build/release-mac/run.XXXXXXXX")"
ARCHIVE="${OUT}/JivaWatch.xcarchive"
echo "== 本轮产物目录 ${OUT}"

echo "== 归档 GitHub 发布版"
xcodebuild archive \
  -project JivaWatch.xcodeproj -scheme JivaWatch -configuration Release \
  -destination 'generic/platform=macOS' -archivePath "${ARCHIVE}" \
  DEVELOPMENT_TEAM="${TEAM}" CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY="Apple Development" \
  -allowProvisioningUpdates -quiet 2>&1 | tee "${OUT}/archive.log"

# 归档命令成功后再核对产物，后续导出须保持相同身份和版本。
APP_IN_ARCHIVE="${ARCHIVE}/Products/Applications/JivaWatch.app"
[ -d "${APP_IN_ARCHIVE}" ] || fail "归档里没有 JivaWatch.app"
ACTUAL_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "${APP_IN_ARCHIVE}/Contents/Info.plist")"
[ "${ACTUAL_ID}" = "${BUNDLE_ID}" ] || fail "Bundle ID 是 ${ACTUAL_ID}，应为 ${BUNDLE_ID}"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${APP_IN_ARCHIVE}/Contents/Info.plist")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "${APP_IN_ARCHIVE}/Contents/Info.plist")"
echo "   版本 ${VERSION}（${BUILD}）"

echo "== 以 Developer ID 签名并上传公证"
cat > "${OUT}/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>developer-id</string>
  <key>destination</key><string>upload</string>
  <key>signingStyle</key><string>automatic</string>
  <key>teamID</key><string>${TEAM}</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
PLIST
xcodebuild -exportArchive -archivePath "${ARCHIVE}" \
  -exportOptionsPlist "${OUT}/ExportOptions.plist" -exportPath "${OUT}/upload" \
  -allowProvisioningUpdates 2>&1 | tee "${OUT}/upload.log"
grep -Eq 'EXPORT SUCCEEDED|Upload succeeded' "${OUT}/upload.log" || fail "未确认上传成功，详见 ${OUT}/upload.log"

echo "== 等待公证完成（最多查询 60 次）"
EXPORT="${OUT}/notarized"
for ((attempt = 1; attempt <= 60; attempt++)); do
  echo "== 第 ${attempt} 次查询公证结果"
  if xcodebuild -exportNotarizedApp -archivePath "${ARCHIVE}" -exportPath "${EXPORT}" 2>&1 | tee -a "${OUT}/notarized.log"; then
    break
  fi
  [ "${attempt}" -eq 60 ] && fail "未取到公证结果，详见 ${OUT}/notarized.log"
  sleep 30
done
APP="${EXPORT}/JivaWatch.app"
[ -d "${APP}" ] || fail "没有取到公证后的 JivaWatch.app"
INFO="${APP}/Contents/Info.plist"
[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "${INFO}")" = "${BUNDLE_ID}" ] || fail "公证后 Bundle ID 与归档不一致"
[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${INFO}")" = "${VERSION}" ] || fail "公证后版本号与归档不一致"
[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "${INFO}")" = "${BUILD}" ] || fail "公证后构建号与归档不一致"

echo "== 核对签名、公证票据与 Gatekeeper"
codesign --verify --deep --strict "${APP}"
codesign -dvv "${APP}" 2>&1 | tee "${OUT}/signature.log"
grep -q "^Authority=Developer ID Application:" "${OUT}/signature.log" || fail "不是 Developer ID 签名"
grep -Fxq "TeamIdentifier=${TEAM}" "${OUT}/signature.log" || fail "签名团队与归档不一致"
xcrun stapler validate "${APP}"
spctl --assess --type execute -vv "${APP}" 2>&1 | tee "${OUT}/spctl.log"
grep -q "source=Notarized Developer ID" "${OUT}/spctl.log" || fail "Gatekeeper 未识别为已公证"

ZIP="${OUT}/JivaWatch-${VERSION}-macOS.zip"
ditto -c -k --keepParent "${APP}" "${ZIP}"
(cd "${OUT}" && shasum -a 256 "$(basename "${ZIP}")" | tee "$(basename "${ZIP}").sha256")
echo "✓ ${ZIP}"
echo "✓ ${ZIP}.sha256"
