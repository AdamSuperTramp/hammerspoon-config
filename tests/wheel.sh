#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p .state
frameworks=/Applications/Hammerspoon.app/Contents/Frameworks
xcrun clang -Wall -fobjc-arc -fmodules -framework AppKit -framework LuaSkin \
  -F"$frameworks" -Wl,-rpath,"$frameworks" tests/wheel.m -o .state/test-wheel
.state/test-wheel
