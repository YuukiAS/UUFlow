#!/bin/zsh
# 只处理构建产物和本次临时沙盒，禁止传入任何安装目录。
set -euo pipefail
cd "${0:A:h}/../.."
source scripts/install_transaction.zsh
src=build/UUFlow.app
dst="build/UUFlow Trial.app"
[[ ! -e "$dst" && ! -L "$dst" ]] || exit 2
uuflow_verify_candidate "$src"
codesign --verify --strict --deep "$src"
archs="$(lipo -archs "$src/Contents/MacOS/UUFlow")"
[[ " $archs " == *" arm64 "* && " $archs " == *" x86_64 "* ]]
work=$(mktemp -d build/.trial.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
trial="$work/UUFlow Trial.app"
ditto "$src" "$trial"
plist="$trial/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string com.yuukias.uuflow.trial "$plist"
for field in CFBundleDisplayName CFBundleName; do
    plutil -replace "$field" -string "UUFlow 键盘试用" "$plist"
done
codesign --force --sign - --identifier com.yuukias.uuflow.trial "$trial"
codesign --verify --strict --deep "$trial"
[[ $(plutil -extract CFBundleIdentifier raw -o - "$plist") == com.yuukias.uuflow.trial ]]
"$trial/Contents/MacOS/UUFlow" --self-test
# 构造前一版占位，测试真实安装事务回滚。绝不读取已安装 App。
apps="$work/apps"
mkdir -p "$apps/UUFlow.app"
touch "$apps/UUFlow.app/previous"
uuflow_prepare_install "$src" "$apps"
uuflow_verify_candidate "$UUFLOW_INSTALL_TARGET"
codesign --verify --deep --strict "$UUFLOW_INSTALL_TARGET"
uuflow_rollback_install
[[ -f "$apps/UUFlow.app/previous" && ! -e "$apps/UUFlow.app/Contents" ]]
mv "$trial" "$dst"
print -r -- "$dst"
