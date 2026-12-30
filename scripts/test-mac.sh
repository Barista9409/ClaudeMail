#!/bin/bash
# 自分の Mac で、GitHub と同じ試験をする。準備は scripts/setup-mac.sh。
# 途中の 1〜2 分は、マウスが自動で動く。画面は app/dist/shots に残る。
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/Library/Application Support/ClaudeMail-dev/node/bin:$PATH"
swift scripts/permissions.swift
step() { echo; echo "== $1"; shift; local t=$SECONDS; "$@"; echo "（$((SECONDS - t)) 秒）"; }
core() { if xcrun --find xctest >/dev/null 2>&1; then (cd app && swift test); else echo "Xcode がないので飛ばす（GitHub では必ず行う）"; fi; }
extension() { (cd extension && npm test); }
step "中心部分のテスト" core
step "組み立て" scripts/build-app.sh
step "拡張機能のテスト" extension
echo; echo "これから 1〜2 分、マウスが自動で動きます。触らずにお待ちください。"
step "動かして連携を確かめる" scripts/check-app.sh
step "更新の仕組みを確かめる" scripts/check-update.sh
echo; echo "すべて合格しました（全部で $SECONDS 秒）。画面：$PWD/app/dist/shots"
