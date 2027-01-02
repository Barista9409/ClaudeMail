set -x
D=$(mktemp -d); export TRY_DIR=$D
npm i --prefix $D electron@latest 2>&1 | tail -3
(cd $D/node_modules/electron && node install.js)
E=$D/node_modules/electron/dist/Electron.app
[ -d $E ] || { ls -R $D/node_modules/electron | head -40; exit 1; }
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier io.github.barista9409.mailer.fake-claude" $E/Contents/Info.plist
codesign --force --deep --sign - $E
swiftc -O app/Sources/ClaudeMailHelper/main.swift -o $D/helper
$E/Contents/MacOS/Electron $PWD/test/electron-try & 
sleep 8
ask() { echo "$1" > $D/r.json; rm -f $D/r.json.result; time $D/helper $D/r.json; echo "RESULT[$2] $(cat $D/r.json.result)"; sleep 1; echo "SENT $(cat $D/sent.json)"; }
echo -n 控え | pbcopy
echo '{"do":"new","text":"一つ目（受け渡し番号 TESTTEST）\n直したい点：短く"}' > $D/open.json
ask '{"mode":"submit","token":"TESTTEST","test":true}' 新
ask '{"mode":"paste","token":"TESTTEST","prompt":"二つ目（受け渡し番号 TESTTEST）\n直したい点：丁寧に","test":true}' 続き
echo "CLIP $(pbpaste)"
ask '{"mode":"paste","token":"TESTTEST","prompt":"もう一度（受け渡し番号 TESTTEST）","test":true}' 続き2
ask '{"mode":"paste","token":"OTHEROTH","prompt":"x OTHEROTH","test":true}' 別
echo '{"do":"type","text":"書きかけ"}' > $D/open.json; sleep 1
ask '{"mode":"paste","token":"TESTTEST","prompt":"三つ目 TESTTEST","test":true}' 書きかけ
echo '{"do":"new","text":""}' > $D/open.json; sleep 1
ask '{"mode":"paste","token":"TESTTEST","prompt":"四つ目 TESTTEST","test":true}' 空の新しいチャット
kill %1
