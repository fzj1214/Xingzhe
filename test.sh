#!/usr/bin/env bash
# 编译并运行自检：核心源码（不含界面与入口）+ Tests/main.swift。
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
CORE=(Sources/AwakeController.swift Sources/LidSleep.swift Sources/LoginItem.swift
      Sources/PowerAssertion.swift Sources/PowerSource.swift Sources/Shell.swift Sources/TimeText.swift)
swiftc -target arm64-apple-macos14.0 -sdk "$(xcrun --show-sdk-path)" -swift-version 5 -D SELFTEST \
    -o build/selftest "${CORE[@]}" Tests/main.swift
build/selftest
