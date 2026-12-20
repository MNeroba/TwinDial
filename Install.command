#!/bin/bash
set -euo pipefail
verify() {
    [[ ! -L "$1" && -x "$1/Contents/MacOS/TwinDial" ]] &&
    [[ "$(plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist")" == lv.mneroba.TwinDial ]] &&
    codesign --verify --deep --strict "$1"
}

quit_app() {
    if pgrep -u "$UID" -x TwinDial >/dev/null; then
        osascript -e 'tell application id "lv.mneroba.TwinDial" to quit' || return 1
        for i in {1..20}; do
            if ! pgrep -u "$UID" -x TwinDial >/dev/null; then return 0; fi
            sleep 0.25
        done
        echo "Quit TwinDial and retry." >&2
        return 1
    fi
}

save_previous() {
    ditto -c -k --norsrc --keepParent "$1" "$stage/$2.zip"
    unzip -tq "$stage/$2.zip" >/dev/null
    mv -f "$stage/$2.zip" "$backup/$2.zip"
}

rollback() {
    if [[ "$launched" == 1 ]]; then quit_app || return 1; fi
    # The source and destination are on the same volume. A missing source
    # means the rename completed, even if a signal arrived immediately after it.
    if [[ ! -e "$src" && -e "$dst" ]]; then mv "$dst" "$stage/Failed.app" || return 1; fi
    if [[ -e "$stage/Previous.app" ]]; then
        [[ ! -e "$dst" ]] && mv "$stage/Previous.app" "$dst" || return 1
    fi
    if [[ -e "$stage/User.app" ]]; then
        [[ ! -e "$legacy" ]] && mv "$stage/User.app" "$legacy" || return 1
    fi
}

cleanup() {
    local status=$?
    trap - EXIT
    if [[ "$replacing" == 1 ]]; then
        if ! rollback; then
            echo "Rollback incomplete. Recovery files kept in $stage and $backup." >&2
            exit 1
        fi
        echo "Installation failed. Previous files restored." >&2
    fi
    rm -rf "$stage"
    exit "$status"
}

# Allow tests to exercise rollback on temporary directories without running installation.
if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then return 0; fi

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

replacing=0
launched=0
stage=$(mktemp -d "$parent/.twinstall.XXXXXXXX")
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
dst="$parent/TwinDial.app"
src="$stage/package/TwinDial.app"
mkdir "$stage/package"
ditto -x -k "$zip" "$stage/package"
verify "$src"
icon=$(plutil -extract CFBundleIconFile raw "$src/Contents/Info.plist")
[[ "$icon" == TwinDial.icns && -s "$src/Contents/Resources/$icon" ]] || exit 1
if [[ ${1:-} == --check ]]; then
    echo "Verified TwinDial.app"
    exit 0
fi
for app in "$dst" "$legacy"; do
    if [[ -e "$app" || -L "$app" ]]; then verify "$app"; fi
done
if pgrep -u "$UID" -x OpenDisplay >/dev/null; then
    echo "Quit OpenDisplay before starting TwinDial to avoid duplicate media-key handlers."
    exit 1
fi
mkdir -p "$backup"
if [[ -d "$legacy" ]]; then save_previous "$legacy" PreviousUser; fi
if [[ -d "$dst" ]]; then save_previous "$dst" Previous; fi
quit_app
replacing=1
if [[ -e "$dst" ]]; then mv "$dst" "$stage/Previous.app"; fi
if [[ -d "$legacy" ]]; then mv "$legacy" "$stage/User.app"; fi
mv "$src" "$dst"
verify "$dst"
launched=1
open "$dst"
for i in {1..20}; do
    if lsof -t -a -u "$UID" "$dst/Contents/MacOS/TwinDial" >/dev/null; then break; fi
    sleep 0.25
done
lsof -t -a -u "$UID" "$dst/Contents/MacOS/TwinDial" >/dev/null
replacing=0
echo "TwinDial is running from $dst."
