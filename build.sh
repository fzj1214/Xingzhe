#!/usr/bin/env bash
# 一键构建「醒着.app」：编译（Apple 芯片原生 arm64）→ 生成图标 → 组装 .app → 本地签名 → 校验。
# 用法：./build.sh            产物 build/醒着.app
#       ./build.sh --install  另外装到 /Applications 并打开
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="醒着"
EXE="Xingzhe"
BUILD="build"
APP="$BUILD/$APP_NAME.app"
SDK="$(xcrun --show-sdk-path)"
TARGET="arm64-apple-macos14.0"

echo "== 1/4 编译（${TARGET}）"
mkdir -p "$BUILD"
swiftc -target "$TARGET" -sdk "$SDK" -parse-as-library -O -swift-version 5 \
    -o "$BUILD/$EXE" Sources/*.swift

echo "== 2/4 图标"
swift scripts/make_icon.swift "$BUILD/AppIcon.iconset" >/dev/null
iconutil -c icns "$BUILD/AppIcon.iconset" -o "$BUILD/AppIcon.icns"

echo "== 3/4 组装"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD/$EXE" "$APP/Contents/MacOS/$EXE"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp "$BUILD/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
plutil -lint "$APP/Contents/Info.plist" >/dev/null

echo "== 4/4 签名与校验"
# 本地临时签名（ad-hoc）：只给这台 Mac 自己用，不需要开发者账号
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --strict "$APP"
lipo -archs "$APP/Contents/MacOS/$EXE"
echo "完成：$APP"

if [[ "${1:-}" == "--install" ]]; then
    osascript -e "quit app \"$APP_NAME\"" >/dev/null 2>&1 || true
    sleep 1
    rm -rf "/Applications/$APP_NAME.app"
    ditto "$APP" "/Applications/$APP_NAME.app"
    open "/Applications/$APP_NAME.app"
    echo "已安装到 /Applications 并打开"
fi
