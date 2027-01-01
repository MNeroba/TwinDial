#!/bin/bash
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
work=$1
version=$2
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
[[ -d "$work" && ! -L "$work" && -O "$work" ]] || exit 1
verify() {
    local app=$1
    [[ -d "$app" && ! -L "$app" && -x "$app/Contents/MacOS/TwinDial" ]] || return 1
    [[ -z "$(find "$app" -type l -print -quit)" ]] || return 1
    [[ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" == lv.mneroba.TwinDial ]] || return 1
    [[ "$(plutil -extract CFBundleExecutable raw "$app/Contents/Info.plist")" == TwinDial ]] || return 1
    [[ "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" == "$version" ]] || return 1
    codesign --verify --deep --strict "$app"
}
if [[ "$3" == check ]]; then
    ditto -x -k "$work/TwinDial.zip" "$work/unpacked"
    verify "$work/unpacked/TwinDial.app" || { echo "Invalid update or version mismatch" >&2; exit 1; }
    exit 0
fi
[[ "$3" =~ ^[0-9]+$ ]] || exit 1
for i in {1..120}; do
    if ! kill -0 "$3" 2>/dev/null; then break; fi
    sleep 0.25
done
if kill -0 "$3" 2>/dev/null; then exit 1; fi
dst=/Applications/TwinDial.app
[[ ! -L "$dst" && -O "$dst" && -w /Applications ]] || exit 1
[[ "$(plutil -extract CFBundleIdentifier raw "$dst/Contents/Info.plist")" == lv.mneroba.TwinDial ]] || exit 1
stage=$(mktemp -d /Applications/.TwinDial.XXXXXXXX)
cleanup() {
    if [[ -d "$stage/Previous.app" ]]; then
        if [[ -e "$dst" ]]; then mv "$dst" "$stage/Failed.app" || return 1; fi
        mv "$stage/Previous.app" "$dst" || return 1
    fi
    rm -rf "$stage"
    rm -rf "$work/unpacked"
    rm -f "$work/TwinDial.zip" "$work/Update.sh"
    rmdir "$work" || true
}
trap cleanup EXIT
ditto "$work/unpacked/TwinDial.app" "$stage/New.app"
verify "$stage/New.app" || exit 1
backup="$HOME/Library/Application Support/TwinDial"
mkdir -p "$backup"
ditto -c -k --norsrc --keepParent "$dst" "$stage/Previous.zip"
unzip -tq "$stage/Previous.zip" >/dev/null
mv -f "$stage/Previous.zip" "$backup/Previous.zip"
mv "$dst" "$stage/Previous.app"
mv "$stage/New.app" "$dst"
verify "$dst" || exit 1
if [[ "$4" == open ]]; then open "$dst"; fi
mv "$stage/Previous.app" "$stage/Retired.app"
