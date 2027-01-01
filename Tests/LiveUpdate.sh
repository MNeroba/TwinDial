#!/bin/bash
# Exercise the public release channel in an isolated installation, without launching either app.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export HOME="$work/home" TEST_APPS="$work/Applications"
mkdir -p "$HOME" "$TEST_APPS" "$work/staged"
baseline=${2:-0.5.0}
case "$baseline" in
    0.5.0) digest=735affa3648741a523985f21c6c26cf0d035e1976b722220352618a37ced2ba8 ;;
    0.7.1) digest=ee3d3f1b0dee8b5d99fd601e91e67158f51cc9ef8925a5caaf6c4431c3c33813 ;;
    0.7.0) digest=17d61b8ce26c68567093c361f8612d122f433ff52d48c351f40f5269200ecb4d ;;
    0.6.4) digest=b82d9bc3cbd8cc3cd0698220c0bc677f00c5aea87387ab0ead3ebb6554350f2b ;;
    0.6.3) digest=a45a64ca0c1e5c0a28b7250179ba4720772c6ee19277f370e6992d55fa783616 ;;
    0.6.2) digest=c8414c1062569d6eb42b33dec8f4ef64a812d2f68451efb6148a2ddd4f23c5eb ;;
    0.6.1) digest=4a713d421338c68f98d8369f7e384b6d9812bc8e9dacf50a799666f15d13045c ;;
    0.6.0) digest=b01a5923f502e44cd51501455c82c5cd4af955819a1401bf50e8e52cadb94a49 ;;
    0.5.1) digest=725c6a12e15a64a6accb4e70b745cc0b3a4d3e7d70711382f5b7c4f9590436e5 ;;
    *) exit 2 ;;
esac
curl --fail --silent --show-error --location --retry 3 --max-time 60 \
    "https://github.com/MNeroba/TwinDial/releases/download/v$baseline/TwinDial-$baseline-macos-arm64.zip" -o "$work/base.zip"
(cd "$work" && echo "$digest  base.zip" | shasum -a 256 -c -)
ditto -x -k "$work/base.zip" "$TEST_APPS"
app="$TEST_APPS/TwinDial.app"
codesign --verify --deep --strict "$app"
# A unique preference domain prevents the check from reading or writing user settings.
cp "$app/Contents/Info.plist" "$work/Info.plist"
plutil -replace CFBundleIdentifier -string "lv.mneroba.LiveUpdate.$(uuidgen)" "$work/Info.plist"
updater=Sources/Updater.swift
if [[ "$baseline" == 0.6.1 || "$baseline" == 0.6.2 || "$baseline" == 0.6.3 || "$baseline" == 0.6.4 || "$baseline" == 0.7.0 || "$baseline" == 0.7.1 ]]; then
    # Use the local source only while byte-identical to the released updater.
    source_digest=5f4b79e56bfd41ba568cc8939f5cd4924fa1149e881169abd5c22b204a6cf677
    if [[ "$(shasum -a 256 "$updater" | cut -d ' ' -f1)" != "$source_digest" ]]; then
        updater="$work/Updater.swift"
        curl -fsSL --retry 3 --max-time 45 \
            https://raw.githubusercontent.com/MNeroba/TwinDial/0d5734cf3898e1f5fd922b8334d8c7664918a89e/Sources/Updater.swift -o "$updater"
    fi
    echo "$source_digest  $updater" | shasum -a 256 -c -
    echo "Using the original $baseline updater and bundled installer"
elif [[ "$baseline" == 0.6.0 ]]; then
    updater="$work/Updater.swift"
    curl -fsSL --retry 3 --max-time 45 \
        https://raw.githubusercontent.com/MNeroba/TwinDial/6bf3b58d3ecd67ebbe5e1f658d853be74bf7fc2f/Sources/Updater.swift -o "$updater"
    echo "128632b54a111f7ee5d836fd3e665e7da21c08ccfd5fd98e4bb16636a260971a  $updater" | shasum -a 256 -c -
    echo 'Using the original 0.6.0 updater and bundled installer'
fi
swiftc -parse-as-library -swift-version 6 Sources/Language.swift "$updater" Tests/LiveUpdate.swift \
    -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$work/Info.plist" -o "$work/check"
(cd "$work" && ./check "${1:-}" "$baseline")
unset GH_TOKEN
version=$(cat "$work/version")
# Use the helper shipped inside the pinned baseline, redirecting its installation path.
sed 's@/Applications@$TEST_APPS@g' "$app/Contents/Resources/Update.sh" > "$work/update"
sed -i '' 's@mktemp -d \$TEST_APPS/.TwinDial.XXXXXXXX@mktemp -d "$TEST_APPS/.TwinDial.XXXXXXXX"@' "$work/update"
if grep -q '/Applications' "$work/update"; then exit 1; fi
bash "$work/update" "$work/staged" "$version" check
bash "$work/update" "$work/staged" "$version" 2147483647 quit
ditto -x -k "$HOME/Library/Application Support/TwinDial/Previous.zip" "$work/backup"
for copy in "$app" "$work/backup/TwinDial.app"; do codesign --verify --deep --strict "$copy"; done
test "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" = "$version"
test "$(plutil -extract CFBundleShortVersionString raw "$work/backup/TwinDial.app/Contents/Info.plist")" = "$baseline"
echo "Installed $version on quit and verified the signed $baseline backup"
