#!/usr/bin/env bash
# 编译界面预览程序并截图：build/preview/*.png（浅色、深色与几种典型状态）。
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build/preview
SOURCES=()
for f in Sources/*.swift; do
    [[ "$f" == "Sources/XingzheApp.swift" ]] || SOURCES+=("$f")   # 入口文件含 @main，预览程序有自己的入口
done
swiftc -target arm64-apple-macos14.0 -sdk "$(xcrun --show-sdk-path)" -swift-version 5 -D SELFTEST \
    -o build/preview-app "${SOURCES[@]}" Tests/Preview/main.swift
build/preview-app build/preview
