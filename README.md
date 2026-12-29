# ClaudeMail（仮の名前）

<img src="app/icon/icon.png" width="96" alt="">

Gmail と Google カレンダーを扱う macOS のアプリ。読んでいるメールを Claude Desktop に渡し、返信の下書きを返信欄に入れてもらう。

**今は試作（0.2.0）**。仕様は [docs/SPEC.md](docs/SPEC.md)。[プライバシーポリシー](docs/privacy.md)・[利用規約](docs/terms.md)

## できること
- Gmail：複数アカウント、全フォルダーとラベル、検索、返信・全員に返信・転送・新規、添付、下書きの保存、送信の取り消し（5 秒）、アーカイブ、ゴミ箱、迷惑メール、スター、ラベル
- カレンダー：全アカウントの予定を週と月で表示、追加・変更・削除（繰り返しは「この予定だけ」か「すべて」）
- Claude：要点と注意点、返信の下書き、書き直し。送信や削除、カレンダーの操作はできない

## 使い始める（Mac：Apple シリコン、macOS 15 以降）
1. GitHub にログインし、[Actions](https://github.com/Barista9409/ClaudeMail/actions/workflows/mac.yml) のいちばん上の成功した実行を開く。下の「Artifacts」から **ClaudeMail** をダウンロードする
2. 中の `ClaudeMail.dmg` を開き、ClaudeMail を「アプリケーション」に入れて開く。止められたら「システム設定」→「プライバシーとセキュリティ」→「このまま開く」
3. [Google につなぐ準備](docs/google-setup.md) をして、ログインする
4. Claude Desktop にログインし、ClaudeMail の設定（`⌘,`）→「Claude」→「入れる」→ Claude 側で「インストール」

新しい版に入れ替えると、キーチェーンの確認が 1 回出る。Mac のパスワードを入れて「常に許可」を選ぶ。

## 中身
| 場所 | 内容 |
|---|---|
| `app/` | メーラー本体（Swift）。`ClaudeMailCore` は画面に依存しない部分で、Linux でもテストできる |
| `extension/` | Claude Desktop に入れる拡張機能（Node.js） |
| `scripts/build-app.sh` | Mac で `.app` と `.dmg` を作る |
| `scripts/check-app.sh` | 組み立てたアプリを動かし、ログインから送信、予定、拡張機能との連携まで確かめる |
| `test/fake-google.mjs` | 自動テスト用の、Google の代わり。中のメールは架空 |

`app/`・`extension/`・`scripts/`・`test/` を push すると、GitHub Actions がテストと組み立てをして、画面の画像も残す。
