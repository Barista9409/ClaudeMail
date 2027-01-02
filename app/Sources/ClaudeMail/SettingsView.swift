import AppKit
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        TabView(selection: $model.settingsTab) {
            AccountSettings().tabItem { Label("アカウント", systemImage: "person.crop.circle") }.tag("accounts")
            MailPreferences().tabItem { Label("メール", systemImage: "envelope") }.tag("mail")
            GroupSettings().tabItem { Label("分け方と旗", systemImage: "rectangle.grid.1x2") }.tag("groups")
            AutomaticSettings().tabItem { Label("自動", systemImage: "wand.and.stars") }.tag("automatic")
            ClaudeSettings().tabItem { Label("Claude", systemImage: "bubble.left") }.tag("claude")
        }
        .foregroundStyle(Theme.ink)
        .frame(width: 720)
        .background(Theme.ground)
        .preferredColorScheme(.light)
    }
}

/// クライアントのファイルを選び、ログインするまで。最初の案内と設定で使う。
struct AccountSetup: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.vault.client == nil {
                Text("最初の 1 回だけ、Google Cloud で自分用の接続の準備が要ります（10 分ほど）。").font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("手順を見る") { NSWorkspace.shared.open(URL(string: "https://github.com/Barista9409/ClaudeMail/blob/HEAD/docs/google-setup.md")!) }.buttonStyle(ActionStyle())
                    Button("ダウンロードした JSON を選ぶ") { choose() }.buttonStyle(ActionStyle(primary: true))
                }
            } else {
                HStack(spacing: 8) {
                    Button(model.accounts.isEmpty ? "Google でログイン" : "アカウントを追加") { model.addAccount() }
                        .buttonStyle(ActionStyle(primary: true)).disabled(model.signingIn)
                    if model.signingIn {
                        ProgressView().controlSize(.small)
                        Text("ブラウザーで許可してください").font(.system(size: 12)).foregroundStyle(Theme.sub)
                        Button("キャンセル") { model.cancelSignIn() }.buttonStyle(ActionStyle())
                    } else {
                        Button("接続のファイルを選び直す") { choose() }.buttonStyle(ActionStyle())
                    }
                }
                Text("「このアプリは Google で確認されていません」と出たら、「詳細」→「ClaudeMail（安全ではないページ）に移動」を押し、すべての項目にチェックを入れてください。")
                    .font(.system(size: 12)).foregroundStyle(Theme.sub).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.message = "Google Cloud からダウンロードした client_secret_….json を選んでください"
        if panel.runModal() == .OK, let url = panel.url { model.importClient(url) }
    }
}

private struct AccountSettings: View {
    @EnvironmentObject var model: AppModel
    @State private var removing: Account?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Google アカウント").font(.system(size: 22, weight: .bold))
            if !model.accounts.isEmpty {
                VStack(spacing: 0) {
                    ForEach(model.accounts) { a in
                        AccountRow(account: a) { removing = a }
                        if a.id != model.accounts.last?.id { Divider() }
                    }
                }
                .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
            }
            AccountSetup()
            Toggle("メールの中の外部の画像を、いつも表示する（開いたことが相手に伝わります）", isOn: $model.alwaysImages).font(.system(size: 13))
            Spacer(minLength: 0)
        }
        .padding(28).frame(maxWidth: .infinity, minHeight: 420, alignment: .topLeading)
        .alert("\(removing?.email ?? "") を外しますか？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { a in
            Button("外す", role: .destructive) { model.removeAccount(a.email) }
            Button("キャンセル", role: .cancel) {}
        } message: { _ in Text("この Mac からログイン情報を消します。Gmail のメールや予定は消えません。") }
    }
}

private struct AccountRow: View {
    @EnvironmentObject var model: AppModel
    var account: Account
    var remove: () -> Void
    @State private var label = ""
    var body: some View {
        HStack(spacing: 12) {
            if model.accounts.count > 1 {
                VStack(spacing: 0) {
                    IconButton(title: "「\(account.label)」を上へ", icon: "chevron.up") { model.stepAccount(account.email, -1) }.disabled(model.accounts.first?.email == account.email)
                    IconButton(title: "「\(account.label)」を下へ", icon: "chevron.down") { model.stepAccount(account.email, 1) }.disabled(model.accounts.last?.email == account.email)
                }
            }
            AccountDot(account: account, size: 14)
            VStack(alignment: .leading, spacing: 3) {
                TextField("呼び名", text: $label).textFieldStyle(.roundedBorder).frame(width: 220).onSubmit { model.rename(account.email, to: label) }
                Text(model.errors[account.email]?.message ?? account.email).font(.system(size: 12)).foregroundStyle(Theme.sub)
            }
            Spacer()
            if label != account.label { Button("呼び名を保存") { model.rename(account.email, to: label) }.buttonStyle(ActionStyle()) }
            if model.errors[account.email]?.kind == .signInAgain { Button("ログインし直す") { model.addAccount(hint: account.email) }.buttonStyle(ActionStyle(primary: true)) }
            Button("外す", action: remove).buttonStyle(ActionStyle())
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .onAppear { label = account.label }
        .onChange(of: account.label) { label = account.label }
    }
}

private struct ClaudeSettings: View {
    @EnvironmentObject var model: AppModel
    @State private var claudeFound = false
    @State private var seen: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("Claude とつなぐ").font(.system(size: 22, weight: .bold))
            section("準備") {
                row(claudeFound, "Claude Desktop", claudeFound ? "見つかりました。ログインは Claude の画面で行います" : "見つかりません。claude.com/download から入れてください") {
                    Button("開く") { if let url = AppModel.claudeApp { NSWorkspace.shared.open(url) } }.buttonStyle(ActionStyle()).disabled(!claudeFound)
                }
                Divider()
                row(seen != nil, "ClaudeMail の拡張機能", seen.map { "最後に動いた日時：\($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Claude Desktop に入れると、渡したメールを読めるようになります") {
                    Button(seen == nil ? "入れる" : "入れ直す") { model.installExtension() }.buttonStyle(ActionStyle(primary: seen == nil))
                }
            }
            section("自動連携") {
                row(model.linked && model.courierAllowed == true, "Claude で Enter を押す部品（ClaudeMail Helper）", model.courierAllowed == true ? "使えます。Claude に頼むとすぐ送ります" : "「アクセシビリティ」でオンにすると、Claude で Enter を押さなくて済みます") {
                    Button("許可する") { model.allowCourier() }.buttonStyle(ActionStyle()).disabled(seen == nil || model.courierAllowed == true)
                }
            }
            section("Claude ができること") {
                row(true, "渡したメールを読む", "ほかのメールや、ほかのアカウントは読めません") { EmptyView() }
                Divider()
                row(true, "返信欄に下書きを入れる", "書きかけの文があるときは、置き換える前に確認します") { EmptyView() }
                Divider()
                row(true, "書き方のメモを読む", model.knowledgeFile.lastPathComponent) {
                    Button("書き換える") { NSWorkspace.shared.open(model.knowledgeFile) }.buttonStyle(ActionStyle())
                    Button("ファイルを選ぶ") { chooseKnowledge() }.buttonStyle(ActionStyle())
                }
            }
            Text("ClaudeMail から、Claude が送信・削除・転送をすることはできません。日程登録とメモの保存は、Claude につないだ Google カレンダーと GitHub を使います。").font(.system(size: 13)).foregroundStyle(Theme.sub).fixedSize(horizontal: false, vertical: true)
            Toggle("拡張機能を使わず、本文を指示に入れて渡す", isOn: $model.alwaysInline).font(.system(size: 13))
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .onAppear { refresh(); model.recheckCourier(always: true) }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.recheckCourier() }
    }

    private func refresh() {
        claudeFound = AppModel.claudeApp != nil
        seen = AppModel.extensionSeen
    }

    private func chooseKnowledge() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        panel.message = "文章だけのファイル（.md または .txt）を選んでください"
        if panel.runModal() == .OK, let url = panel.url { model.knowledgeFile = url }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 15, weight: .bold))
            VStack(spacing: 0) { content() }
                .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
        }
    }

    private func row(_ ok: Bool, _ title: String, _ detail: String, @ViewBuilder action: () -> some View) -> some View {
        HStack(spacing: 14) {
            Image(systemName: ok ? "checkmark" : "circle").foregroundStyle(ok ? Theme.ok : Theme.sub).frame(width: 16)
                .accessibilityLabel(ok ? "できています" : "まだです")
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(Theme.sub)
            }
            Spacer()
            action()
        }
        .padding(.horizontal, 18).padding(.vertical, 13)
    }
}
