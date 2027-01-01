#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
name="TwinDial-$version-macos-arm64"
mkdir -p .build/image .build/release
ditto -x -k .build/TwinDial.zip .build/image
verifydir=$(mktemp -d)
cp .build/TwinDial.zip "$verifydir/"
bash Tools/Update.sh "$verifydir" "$version" check
rm -rf "$verifydir"
swift Tools/DiskArt.swift
python3 -m venv .build/packager
.build/packager/bin/pip install --disable-pip-version-check dmgbuild==1.6.7
dmg=".build/release/$name.dmg"
.build/packager/bin/dmgbuild -s Tools/DiskImage.py TwinDial "$dmg"
hdiutil verify "$dmg"
mount=$(mktemp -d)
hdiutil attach -nobrowse -readonly -mountpoint "$mount" "$dmg"
trap 'hdiutil detach "$mount"; rmdir "$mount"' EXIT
test "$(readlink "$mount/Applications")" = /Applications
test -s "$mount/.DS_Store"
test -x "$mount/TwinDial.app/Contents/MacOS/TwinDial"
codesign --verify --deep --strict "$mount/TwinDial.app"
cmp .build/image/TwinDial.app/Contents/MacOS/TwinDial "$mount/TwinDial.app/Contents/MacOS/TwinDial"
cp .build/TwinDial.zip ".build/release/$name.zip"
(cd .build/release && for file in "$name.dmg" "$name.zip"; do shasum -a 256 "$file" > "$file.sha256"; done)
