#!/bin/bash
# 組み立てた .app を、手元の偽 Google と本物の拡張機能につないで動かす。画面は app/dist/shots に残す。
set -euo pipefail
cd "$(dirname "$0")/.."
SHOTS="$PWD/app/dist/shots"
rm -rf "$SHOTS"
mkdir -p "$SHOTS"
PORT=8765
REPORTS="$HOME/Library/Logs/DiagnosticReports"
# 落ちた記録が残っていれば、中身を出して失敗にする。
crashed() {
  sleep 3
  if ls "$REPORTS"/ClaudeMail*.ips >/dev/null 2>&1; then cp "$REPORTS"/ClaudeMail*.ips "$SHOTS/"; head -c 6000 "$SHOTS"/ClaudeMail*.ips; return 0; fi
  return 1
}
node test/fake-google.mjs $PORT & GOOGLE=$!
APP=
swiftc -O scripts/drag.swift -o app/dist/drag
(for name in group open mail event slot wheel; do
  while [ ! -s "$SHOTS/drag-$name" ]; do sleep 0.2; done
  app/dist/drag $(cat "$SHOTS/drag-$name")
done) & MOUSE=$!
trap 'kill $GOOGLE $APP $MOUSE 2>/dev/null || true; crashed || true' EXIT
for _ in $(seq 20); do curl -sf "http://127.0.0.1:$PORT/debug" >/dev/null && break; sleep 0.3; done
CLAUDEMAIL_SELFTEST="$SHOTS" CLAUDEMAIL_FAKE_GOOGLE=$PORT app/dist/ClaudeMail.app/Contents/MacOS/ClaudeMail & APP=$!
node extension/test/app-check.mjs "$SHOTS" "http://127.0.0.1:$PORT"
kill -0 $APP
ls -l "$SHOTS"
