#!/bin/bash
# 組み立てた .app を、手元の偽 Google と本物の拡張機能につないで動かす。画面は app/dist/shots に残す。
set -euo pipefail
cd "$(dirname "$0")/.."
SHOTS="$PWD/app/dist/shots"
rm -rf "$SHOTS"
mkdir -p "$SHOTS"
export CLAUDEMAIL_TEST_PARTS=${CLAUDEMAIL_TEST_PARTS:-list calendar mail write}
echo "区切り：$CLAUDEMAIL_TEST_PARTS"
DRAGS=
for part in $CLAUDEMAIL_TEST_PARTS; do case $part in
  list) DRAGS="$DRAGS group open mail bulk fold task" ;;
  calendar) DRAGS="$DRAGS event slot wheel" ;;
  write) DRAGS="$DRAGS file-body file-head" ;;
esac; done
PORT=${CLAUDEMAIL_TEST_PORT:-8765}
REPORTS="$HOME/Library/Logs/DiagnosticReports"
# 普段使っている ClaudeMail の設定やファイルに触らないよう、別の名前の写しで試す。
. scripts/test-copy.sh
WORK=$(mktemp -d /tmp/claudemail.XXXXXX)
test_copy "$WORK/ClaudeMail.app"
export CLAUDEMAIL_DIR="$WORK/data"
START="$WORK/start"
touch "$START"
# 落ちた記録が残っていれば、中身を出して失敗にする。
crashed() {
  sleep 3
  find "$REPORTS" -name 'ClaudeMail*.ips' -newer "$START" -exec cp {} "$SHOTS/" \; 2>/dev/null || true
  if ls "$SHOTS"/ClaudeMail*.ips >/dev/null 2>&1; then head -c 6000 "$SHOTS"/ClaudeMail*.ips; return 0; fi
  return 1
}
node test/fake-google.mjs $PORT & GOOGLE=$!
APP=
swiftc -O scripts/drag.swift -o app/dist/drag
(for name in $DRAGS; do
  while [ ! -s "$SHOTS/drag-$name" ]; do sleep 0.2; done
  app/dist/drag $(cat "$SHOTS/drag-$name")
done) & MOUSE=$!
trap 'kill $GOOGLE $APP $MOUSE 2>/dev/null || true; pkill -f "$(basename "$WORK")/FakeClaude.app" || true; crashed || true; rm -rf "$WORK"' EXIT
for _ in $(seq 20); do curl -sf "http://127.0.0.1:$PORT/debug" >/dev/null && break; sleep 0.3; done
# Claude Desktop の身代わり。
export CLAUDEMAIL_FAKE_CLAUDE="$WORK/FakeClaude.app"
mkdir -p "$CLAUDEMAIL_FAKE_CLAUDE/Contents/MacOS"
swiftc -O test/fake-claude.swift -o "$CLAUDEMAIL_FAKE_CLAUDE/Contents/MacOS/FakeClaude"
echo '<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>io.github.barista9409.mailer.fake-claude</string><key>CFBundleExecutable</key><string>FakeClaude</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>' > "$CLAUDEMAIL_FAKE_CLAUDE/Contents/Info.plist"
codesign --force --sign - "$CLAUDEMAIL_FAKE_CLAUDE"
export CLAUDEMAIL_TEST_HELPER="$WORK/helper"
swiftc -O -D TESTING app/Sources/ClaudeMailHelper/main.swift -o "$CLAUDEMAIL_TEST_HELPER"
case " $CLAUDEMAIL_TEST_PARTS " in *" write "*) open -g -n "$CLAUDEMAIL_FAKE_CLAUDE" --args "$SHOTS" ;; esac
CLAUDEMAIL_SELFTEST="$SHOTS" CLAUDEMAIL_FAKE_GOOGLE=$PORT "$WORK/ClaudeMail.app/Contents/MacOS/ClaudeMail" & APP=$!
node extension/test/app-check.mjs "$SHOTS" "http://127.0.0.1:$PORT"
kill -0 $APP
if crashed; then echo "落ちた記録があります"; exit 1; fi
ls -l "$SHOTS"
