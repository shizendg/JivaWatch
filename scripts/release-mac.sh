#!/bin/bash
# 生成 GitHub Releases 用的 Mac 下载版：Developer ID 签名、苹果公证、钉入公证票据后打成 zip。
# 用法：scripts/release-mac.sh <Team ID>
# 前提：Xcode 已登录该团队所属的付费开发者账号。分发证书与公证上传都由 Xcode 用已登录账号完成，
# 本脚本不读取、也不保存任何密码或密钥。
set -euo pipefail

TEAM="${1:?用法：scripts/release-mac.sh <Team ID>}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${ROOT}/.build/release-mac"
ARCHIVE="${OUT}/JivaWatch.xcarchive"
BUNDLE_ID="cn.nodejq.jivawatch"
# 自定义 TOOLCHAINS 会让 xcodebuild 用到旧工具链，这里固定用当前 Xcode 自带的。
unset TOOLCHAINS

fail() { echo "✗ $*" >&2; exit 1; }

# 先清空输出目录：失败的运行只留下空目录，不会把上一次的产物当成新的。
rm -rf "${OUT}"
mkdir -p "${OUT}"
cd "${ROOT}"

echo "== 归档（下载版：隐藏「支持」，不接内购）"
xcodebuild archive \
  -project JivaWatch.xcodeproj -scheme JivaWatch -configuration Release \
  -destination 'generic/platform=macOS' -archivePath "${ARCHIVE}" \
  DEVELOPMENT_TEAM="${TEAM}" CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY="Apple Development" \
  'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) DIRECT_DOWNLOAD' \
  -allowProvisioningUpdates -quiet

# 判据是产物在不在、标识对不对，不看退出码。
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
  -allowProvisioningUpdates 2>&1 | tee "${OUT}/upload.log" | grep -E "error|Upload|notar" || true
grep -q "EXPORT SUCCEEDED\|Upload succeeded" "${OUT}/upload.log" || fail "上传公证失败，详见 ${OUT}/upload.log"

echo "== 等待公证完成（最长 30 分钟）"
EXPORT="${OUT}/notarized"
for attempt in $(seq 1 60); do
  if xcodebuild -exportNotarizedApp -archivePath "${ARCHIVE}" -exportPath "${EXPORT}" >"${OUT}/notarized.log" 2>&1; then
    break
  fi
  [ "${attempt}" -eq 60 ] && fail "30 分钟内未取到公证结果，详见 ${OUT}/notarized.log"
  sleep 30
done
APP="${EXPORT}/JivaWatch.app"
[ -d "${APP}" ] || fail "没有取到公证后的 JivaWatch.app"

echo "== 核对签名、公证票据与 Gatekeeper"
codesign --verify --deep --strict "${APP}"
codesign -dvv "${APP}" 2>&1 | grep -E "^Authority=Developer ID Application" || fail "不是 Developer ID 签名"
xcrun stapler validate "${APP}"
spctl --assess --type execute -vv "${APP}" 2>&1 | tee "${OUT}/spctl.log"
grep -q "source=Notarized Developer ID" "${OUT}/spctl.log" || fail "Gatekeeper 未识别为已公证"

ZIP="${OUT}/JivaWatch-${VERSION}-macOS.zip"
ditto -c -k --keepParent "${APP}" "${ZIP}"
(cd "${OUT}" && shasum -a 256 "$(basename "${ZIP}")" | tee "$(basename "${ZIP}").sha256")
echo "✓ ${ZIP}"
