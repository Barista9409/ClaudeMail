#!/bin/bash
# 自分の Mac で、GitHub と同じ試験をする。準備は scripts/setup-mac.sh。
# 変えた所に関わる試験だけを行う（決め方は scripts/scope.sh）。途中でマウスが自動で動く。画面は app/dist/shots に残る。
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/Library/Application Support/ClaudeMail-dev/node/bin:$PATH"
swift scripts/permissions.swift
step() { echo; echo "== $1"; shift; local t=$SECONDS; "$@"; echo "（$((SECONDS - t)) 秒）"; }
core() { if xcrun --find xctest >/dev/null 2>&1; then (cd app && swift test); else echo "Xcode がないので飛ばす（GitHub では必ず行う）"; fi; }
extension() { (cd extension && npm test); }
has() { case " $PARTS " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }
# 前にここで合格したコミットからの変更だけを試す。引数 all なら全部、list などの名前なら、それだけ。
PASSED=.git/claudemail-passed
# この仕組みを入れる前に、全部合格した版。
[ -f "$PASSED" ] || echo 283cfbb9370e6f3fec687270be0e256fc142bae5 > "$PASSED"
if [ "${1:-}" = all ]; then PARTS=$(scripts/scope.sh)
elif [ $# -gt 0 ]; then PARTS="$*"
else PARTS=$(scripts/scope.sh "$(cat "$PASSED" 2>/dev/null || true)"); fi
APP=; for p in list calendar mail write; do if has $p; then APP="$APP $p"; fi; done
echo "行う試験：${PARTS:-なし（組み立てだけ）}"
if has core; then step "中心部分のテスト" core; fi
step "組み立て" scripts/build-app.sh
if has extension; then step "拡張機能のテスト" extension; fi
if [ -n "$APP" ]; then
  echo; echo "これから、マウスが自動で動きます。終わるまで触らずにお待ちください。"
  CLAUDEMAIL_TEST_PARTS="${APP# }" step "動かして連携を確かめる" scripts/check-app.sh
fi
if has update; then step "更新の仕組みを確かめる" scripts/check-update.sh; fi
if [ $# = 0 ] || [ "$1" = all ]; then
  if git diff --quiet HEAD; then git rev-parse HEAD > "$PASSED"; fi
fi
echo; echo "すべて合格しました（全部で $SECONDS 秒）。画面：$PWD/app/dist/shots"
