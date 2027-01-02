import AppKit
import ClaudeMailCore
import SwiftUI

/// 設定の中で、白い枠にまとめた 1 区切り。
struct SettingsCard<Content: View>: View {
    var title: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 15, weight: .bold))
            VStack(alignment: .leading, spacing: 12, content: content)
                .font(.system(size: 13)).padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
        }
    }
}

/// どのアカウントの設定か。1 つしかなければ出さない。
private struct AccountPicker: View {
    @EnvironmentObject var model: AppModel
    @Binding var email: String
    var body: some View {
        if model.accounts.count > 1 {
            Picker("アカウント", selection: $email) { ForEach(model.accounts) { Text($0.label).tag($0.email) } }.fixedSize()
        }
    }
}

/// 通知と署名。
struct MailPreferences: View {
    @EnvironmentObject var model: AppModel
    @State private var email = ""
    @State private var gmail = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("メール").font(.system(size: 22, weight: .bold))
            SettingsCard(title: "新着の通知") {
                Toggle("新しいメールが届いたら知らせる（ClaudeMail を開いている間、1 分ごとに確かめます）", isOn: $model.notifies)
                Toggle("プロモーションとソーシャルも知らせる", isOn: $model.notifiesAds).disabled(!model.notifies)
                Button("音や出し方を変える（システム設定）") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!) }
                    .buttonStyle(.plain).foregroundStyle(Theme.accent)
            }
            SettingsCard(title: "署名") {
                AccountPicker(email: $email)
                if let own = model.signatures[email] {
                    TextEditor(text: Binding(get: { own }, set: { model.signatures[email] = $0 }))
                        .font(.system(size: 13)).frame(height: 96).padding(6).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
                    Button("Gmail の署名を使う") { model.signatures[email] = nil }.buttonStyle(ActionStyle())
                } else {
                    Text(gmail.isEmpty ? "Gmail に署名がありません。" : "Gmail の署名を使います。").foregroundStyle(Theme.sub)
                    if !gmail.isEmpty { Text(gmail).lineLimit(6).padding(10).frame(maxWidth: .infinity, alignment: .leading).background(Theme.ground, in: RoundedRectangle(cornerRadius: 8)) }
                    Button("ここで書く") { model.signatures[email] = gmail }.buttonStyle(ActionStyle())
                }
                Text("送るときに、本文の下に付きます。書く画面で、1 通ずつ外せます。").font(.system(size: 12)).foregroundStyle(Theme.sub)
            }
            Spacer(minLength: 0)
        }
        .padding(28).frame(maxWidth: .infinity, minHeight: 420, alignment: .topLeading)
        .onAppear { if model.account(email) == nil { email = model.accounts.first?.email ?? "" } }
        .task(id: email) {
            gmail = ""
            guard !email.isEmpty else { return }
            let text = HTMLText.plain(await model.sender(email).signature)
            if !Task.isCancelled { gmail = text }
        }
    }
}

/// 自動の振り分けと、不在のときの自動返信。
struct AutomaticSettings: View {
    @EnvironmentObject var model: AppModel
    @State private var email = ""
    @State private var filters: [MailFilter]?
    @State private var reply: AutoReply?
    @State private var saved: AutoReply?
    @State private var adding = false
    @State private var form = Form()
    @State private var problem = ""
    @State private var working = false

    struct Form {
        var from = "", subject = "", words = "", label = ""
        var skipInbox = false, read = false, star = false
    }

    private var allowed: Bool { model.settingsAccounts.contains(email) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    Text("自動").font(.system(size: 22, weight: .bold))
                    Spacer()
                    AccountPicker(email: $email)
                }
                if !problem.isEmpty { Text(problem).font(.system(size: 13)).padding(10).frame(maxWidth: .infinity, alignment: .leading).background(Color(hex: 0xFBE9DC), in: RoundedRectangle(cornerRadius: 8)) }
                if !allowed, !email.isEmpty {
                    HStack(spacing: 12) {
                        Text("ここの設定を変えるには、Google の許可がもう 1 つ要ります（アカウントごとに 1 回）。").font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button(model.signingIn ? "ブラウザーで許可してください" : "許可する") { model.addAccount(hint: email, settings: true) }.buttonStyle(ActionStyle(primary: true)).disabled(model.signingIn)
                    }
                    .padding(12).background(Theme.marker, in: RoundedRectangle(cornerRadius: 10))
                }
                SettingsCard(title: "自動の振り分け") { sorting }
                SettingsCard(title: "不在のときの自動返信") { away }
                Text("どちらも Gmail が動かすので、Mac を閉じていても効きます。").font(.system(size: 12)).foregroundStyle(Theme.sub)
            }
            .padding(28)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading).frame(height: 620)
        .onAppear {
            if model.account(email) == nil { email = model.accounts.first?.email ?? "" }
            take()
        }
        .onChange(of: model.filterFrom) { take() }
        .task(id: email) { await load() }
    }

    /// メールの右クリックから来たときは、その差出人を入れておく。
    private func take() {
        guard let (account, from) = model.filterFrom.map({ ($0.account, $0.id) }) else { return }
        model.filterFrom = nil
        email = account
        form = Form(from: from)
        adding = true
    }

    @ViewBuilder private var sorting: some View {
        if let filters {
            if filters.isEmpty { Text("まだありません。").foregroundStyle(Theme.sub) }
            ForEach(filters) { f in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(f.condition).fontWeight(.semibold)
                        Text("→ " + f.effect(model.labels[email] ?? [])).foregroundStyle(Theme.sub)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("削除") {
                        guard Ask.sure("この振り分けを削除しますか？", "\(f.condition)\n→ \(f.effect(model.labels[email] ?? []))\n\nもう振り分けたメールは、そのままです。", button: "削除") else { return }
                        run { try await $0.deleteFilter(f.id) }
                    }
                    .buttonStyle(ActionStyle(small: true)).disabled(!allowed || working)
                }
                Divider()
            }
        } else if problem.isEmpty { ProgressView().controlSize(.small) }
        if adding { newFilter } else { Button("振り分けを追加") { adding = true }.buttonStyle(ActionStyle()).disabled(!allowed) }
    }

    private var newFilter: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("どのメールを").fontWeight(.semibold)
            line("差出人", $form.from, "例：news@example.com")
            line("件名", $form.subject, "この言葉を含む")
            line("含む語", $form.words, "本文なども探す")
            Text("どうする").fontWeight(.semibold).padding(.top, 4)
            HStack(spacing: 16) {
                Picker("ラベル", selection: $form.label) {
                    Text("付けない").tag("")
                    ForEach((model.labels[email] ?? []).filter(\.isUser)) { Text($0.name).tag($0.id) }
                }
                .fixedSize()
                Toggle("受信トレイに入れない", isOn: $form.skipInbox)
                Toggle("既読にする", isOn: $form.read)
                Toggle("スター", isOn: $form.star)
            }
            HStack {
                Button("追加", action: add).buttonStyle(ActionStyle(primary: true)).disabled(!ready || !allowed || working)
                Button("キャンセル") { adding = false; form = Form() }.buttonStyle(ActionStyle())
                Text("これから届くメールに効きます。").font(.system(size: 12)).foregroundStyle(Theme.sub)
            }
        }
    }
    private func line(_ title: String, _ text: Binding<String>, _ hint: String) -> some View {
        HStack { Text(title).frame(width: 60, alignment: .leading); TextField(title, text: text, prompt: Text(hint)).labelsHidden().textFieldStyle(.roundedBorder) }
    }
    private var ready: Bool {
        [form.from, form.subject, form.words].contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty } && (!form.label.isEmpty || form.skipInbox || form.read || form.star)
    }
    private func add() {
        func value(_ s: String) -> String? { let s = s.trimmingCharacters(in: .whitespaces); return s.isEmpty ? nil : s }
        let new = MailFilter(criteria: .init(from: value(form.from), subject: value(form.subject), query: value(form.words)),
                             action: .init(add: (form.label.isEmpty ? [] : [form.label]) + (form.star ? ["STARRED"] : []), remove: (form.skipInbox ? ["INBOX"] : []) + (form.read ? ["UNREAD"] : [])))
        run { try await $0.createFilter(new) } then: { adding = false; form = Form() }
    }

    @ViewBuilder private var away: some View {
        if let now = reply {
            let bind = Binding(get: { now }, set: { reply = $0 })
            Toggle("自動で返信する", isOn: bind.on)
            HStack(spacing: 16) {
                DatePicker("始まり", selection: Binding(get: { now.start ?? Date() }, set: { reply?.start = Calendar.current.startOfDay(for: $0) }), displayedComponents: .date).fixedSize()
                Toggle("終わりを決める", isOn: Binding(get: { now.end != nil }, set: { reply?.end = $0 ? day(after: max(now.start ?? Date(), Date())) : nil }))
                if let end = now.end {
                    DatePicker("この日まで", selection: Binding(get: { end.addingTimeInterval(-1) }, set: { reply?.end = day(after: $0) }), in: (now.start ?? .distantPast)..., displayedComponents: .date).fixedSize()
                }
            }
            .disabled(!now.on)
            TextField("件名", text: bind.subject, prompt: Text("件名（なくてもよい）")).labelsHidden().textFieldStyle(.roundedBorder).disabled(!now.on)
            TextEditor(text: bind.body).font(.system(size: 13)).frame(height: 90).padding(6).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border)).disabled(!now.on)
            Toggle("連絡先にある人だけに返す", isOn: bind.contactsOnly).disabled(!now.on)
            HStack {
                Button("保存") {
                    guard let new = reply else { return }
                    if new.on, (new.subject + new.body).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { problem = "自動返信の文を入れてください。"; return }
                    if let s = new.start, let e = new.end, e <= s { problem = "終わりの日を、始まりより後にしてください。"; return }
                    run(keeping: false) { try await $0.setAutoReply(new) }
                }
                .buttonStyle(ActionStyle(primary: true)).disabled(!allowed || working || reply == saved)
                if saved?.on == true { Text("自動返信は動いています").foregroundStyle(Theme.ok) }
            }
        } else if problem.isEmpty { ProgressView().controlSize(.small) }
    }
    private func day(after d: Date) -> Date { Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: d))! }

    private func load() async {
        (filters, reply, saved, problem) = (nil, nil, nil, "")
        guard !email.isEmpty else { return }
        do {
            let api = try model.gmail(email)
            async let list = api.filters()
            async let auto = api.autoReply()
            let (f, a) = try await (list, auto)
            guard !Task.isCancelled else { return }
            (filters, reply, saved) = (f, a, a)
        } catch is CancellationError {
        } catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }
    /// `keeping` なら、書きかけの自動返信を残す。
    private func run(keeping: Bool = true, _ job: @escaping (GmailAPI) async throws -> Void, then: @escaping () -> Void = {}) {
        working = true
        problem = ""
        let account = email
        Task {
            defer { working = false }
            do {
                try await job(try model.gmail(account))
                then()
                if account == email {
                    let draft = keeping && reply != saved ? reply : nil
                    await load()
                    if let draft, account == email, saved != nil { reply = draft }
                }
            } catch {
                if (error as? GoogleError)?.kind == .needsPermission { model.settingsAccounts.remove(account) }
                problem = error.localizedDescription
            }
        }
    }
}
