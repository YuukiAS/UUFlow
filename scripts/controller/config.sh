#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swift build --target SnugCore
bin=$(swift build --show-bin-path)
swiftc -swift-version 6 -parse-as-library -I "$bin" scripts/controller/config.swift \
  Sources/Snug/App/ConfigStore.swift "$bin/SnugCore.o" -o "$work/config"
"$work/config" "$work"
