#!/bin/zsh
# Mac 侧只校验 Win32 对象与 Swift 接口，不能代替 Windows 链接或运行。
set -euo pipefail
cd "${0:A:h}/../.."
export ZIG_GLOBAL_CACHE_DIR="$PWD/build/.R05-cross-cache"
export ZIG_LOCAL_CACHE_DIR="$ZIG_GLOBAL_CACHE_DIR/local"
mkdir -p "$ZIG_LOCAL_CACHE_DIR"
"$1" cc -target x86_64-windows-gnu -std=c17 -Wall -Wextra -Werror -ISources/WindowsTray/include \
    -c Sources/WindowsTray/tray.c -o build/WindowsTray.obj
file build/WindowsTray.obj
swift build --target ControllerCore
swiftc -swift-version 6 -typecheck -I "$(swift build --show-bin-path)" -I Sources/WindowsTray/include Sources/WindowsController/main.swift
