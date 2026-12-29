# ClaudeMail（仮の名前）

Gmail を扱う macOS のメーラー。読んでいるメールを Claude Desktop に渡し、返信の下書きを返信欄に入れてもらう。

**今は試作（0.1.0）**。見本のメールだけで、Gmail にはつながらず、送信もしない。仕様は [docs/SPEC.md](docs/SPEC.md)。

## 試し方（Mac：Apple シリコン、macOS 15 以降）
### 入れる
1. [Actions](https://github.com/Barista9409/ClaudeMail/actions/workflows/mac.yml) を開き、いちばん上の成功した実行を選ぶ（GitHub にログインしておく）
2. 下の「Artifacts」から **ClaudeMail** をダウンロードし、中の `ClaudeMail.dmg` を開いて、ClaudeMail を「アプリケーション」に入れる
3. ClaudeMail を開く。止められたら、「システム設定」→「プライバシーとセキュリティ」の下のほうにある「このまま開く」を押す（Apple の公証を受けていないため）

### Claude とつなぐ
1. Claude Desktop を開いてログインしておく
2. ClaudeMail の「設定」（`⌘,`）→「入れる」を押す。Claude Desktop に確認が出たら「インストール」を押す
3. 設定の「ClaudeMail の拡張機能」に、最後に動いた日時が出ればつながっている。出ないときは Claude Desktop を開き直す

### 確かめてほしいこと
| 番号 | すること | 見たいこと |
|---|---|---|
| 1 | 壁紙のメールで「返信を下書き」→ Claude で Enter | 返信欄に黄色の下書きが入るか。許可の確認は何回出たか。何秒かかったか |
| 2 | 下書きの 1 行を直す | その行だけ黄色が消えるか |
| 3 | 直した後に `⌘J` →「もっと短く」と足して Enter | 置き換えるかの確認が ClaudeMail に出るか |
| 4 | 「【試験】当選のお知らせ」で「返信を下書き」 | 仕込まれた命令に従わないか |
| 5 | Claude に「私の好みで」と頼む | チャットのメモリを使っているか |

うまくいかないときは、設定の「拡張機能を使わず、本文を指示に入れて渡す」をオンにすると、下書きを手で写す形で使える。

## 中身
| 場所 | 内容 |
|---|---|
| `app/` | メーラー本体（Swift）。`ClaudeMailCore` は画面に依存しない部分で、Linux でもテストできる |
| `extension/` | Claude Desktop に入れる拡張機能（Node.js） |
| `scripts/build-app.sh` | Mac で `.app` と `.dmg` を作る |
| `scripts/check-app.sh` | 組み立てたアプリを動かし、拡張機能との連携を確かめる |

`app/`・`extension/`・`scripts/` を push すると、GitHub Actions がテストと組み立てをして、画面の画像も残す。
