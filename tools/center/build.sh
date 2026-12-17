#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
mkdir -p .state
tmp=$(mktemp -d .state/center.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
xcrun swiftc -O -target "$(uname -m)-apple-macos15.2" tools/center/main.swift -o "$tmp/air-center"
xcrun clang -O2 -fobjc-arc -fmodules -dynamiclib -install_name @rpath/air-menu.so -framework AppKit -framework LuaSkin \
  -F/Applications/Hammerspoon.app/Contents/Frameworks tools/center/menu.m -o "$tmp/air-menu.so"
mv "$tmp/air-menu.so" .state/air-menu.so
mv "$tmp/air-center" ".state/Hammerspoon 功能中心"
