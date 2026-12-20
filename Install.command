#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
zip="$PWD/.build/TwinDial.zip"
if [[ ! -f "$zip" && ! -f build.sh ]]; then
    echo "Missing TwinDial build files. Run /bin/bash ./Install.command from the full TwinDial project folder." >&2
    exit 1
fi
if [[ ! -f "$zip" ]]; then bash build.sh; fi
parent=/Applications
legacy="$HOME/Applications/TwinDial.app"
backup="$HOME/Library/Application Support/TwinDial"
if [[ ${1:-} == --check ]]; then parent="$PWD/.build"; fi
if [[ ! -w "$parent" ]]; then
    echo "Installation requires write access to $parent. Run Install.command from Finder with an administrator account."
    exit 1
fi
stage=$(mktemp -d "$parent/.twinstall.XXXXXXXX")
dst="$parent/TwinDial.app"
src="$stage/TwinDial.app"
ditto -x -k "$zip" "$stage"
verify() {
    [[ ! -L "$1" && -x "$1/Contents/MacOS/TwinDial" ]] &&
    [[ "$(plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist")" == lv.mneroba.TwinDial ]] &&
    codesign --verify --deep --strict "$1"
}
verify "$src"
icon=$(plutil -extract CFBundleIconFile raw "$src/Contents/Info.plist")
[[ "$icon" == TwinDial.icns && -s "$src/Contents/Resources/$icon" ]] || exit 1
if [[ ${1:-} == --check ]]; then
    echo "Verified TwinDial.app"
    rm -rf "$stage"
    exit 0
fi
for app in "$dst" "$legacy"; do
    if [[ -e "$app" || -L "$app" ]]; then verify "$app"; fi
done
mkdir -p "$backup"
save_previous() {
    ditto -c -k --norsrc --keepParent "$1" "$stage/$2.zip"
    unzip -tq "$stage/$2.zip" >/dev/null
    mv -f "$stage/$2.zip" "$backup/$2.zip"
}
if [[ -d "$legacy" ]]; then save_previous "$legacy" PreviousUser; fi
if [[ -d "$dst" ]]; then save_previous "$dst" Previous; fi
if pgrep -u "$UID" -x OpenDisplay >/dev/null; then
    echo "Quit OpenDisplay before starting TwinDial to avoid duplicate media-key handlers."
    exit 1
fi
if pgrep -u "$UID" -x TwinDial >/dev/null; then
    osascript -e 'tell application id "lv.mneroba.TwinDial" to quit'
    for i in {1..20}; do pgrep -u "$UID" -x TwinDial >/dev/null || break; sleep 0.25; done
    if pgrep -u "$UID" -x TwinDial >/dev/null; then echo "Quit TwinDial and retry."; exit 1; fi
fi
if [[ -e "$dst" ]]; then mv "$dst" "$stage/Previous.app"; fi
rollback() {
    if [[ -e "$dst" ]]; then mv "$dst" "$stage/Failed.app"; fi
    if [[ -e "$stage/Previous.app" ]]; then mv "$stage/Previous.app" "$dst"; fi
    if [[ -e "$stage/User.app" ]]; then mv "$stage/User.app" "$legacy"; fi
    echo 'Installation failed. Previous version preserved.'
}
trap rollback EXIT
if [[ -d "$legacy" ]]; then mv "$legacy" "$stage/User.app"; fi
mv "$src" "$dst"
verify "$dst"
open "$dst"
for i in {1..20}; do
    if lsof -t -a -u "$UID" "$dst/Contents/MacOS/TwinDial" >/dev/null; then break; fi
    sleep 0.25
done
lsof -t -a -u "$UID" "$dst/Contents/MacOS/TwinDial" >/dev/null
trap - EXIT
rm -rf "$stage"
echo "TwinDial is running from $dst."
