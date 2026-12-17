#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
root=$(pwd -P)
dir="$HOME/.hammerspoon"
mkdir -p "$dir" .state
if [[ -d "$dir/init.lua" ]]; then exit 1; fi
backup=$(mktemp -d "$root/.state/backup.XXXXXXXX")
if [[ -L "$dir/init.lua" || -f "$dir/init.lua" ]]; then
    cp -Pp "$dir/init.lua" "$backup/init.lua"
fi
echo "Backup $backup"
stage=$(mktemp -d "$dir/.activate.XXXXXXXX")
trap 'rm -f "$stage/init.lua"; rmdir "$stage"' EXIT
ln -s "$root/init.lua" "$stage/init.lua"
mv -f "$stage/init.lua" "$dir/init.lua"
