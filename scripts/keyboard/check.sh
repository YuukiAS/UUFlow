#!/bin/sh
# 只允许显式指定执行端源码。临时目录内重放原发布器、策略锁、助手及回报。
set -eu
cd "$(dirname "$0")/../.."
src="${1:?expected Local_Compute_Infrastructure checkout}/macos/karabiner/uu-session"
test -f "$src/auto.py"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swift build --target SnugCore
bin=$(swift build --show-bin-path)
swiftc scripts/keyboard/main.swift -I "$bin" "$bin/SnugCore.o" -o "$work/check"
mkdir "$work/wire"
"$work/check" emit "$work/wire" > "$work/frames.txt"
python3 -IB scripts/keyboard/roundtrip.py "$work" "$src"
"$work/check" check "$work/wire"
