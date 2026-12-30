#!/bin/bash
# 自分の Mac で ClaudeMail を試験するための準備。続けて試験までする。途中で尋ねることはない。何度実行してもよい。管理者のパスワードは使わない。
# ターミナルに貼る 1 行：
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/Barista9409/ClaudeMail/HEAD/scripts/setup-mac.sh)"
set -euo pipefail
NODE=v22.24.0
NODE_SHA=3c50870c74752340f1413be9b5005f1b1d71dbbe8e1a890a9425568614a75b5b
PLACE="$HOME/Claude/ClaudeMail"
TOOLS="$HOME/Library/Application Support/ClaudeMail-dev"

[ "$(uname -s) $(uname -m)" = "Darwin arm64" ] || { echo "Apple シリコンの Mac で実行してください。"; exit 1; }

echo "1/4 Apple の開発ツール"
if ! xcode-select -p >/dev/null 2>&1; then
  xcode-select --install 2>/dev/null || true
  echo "　出てきた画面で「インストール」を押してください。終わるまで待ちます。"
  until xcode-select -p >/dev/null 2>&1; do sleep 5; done
fi
swift --version 2>/dev/null | head -1 || true

echo "2/4 ClaudeMail のソース（${PLACE}）"
if [ -d "$PLACE/.git" ]; then
  git -C "$PLACE" pull --ff-only || echo "　手元に変更があるので、今のまま使います。"
else
  mkdir -p "$(dirname "$PLACE")"
  git clone --quiet https://github.com/Barista9409/ClaudeMail.git "$PLACE"
fi

echo "3/4 Node.js"
export PATH="$TOOLS/node/bin:$PATH"
if ! node -e 'process.exit(parseInt(process.versions.node) >= 22 ? 0 : 1)' 2>/dev/null; then
  WORK=$(mktemp -d)
  curl -fsSL "https://nodejs.org/dist/$NODE/node-$NODE-darwin-arm64.tar.gz" -o "$WORK/node.tgz"
  echo "$NODE_SHA  $WORK/node.tgz" | shasum -a 256 -c - >/dev/null
  mkdir -p "$TOOLS"
  rm -rf "$TOOLS/node"
  tar -xzf "$WORK/node.tgz" -C "$WORK"
  mv "$WORK/node-$NODE-darwin-arm64" "$TOOLS/node"
  rm -rf "$WORK"
fi
echo "　Node.js $(node --version)"

echo "4/4 試験に要る許可"
if ! swift "$PLACE/scripts/permissions.swift"; then
  echo "　オンにするのを待っています。オンになったら、自動で先へ進みます。"
  until swift "$PLACE/scripts/permissions.swift" --check; do sleep 3; done
fi

echo
echo "準備ができました。続けて試験をします。次からは、この 1 行だけで試験できます："
echo "  $PLACE/scripts/test-mac.sh"
exec "$PLACE/scripts/test-mac.sh"
