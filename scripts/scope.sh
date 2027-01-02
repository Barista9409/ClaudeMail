#!/bin/bash
# 変えた所から、行う試験を決めて 1 行で出す。引数は、前に合格したコミット。なければ全部。
# core ＝中心部分、extension ＝拡張機能、update ＝更新の仕組み、list calendar mail write ＝アプリを動かす試験の区切り。
# ふだんはファイル名で決める。アプリの画面は、コミットの説明に「試験：list mail」と書けば、それに絞れる（なしは「試験：なし」）。
set -euo pipefail
cd "$(dirname "$0")/.."
ALL="core extension update list calendar mail write"
BASE=${1:-}
if [ -z "$BASE" ] || ! git merge-base --is-ancestor "$BASE" HEAD 2>/dev/null; then echo "$ALL"; exit; fi
# ファイル名を読み、試験の名前を出す。
parts() {
  while IFS= read -r f; do case $f in
    *.md|VERSION|LICENSE|.gitignore|docs/*) ;;
    app/Tests/*) echo core ;;
    app/Sources/ClaudeMailCore/*)
      echo core
      case ${f##*/} in
        Calendar*|Recurrence*|EventFiles*) echo calendar mail ;;
        Invite*|MailDates*|MailSettings*) echo mail ;;
        SideOrder*|ThreadOrder*|MailGroup*|MailFlag*|TaskStyle*|Filing*) echo list ;;
        LeftDrafts*|Draft.swift|Outgoing*|RichText*|Contacts*) echo write ;;
        Bridge*|Handoffs*|ClaudeRequest*) echo write extension ;;
        Release*) echo update ;;
        OAuth*) echo list update ;;
        Mail.swift|MailStore*|GmailAPI*|MailAddress*|HTMLText*) echo list mail write ;;
        *) echo "$ALL" ;;
      esac ;;
    app/Sources/ClaudeMail/Calendar*|app/Sources/ClaudeMail/EventViews*) echo calendar mail ;;
    app/Sources/ClaudeMail/SideEditor*|app/Sources/ClaudeMail/ReadAll*|app/Sources/ClaudeMail/Group*|app/Sources/ClaudeMail/Flags*|app/Sources/ClaudeMail/HTMLView*|app/Sources/ClaudeMail/Windows*) echo list ;;
    app/Sources/ClaudeMail/MailExtras*|app/Sources/ClaudeMail/*Settings*|app/Sources/ClaudeMail/Printer*) echo mail ;;
    app/Sources/ClaudeMailHelper/*|app/Sources/ClaudeMail/Courier*|app/Sources/ClaudeMail/Composer*|app/Sources/ClaudeMail/Draft*) echo write ;;
    app/Sources/ClaudeMail/AppModel*|app/Sources/ClaudeMail/MailViews*|app/Sources/ClaudeMail/Keys*) echo list mail write ;;
    app/Sources/ClaudeMail/Updater*|scripts/check-update.sh) echo update ;;
    app/Sources/ClaudeMail/SelfTest.swift|scripts/check-app.sh|scripts/drag.swift|test/*|extension/test/app-check.mjs) echo list calendar mail write ;;
    extension/*) echo extension write ;;
    .github/*|scripts/scope.sh|scripts/test-mac.sh|scripts/setup-mac.sh|scripts/permissions.swift) ;;
    *) echo "$ALL" ;;
  esac; done
}
found=$(
  git -c core.quotePath=false diff --name-only HEAD | parts
  for c in $(git rev-list --no-merges "$BASE..HEAD"); do
    made=$(git -c core.quotePath=false diff-tree --no-commit-id --name-only -r "$c" | parts)
    said=$(git log -1 --format=%B "$c" | sed -n 's/^試験：//p')
    # 中心部分・拡張機能・更新は、書いてあってもなくても、ファイル名で決める。
    if [ -n "$said" ]; then echo "$said"; tr ' ' '\n' <<<"$made" | grep -xE 'core|extension|update' || true; else echo "$made"; fi
  done
)
out=
for p in $ALL; do if tr ' ' '\n' <<<"$found" | grep -qx "$p"; then out="$out $p"; fi; done
echo "${out# }"
