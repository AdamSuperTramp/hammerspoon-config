#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

mode="${1:-all}"
case "$mode" in
  all|lua|ocr|wheel) ;;
  -h|--help)
    echo "Usage: scripts/test.sh [all|lua|ocr|wheel]"
    exit 0
    ;;
  *)
    echo "Usage: scripts/test.sh [all|lua|ocr|wheel]" >&2
    exit 2
    ;;
esac

run_step() {
  local label="$1"
  shift
  local out
  if out="$("$@" 2>&1)"; then
    printf 'PASS  %s\n' "$label"
  else
    printf 'FAIL  %s\n' "$label" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
}

if [[ "$mode" == "all" || "$mode" == "lua" ]]; then
  run_step "lua: syntax" bash -c '
    for file in init.lua core/*.lua integrations/*.lua profiles/*.lua modules/*.lua config/*.lua tools/ocr/*.lua tests/*.lua; do
      result=$(hs -c "assert(loadfile([[$PWD/$file]])); print(\"OK\")")
      [[ "$result" == *OK ]] || { echo "$file $result"; exit 1; }
    done
  '
  run_step "lua: unit tests" bash -c '
    for file in tests/*.lua; do
      result=$(hs -c "print(dofile([[$PWD/$file]]))")
      [[ "$result" == *PASS* ]] || { echo "$file: $result"; exit 1; }
    done
  '
fi

if [[ "$mode" == "all" || "$mode" == "ocr" ]]; then
  run_step "ocr: layout" bash -c '
    mkdir -p .state
    swiftc tools/ocr/Layout.swift tests/ocr/main.swift -o .state/layout
    .state/layout
  '
fi

if [[ "$mode" == "all" || "$mode" == "wheel" ]]; then
  run_step "wheel: tests/wheel.sh" sh tests/wheel.sh
fi
