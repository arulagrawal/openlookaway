#!/bin/bash
# Compiles and runs the offscreen Metal glass preview harness without touching the desktop or booting the VM.
# Usage:
#   .claude/skills/verify/scripts/glass-preview.sh build
#   .claude/skills/verify/scripts/glass-preview.sh --out <sheet.png> [--shader <glass.metal>] [--ink <ink.json>] [--mode light|dark] [--noback] [--title <text>]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
SRC="$ROOT/.claude/skills/verify/scripts/glass-preview.swift"
BIN="/tmp/openlookaway-verify/glass-preview"
mkdir -p "$(dirname "$BIN")"

build_bin() {
  if [ ! -x "$BIN" ] || [ "$SRC" -nt "$BIN" ]; then
    TMPDIR=/tmp CLANG_MODULE_CACHE_PATH=/tmp/clang-cache \
      swiftc -O -module-cache-path /tmp/swift-module-cache "$SRC" -o "$BIN"
  fi
}

if [ "${1:-}" = "build" ]; then
  build_bin
  echo "$BIN"
  exit 0
fi

build_bin
exec "$BIN" --repo "$ROOT" "$@"
