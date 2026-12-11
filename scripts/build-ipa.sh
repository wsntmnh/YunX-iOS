#!/bin/bash
# build-ipa.sh — build 云析 YunX-iOS (single app target) unsigned and
# package it as an unsigned IPA.
#
# Usage: bash scripts/build-ipa.sh  (run from the repo root)
# Output: build/YunX-iOS-unsigned.ipa
set -euo pipefail

cd "$(dirname "$0")/.."

echo "=== Build unit tests (compile check; no simulator on this runner) ==="
mkdir -p build
if ! xcodebuild build-for-testing -project YunX.xcodeproj \
  -scheme YunX \
  -configuration Debug \
  -sdk iphoneos \
  -derivedDataPath build/dd-test \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  > build/test-build.log 2>&1; then
  echo "❌ 测试编译失败，错误如下："
  grep -B3 -A8 -E "error:" build/test-build.log | head -150
  exit 1
fi
tail -5 build/test-build.log

echo "=== Build (unsigned app bundle, Release) ==="
xcodebuild -project YunX.xcodeproj \
  -scheme YunX \
  -configuration Release \
  -sdk iphoneos \
  -derivedDataPath build/dd \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build

echo "=== Package Payload ==="
APP_PATH="build/dd/Build/Products/Release-iphoneos/YunX.app"
if [ ! -d "$APP_PATH" ]; then
  echo "❌ 找不到 $APP_PATH"
  exit 1
fi
mkdir -p build/Payload
rm -rf build/Payload/YunX.app
cp -R "$APP_PATH" build/Payload/
# Xcode 26 的生成式 Info.plist 会丢掉 UIFileSharingEnabled（同项目的
# LSSupportsOpeningDocumentsInPlace 能正常生成），这里用 plutil 补回，
# 保持二进制格式不变，让下载文件能在“文件”App 和访达文件共享里看到。
/usr/bin/plutil -insert UIFileSharingEnabled -bool YES build/Payload/YunX.app/Info.plist
cd build
rm -f YunX-iOS-unsigned.ipa
zip -qr YunX-iOS-unsigned.ipa Payload
ls -lh YunX-iOS-unsigned.ipa
echo "✅ build/YunX-iOS-unsigned.ipa"
