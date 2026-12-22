#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swift build --target ControllerCore >&2
bin=$(swift build --show-bin-path)
swiftc -swift-version 6 -I "$bin" scripts/controller/parity.swift "$bin/ControllerCore.o" -o "$work/parity"
"$work/parity" Tests/ControllerContract "$@"
