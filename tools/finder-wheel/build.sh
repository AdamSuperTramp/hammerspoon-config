#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
mkdir -p .state
tmp=$(mktemp -d .state/wheel.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
xcrun clang -O2 -Wall -fobjc-arc -fmodules -dynamiclib -install_name @rpath/finder-wheel.so -framework AppKit -framework LuaSkin \
  -F/Applications/Hammerspoon.app/Contents/Frameworks tools/finder-wheel/wheel.m -o "$tmp/finder-wheel.so"
mv "$tmp/finder-wheel.so" .state/finder-wheel.so
