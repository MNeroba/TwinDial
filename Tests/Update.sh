#!/bin/bash
# Test the installed helper on disposable copies without launching an app or using /Applications.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export HOME="$work/home"
export TEST_APPS="$work/Applications"
mkdir -p "$HOME" "$TEST_APPS" "$work/staged"
ditto -x -k .build/TwinDial.zip "$TEST_APPS"
app="$TEST_APPS/TwinDial.app"
if plutil -extract NSBluetoothAlwaysUsageDescription raw "$app/Contents/Info.plist" >/dev/null 2>&1; then
    echo "Unexpected Bluetooth scanning permission" >&2
    exit 1
fi
otool -L "$app/Contents/MacOS/TwinDial" > "$work/frameworks"
if grep -Eq '/(CoreBluetooth|IOBluetooth)\.framework/' "$work/frameworks"; then
    echo "Unexpected Bluetooth scanning framework" >&2
    exit 1
fi
echo "No Bluetooth scanning permission or direct scanning dependencies"
cp .build/TwinDial.zip "$work/staged/"
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
sed 's@/Applications@$TEST_APPS@g' Tools/Update.sh > "$work/update"
# Quote the two paths that are outside of [[ ... ]].
sed -i '' 's@mktemp -d \$TEST_APPS/.TwinDial.XXXXXXXX@mktemp -d "$TEST_APPS/.TwinDial.XXXXXXXX"@' "$work/update"
if grep -q '/Applications' "$work/update"; then exit 1; fi
bash "$work/update" "$work/staged" "$version" check
bash "$work/update" "$work/staged" "$version" 2147483647 quit
codesign --verify --deep --strict "$TEST_APPS/TwinDial.app"
unzip -tq "$HOME/Library/Application Support/TwinDial/Previous.zip"
mkdir -p "$work/staged"
cp .build/TwinDial.zip "$work/staged/"
if bash "$work/update" "$work/staged" 0.0.0 check; then exit 1; fi
echo 'Update install, previous version backup and version mismatch checks passed'
