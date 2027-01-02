# ClaudeMail（仮の名前）

<img src="app/icon/icon.png" width="96" alt="">

Gmail と Google カレンダーを扱う macOS のアプリ。読んでいるメールを Claude Desktop に渡し、返信の下書きを返信欄に入れてもらう。

**今は試作（0.6.12）**。仕様は [docs/SPEC.md](docs/SPEC.md)。[プライバシーポリシー](docs/privacy.md)・[利用規約](docs/terms.md)

## できること
- Gmail：複数アカウント、受信トレイのグループ分け（要返信・要確認・お知らせ・配信。設定で「すること」ごとにも）、差出人の決まり、要対応と返事待ちの旗、全フォルダーとラベル、検索、返信・全員に返信・転送・新規、添付、下書きの保存、送信の取り消し（5 秒）、宛先の候補、署名、書式（太字・色・リンク・画像）、新着の通知、添付をその場で見る、会議の招待への返事、印刷、配信停止、自動の振り分け、不在のときの自動返信、アーカイブ、ゴミ箱、迷惑メール、スター、ラベル（作る・名前を変える）、ドラッグでの移動、まとめて選ぶ、1 文字のキー操作（「ヘルプ」に一覧）、別のウインドウで開く
- カレンダー：全アカウントの予定を日・週・月で表示、追加・変更・削除、繰り返し（「この予定」「これ以降」「すべて」で変更）、ドラッグでの移動、添付の表示、別のウインドウで開く
- Claude：日程登録、返信案、内容確認、メモの保存、書き直し。ClaudeMail を通して Claude ができるのは、渡したメールを読むことと、返信欄に下書きを入れることだけ。日程の登録とメモの保存は、Claude につないだ Google カレンダーと GitHub で、利用者の了承を得てから行う

## 使い始める（Mac：Apple シリコン、macOS 15 以降）
1. [ClaudeMail.dmg をダウンロード](https://github.com/Barista9409/ClaudeMail/releases/latest/download/ClaudeMail.dmg)する
2. 開いて、ClaudeMail を「アプリケーション」に入れて開く。止められたら「システム設定」→「プライバシーとセキュリティ」→「このまま開く」
3. [Google につなぐ準備](docs/google-setup.md) をして、ログインする
4. Claude Desktop にログインし、ClaudeMail の設定（`⌘,`）→「Claude」→「入れる」→ Claude 側で「インストール」

新しい版が出ると、左下に知らせが出る（起動したときと 6 時間ごとに確かめる）。「更新する」を押すと、入れ替えて開き直す。手で入れ替えたときは、キーチェーンの確認が 1 回出るので「常に許可」を選ぶ。

## 中身
| 場所 | 内容 |
|---|---|
| `app/` | メーラー本体（Swift）。`ClaudeMailCore` は画面に依存しない部分で、Linux でもテストできる |
| `extension/` | Claude Desktop に入れる拡張機能（Node.js） |
| `scripts/build-app.sh` | Mac で `.app` と `.dmg` を作る |
| `scripts/check-app.sh` | 組み立てたアプリを動かし、ログインから送信、予定、拡張機能との連携まで確かめる |
| `scripts/check-update.sh` | 偽の新しい版への更新と、ログイン情報の引き継ぎを確かめる |
| `test/fake-google.mjs` | 自動テスト用の、Google の代わり。中のメールは架空 |

`app/`・`extension/`・`scripts/`・`test/` を push すると、GitHub Actions がテストと組み立てをして、画面の画像も残す。

新しい版を出すときは、`VERSION` を上げ、`CHANGELOG.md` に同じ番号の見出しと内容を書いて push する。push では試験だけを行い、公開はしない。試験に合格した `app/dist` の zip と dmg を、Releases の画面で手で公開する。Actions の「Mac アプリ」を手で実行したときだけ、試験の後に Actions が公開する。

## 自分の Mac で試験する
試験は GitHub の Mac で自動で行う（これも変えた所に関わる分だけ）。自分の Mac（Apple シリコン、macOS 15 以降）でも同じ試験ができ、順番待ちがない。

1. ターミナルに貼って準備する（最初の 1 回だけ。Apple の開発ツールと Node.js を入れ、`~/Claude/ClaudeMail` にソースを置き、続けて試験をする。macOS が出す「画面収録」と「アクセシビリティ」の許可だけは、手でオンにする）
   ```
   bash -c "$(curl -fsSL https://raw.githubusercontent.com/Barista9409/ClaudeMail/HEAD/scripts/setup-mac.sh)"
   ```
2. 2 回目からの試験：`~/Claude/ClaudeMail/scripts/test-mac.sh`。前に合格したときから変えた所に関わる試験だけを行う（決め方は `scripts/scope.sh`。全部なら `test-mac.sh all`、一部なら `test-mac.sh list` など）。途中でマウスが自動で動く

普段使っている ClaudeMail の設定やメールには触らない（見本の偽 Google につなぐ）。公開は手で行う。
