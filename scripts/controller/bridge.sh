#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
swift build --target ControllerCore
bin=$(swift build --show-bin-path)
inc=Sources/WindowsTray/include
clang -std=c17 -Werror -I "$inc" -c scripts/controller/mock.c -o "$temp/mock.o"
swiftc -swift-version 6 -I "$inc" -I "$bin" Sources/WindowsController/main.swift "$temp/mock.o" "$bin/ControllerCore.o" -o "$temp/test"
"$temp/test" --self-test
