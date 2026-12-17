#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
mkdir -p .state
tmp=$(mktemp -d .state/ocr.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
xcrun swiftc -O -target "$(uname -m)-apple-macos15.2" tools/ocr/main.swift tools/ocr/Selection.swift tools/ocr/Layout.swift -o "$tmp/screen-ocr"
mv "$tmp/screen-ocr" .state/screen-ocr
