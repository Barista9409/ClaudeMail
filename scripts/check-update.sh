#!/bin/bash
# 組み立てた .app を「古い版」に見立て、偽の新しい版への更新、ログイン情報の引き継ぎ、再起動までを通す。
set -euo pipefail
cd "$(dirname "$0")/.."
SHOTS="$PWD/app/dist/shots"
WORK=$(mktemp -d)
PORT=8766
SERVICE=io.github.barista9409.mailer.test
mkdir -p "$SHOTS" "$WORK/site" "$WORK/next" "$WORK/installed"
APP="$WORK/installed/ClaudeMail.app"
. scripts/test-copy.sh
test_copy "$APP"
test_copy "$WORK/next/ClaudeMail.app"
export CLAUDEMAIL_DIR="$WORK/data"
touch "$WORK/start"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString 99.0.0" "$WORK/next/ClaudeMail.app/Contents/Info.plist"
codesign --force --sign - "$WORK/next/ClaudeMail.app"
ditto -c -k --keepParent "$WORK/next/ClaudeMail.app" "$WORK/site/ClaudeMail.zip"
SUM=$(shasum -a 256 "$WORK/site/ClaudeMail.zip" | cut -d' ' -f1)
echo "{\"tag_name\":\"v99.0.0\",\"body\":\"試験\",\"assets\":[{\"name\":\"ClaudeMail.zip\",\"browser_download_url\":\"http://127.0.0.1:$PORT/ClaudeMail.zip\",\"digest\":\"sha256:$SUM\"}]}" > "$WORK/site/latest.json"
python3 -m http.server $PORT --bind 127.0.0.1 --directory "$WORK/site" & SERVER=$!
cleanup() {
  kill $SERVER 2>/dev/null || true
  pkill -f "$APP/Contents/MacOS/ClaudeMail" || true
  security delete-generic-password -s $SERVICE >/dev/null 2>&1 || true
}
trap cleanup EXIT
sleep 1

CLAUDEMAIL_SELFTEST="$SHOTS" CLAUDEMAIL_FAKE_UPDATE=$PORT "$APP/Contents/MacOS/ClaudeMail" & OLD=$!
for _ in $(seq 60); do kill -0 $OLD 2>/dev/null || break; sleep 1; done
wait $OLD
[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")" = 99.0.0 ]
codesign --verify --strict "$APP"
for _ in $(seq 20); do pgrep -f "$APP/Contents/MacOS/ClaudeMail" >/dev/null && break; sleep 0.5; done
pgrep -f "$APP/Contents/MacOS/ClaudeMail" >/dev/null
echo "更新と再起動：OK"

# 新しい版が、確認なしでログイン情報を読めるか。確認が出ると止まるので、10 秒で打ち切る。
"$APP/Contents/MacOS/ClaudeMail" --check-login $SERVICE & READ=$!
( sleep 10; kill $READ 2>/dev/null ) &
wait $READ
echo "確認なしの引き継ぎ：OK"

# 更新で終わるときに落ちていないか。
sleep 3
find "$HOME/Library/Logs/DiagnosticReports" -name 'ClaudeMail*.ips' -newer "$WORK/start" -exec cp {} "$SHOTS/" \; 2>/dev/null || true
if ls "$SHOTS"/ClaudeMail*.ips 2>/dev/null; then
  echo "落ちた記録があります"; exit 1
fi
