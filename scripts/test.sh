#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
for file in init.lua core/*.lua integrations/*.lua profiles/*.lua modules/*.lua config/*.lua tools/ocr/*.lua tests/*.lua; do
    result=$(hs -c "assert(loadfile([[$PWD/$file]])); print('OK')")
    [[ "$result" == *OK ]] || { echo "$file $result"; exit 1; }
done
for file in tests/*.lua; do
    result=$(hs -c "print(dofile([[$PWD/$file]]))")
    echo "$result"
    [[ "$result" == *PASS* ]] || exit 1
done
mkdir -p .state
swiftc tools/ocr/Layout.swift tests/ocr/main.swift -o .state/layout
.state/layout
sh tests/wheel.sh
