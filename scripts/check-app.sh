#!/bin/bash
# 組み立てた .app を動かし、本物の拡張機能でメールを読んで下書きを入れる。画面は app/dist/shots に残す。
set -euo pipefail
cd "$(dirname "$0")/.."
SHOTS="$PWD/app/dist/shots"
mkdir -p "$SHOTS"
CLAUDEMAIL_SELFTEST="$SHOTS" app/dist/ClaudeMail.app/Contents/MacOS/ClaudeMail &
PID=$!
trap 'kill $PID 2>/dev/null || true' EXIT
for _ in $(seq 40); do [ -f "$SHOTS/settings.png" ] && break; sleep 0.5; done
node extension/test/app-check.mjs
for _ in $(seq 20); do [ -f "$SHOTS/edited-narrow.png" ] && break; sleep 0.5; done
kill -0 $PID
ls -l "$SHOTS"
[ -f "$SHOTS/edited-narrow.png" ]
