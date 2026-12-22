#!/bin/zsh
# 以已封好的同版本主程序为资源模板，另建限次试验包。绝不替换主程序和 /Applications。
set -euo pipefail
cd "${0:A:h}/../.."
source scripts/install_transaction.zsh
sourceApp=build/UUFlow.app
uuflow_verify_candidate "$sourceApp"
codesign --verify --strict --deep "$sourceApp"
[[ $(plutil -extract CFBundleVersion raw -o - "$sourceApp/Contents/Info.plist") == "$(<VERSION)" ]]
output=$(mktemp -d build/Pilot.XXXXXXXX)
mkdir "$output/Controller" "$output/Receiver"
controller="$output/Controller/UUFlow.app"
receiver="$output/Receiver/UUFlow.app"
args=(-c release --arch arm64 --arch x86_64)
swift build "$args[@]" --product UUFlowController
swift build "$args[@]" --product Snug
bin=$(swift build "$args[@]" --show-bin-path)
ditto "$sourceApp" "$receiver"
cp "$bin/Snug" "$receiver/Contents/MacOS/UUFlow"
plutil -insert UUFlowReceiverTrial -bool YES "$receiver/Contents/Info.plist"
mkdir -p "$controller/Contents/"{MacOS,Resources}
cp "$bin/UUFlowController" "$controller/Contents/MacOS/"
cp Assets/AppIcon/{I1-host.svg,AppIcon.icns} "$controller/Contents/Resources/"
plist="$controller/Contents/Info.plist"
cp "$sourceApp/Contents/Info.plist" "$plist"
plutil -replace CFBundleIdentifier -string com.yuukias.uuflow.controller "$plist"
plutil -replace CFBundleExecutable -string UUFlowController "$plist"
for field in CFBundleName CFBundleDisplayName; do
    plutil -replace "$field" -string "UUFlow" "$plist"
done
for app in "$controller" "$receiver"; do
    plist="$app/Contents/Info.plist"
    exe=$(plutil -extract CFBundleExecutable raw -o - "$plist")
    bundle=$(plutil -extract CFBundleIdentifier raw -o - "$plist")
    archs=$(lipo -archs "$app/Contents/MacOS/$exe")
    [[ " $archs " == *" arm64 "* && " $archs " == *" x86_64 "* ]]
    codesign --force --sign - --identifier "$bundle" "$app"
    codesign --verify --strict --deep "$app"
done
[[ $(plutil -extract UUFlowReceiverTrial raw -o - "$receiver/Contents/Info.plist") == true ]]
"$controller/Contents/MacOS/UUFlowController" --self-test "$output/panel"
"$receiver/Contents/MacOS/UUFlow" --render-menu "$output/menu"
print -r -- "$output"
