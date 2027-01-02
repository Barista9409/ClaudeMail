# 試験用の写しを作る（ほかの試験から読み込む）。Bundle ID を変えると、設定の置き場所が分かれる。
TEST_ID=io.github.barista9409.mailer.test
test_copy() {
  mkdir -p "$(dirname "$1")"
  cp -R app/dist/ClaudeMail.app "$1"
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $TEST_ID" "$1/Contents/Info.plist"
  codesign --force --options runtime --sign - "$1"
  # 前の試験の設定が残っていると、結果が変わる。
  defaults delete $TEST_ID >/dev/null 2>&1 || true
}
