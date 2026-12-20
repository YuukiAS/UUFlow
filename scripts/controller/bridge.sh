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
printf '%s\n' '{"controlling":true,"deviceId":"fixture","label":"A","window":"A","executable":"example","focusClass":"Example"}' > "$temp/profile"
UUFLOW_PILOT=1234 UUFLOW_CONTROLLER_PROFILE="$temp/profile" "$temp/test"
UUFLOW_PILOT=1234 UUFLOW_CONTROLLER_PROFILE="$temp/profile" UF_EXPECT_PILOT=1 "$temp/test" --pilot
UUFLOW_PILOT=1111 UUFLOW_CONTROLLER_PROFILE="$temp/profile" "$temp/test" --pilot
