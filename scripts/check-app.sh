#!/bin/bash
# 組み立てた .app を、手元の偽 Google と本物の拡張機能につないで動かす。画面は app/dist/shots に残す。
set -euo pipefail
cd "$(dirname "$0")/.."
SHOTS="$PWD/app/dist/shots"
rm -rf "$SHOTS"
mkdir -p "$SHOTS"
PORT=8765
node test/fake-google.mjs $PORT & GOOGLE=$!
APP=
trap 'kill $GOOGLE $APP 2>/dev/null || true' EXIT
for _ in $(seq 20); do curl -sf "http://127.0.0.1:$PORT/debug" >/dev/null && break; sleep 0.3; done
CLAUDEMAIL_SELFTEST="$SHOTS" CLAUDEMAIL_FAKE_GOOGLE=$PORT app/dist/ClaudeMail.app/Contents/MacOS/ClaudeMail & APP=$!
node extension/test/app-check.mjs "$SHOTS" "http://127.0.0.1:$PORT"
kill -0 $APP
ls -l "$SHOTS"
