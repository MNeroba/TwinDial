#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source ./Install.command
root=$(mktemp -d "${TMPDIR:-/tmp}/TwinDialTests.XXXXXXXX")
trap 'rm -rf "$root"' EXIT
mkdir "$root/.build"
cp Install.command "$root/"
printf 'invalid zip' > "$root/.build/TwinDial.zip"
if bash "$root/Install.command" --check > "$root/check.log" 2>&1; then
    echo "Damaged package passed verification" >&2
    exit 1
fi
if compgen -G "$root/.build/.twinstall.*" >/dev/null; then
    echo "Staging directory leaked" >&2
    exit 1
fi
echo "OK damaged archive cleanup"

stage="$root/stage"
src="$stage/package/TwinDial.app"
dst="$root/Destination.app"
legacy="$root/Legacy.app"
launched=0
mkdir -p "$src" "$dst" "$legacy"
touch "$src/new" "$dst/original" "$legacy/user"
mv "$dst" "$stage/Previous.app"
rollback
[[ -e "$dst/original" && -e "$legacy/user" && -e "$src/new" ]]
echo "OK rollback before package replacement"

mv "$dst" "$stage/Previous.app"
mv "$legacy" "$stage/User.app"
mv "$src" "$dst"
launched=1
quit_app() { return 1; }
if rollback; then exit 1; fi
[[ -e "$dst/new" && -e "$stage/Previous.app/original" && -e "$stage/User.app/user" ]]
echo "OK retain recovery files when quit fails"
quit_app() { return 0; }
rollback
[[ -e "$stage/Failed.app/new" && -e "$dst/original" && -e "$legacy/user" ]]
echo "OK rollback after launch failure"
