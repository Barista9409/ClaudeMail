# Google につなぐ準備（最初の 1 回だけ、10 分ほど）

ClaudeMail が Gmail とカレンダーを読み書きするための「接続の鍵」を、自分の Google Cloud で作る。無料。**Mac のブラウザー**で行う。
家族も同じファイルを使えるので、作るのは 1 人だけでよい。画面の言葉は変わることがある（2026-12-29 に英語の公式ページで確認。日本語の名前は推測）。

## 1. プロジェクトを作る
[プロジェクトの作成](https://console.cloud.google.com/projectcreate) を開き、名前を `ClaudeMail` にして「作成」。できたら、画面の上でこのプロジェクトを選ぶ。

## 2. 2 つの API を有効にする
それぞれ開いて「有効にする（Enable）」を押す。
- [Gmail API](https://console.cloud.google.com/apis/library/gmail.googleapis.com)
- [Google Calendar API](https://console.cloud.google.com/apis/library/calendar-json.googleapis.com)

## 3. ログイン画面を設定する
1. [Google Auth Platform](https://console.cloud.google.com/auth/overview) を開き、「開始（Get started）」を押す
2. アプリ名は `ClaudeMail`、メールアドレスは自分のもの
3. 対象（Audience）は **外部（External）**。「個人用（Personal）」は 1 アカウントしか使えず、後で変えられないので選ばない
4. 連絡先に自分のメールアドレスを入れ、同意して「作成」

## 4. 「本番」にする
1. [ブランディング（Branding）](https://console.cloud.google.com/auth/branding) を開き、次のように入れて「保存（Save）」

| 欄 | 入れるもの |
|---|---|
| アプリ名 | `ClaudeMail` |
| ユーザーサポートメール | 自分のメールアドレスを選ぶ |
| ロゴ | **入れない**（入れると審査が必要になる） |
| ホームページ | `https://github.com/Barista9409/ClaudeMail` |
| プライバシーポリシー | `https://github.com/Barista9409/ClaudeMail/blob/HEAD/docs/privacy.md` |
| 利用規約 | `https://github.com/Barista9409/ClaudeMail/blob/HEAD/docs/terms.md` |
| 承認済みドメイン | `github.com` |
| デベロッパーの連絡先 | 自分のメールアドレス |

2. [対象（Audience）](https://console.cloud.google.com/auth/audience) を開き、「アプリを公開（Publish app）」を押す

「テスト中」のままだと、7 日ごとにログインし直しになる。審査は申し込まなくてよい。公開しても、この鍵のファイルを持つ人しか使えない。

## 5. 接続の鍵を作る
1. [クライアント（Clients）](https://console.cloud.google.com/auth/clients) →「クライアントを作成（Create client）」
2. 種類は **デスクトップ アプリ（Desktop app）**、名前は `ClaudeMail` →「作成」
3. 出てきた画面で **JSON をダウンロード**する。中の鍵は、このときしか見られない（なくしたら作り直せばよい）

## 6. ClaudeMail でログインする
1. ClaudeMail の「ダウンロードした JSON を選ぶ」で、`client_secret_….json` を選ぶ
2. 「Google でログイン」を押し、ブラウザーでアカウントを選ぶ
3. 「このアプリは Google で確認されていません」と出たら「詳細」→「ClaudeMail に移動」。自分で作ったアプリなので問題ない
4. **すべての項目にチェックを入れて**「続行」
5. 自動の振り分けと自動返信を変えたいときだけ、設定の「自動」→「許可する」で、もう一度同じように許可する
6. 予定に付いた Google ドライブの写真などをアプリの中で見たいときだけ、[Google Drive API](https://console.cloud.google.com/apis/library/drive.googleapis.com) を有効にし、予定の「許可する」で同じように許可する
7. 2 つ目からは、設定（`⌘,`）→「アカウントを追加」

## 注意
- JSON のファイルは、公開の場所やこのリポジトリに置かない
- 会社や学校のアカウントは、管理者が止めていると使えない
- Gmail のパスワードを変えると、ログインし直しになる
