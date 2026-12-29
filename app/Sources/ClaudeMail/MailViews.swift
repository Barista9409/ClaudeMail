import ClaudeMailCore
import SwiftUI

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 1080
            HStack(spacing: 0) {
                Sidebar(calendar: model.calendar, updater: model.updater).frame(width: wide ? 220 : 196)
                if model.accounts.isEmpty {
                    Welcome()
                } else if model.screen == .calendar {
                    CalendarView(calendar: model.calendar)
                } else {
                    ThreadList().frame(width: wide ? 320 : 262)
                    Rectangle().fill(Theme.line).frame(width: 1)
                    detail
                }
            }
        }
        .overlay(alignment: .bottom) { ToastView() }
        .foregroundStyle(Theme.ink)
        .background(Color.white)
        .ignoresSafeArea()
        .preferredColorScheme(.light)
        .alert(item: $model.notice) { Alert(title: Text($0.title), message: Text($0.detail)) }
    }

    @ViewBuilder private var detail: some View {
        if let key = model.newKey {
            VStack(spacing: 0) {
                Text("新規メール").font(.system(size: 22, weight: .bold)).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(EdgeInsets(top: 24, leading: 32, bottom: 16, trailing: 32))
                Composer(key: key, tall: true)
            }
            .id(key)
        } else if let thread = model.selected {
            Reader(thread: thread).id(thread.id)
        } else {
            VStack {
                if model.selectedID != nil { ProgressView() } else { Text("メールを選んでください").foregroundStyle(Theme.sub) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// まだアカウントがないときの案内。
struct Welcome: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Google アカウントをつなぐ").font(.system(size: 22, weight: .bold))
            Text("Gmail と Google カレンダーを、この Mac から直接読み書きします。ログイン情報は、この Mac のキーチェーンだけに保存します。")
                .font(.system(size: 14)).foregroundStyle(Theme.sub).lineSpacing(5).fixedSize(horizontal: false, vertical: true)
            AccountSetup()
        }
        .frame(maxWidth: 560, alignment: .leading)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ToastView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if let toast = model.toast {
            HStack(spacing: 16) {
                Text(toast.text).font(.system(size: 13)).lineLimit(1)
                if let button = toast.button {
                    Button(button) { model.toast = nil; toast.action() }
                        .buttonStyle(.plain).font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.marker)
                }
            }
            .padding(.horizontal, 18).frame(height: 44)
            .foregroundStyle(Color.white)
            .background(Theme.ink, in: RoundedRectangle(cornerRadius: 10))
            .padding(.bottom, 20)
            .task(id: toast.id) {
                try? await Task.sleep(for: .seconds(6))
                if !Task.isCancelled, model.toast?.id == toast.id { model.toast = nil }
            }
        }
    }
}

private struct Sidebar: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var calendar: CalendarModel
    @ObservedObject var updater: Updater
    @State private var showCategories = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("表示", selection: $model.screen) {
                Text("メール").tag(AppModel.Screen.mail)
                Text("カレンダー").tag(AppModel.Screen.calendar)
            }
            .pickerStyle(.segmented).labelsHidden()
            Button { model.screen == .mail ? model.composeNew() : calendar.new() } label: {
                ActionLabel(title: model.screen == .mail ? "メールを書く" : "予定を追加", icon: model.screen == .mail ? "square.and.pencil" : "plus").frame(maxWidth: .infinity)
            }
            .buttonStyle(ActionStyle(primary: true)).disabled(model.accounts.isEmpty)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if model.screen == .mail { mail } else { calendars }
                }
            }
            UpdateBanner(updater: updater)
            SettingsLink {
                Label("設定", systemImage: "slider.horizontal.3").font(.system(size: 13)).padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(EdgeInsets(top: 44, leading: 10, bottom: 14, trailing: 10))
        .frame(maxHeight: .infinity)
        .background(Theme.side)
        .onChange(of: model.screen) { if model.screen == .calendar { calendar.reload() } }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Theme.sub).padding(EdgeInsets(top: 14, leading: 10, bottom: 4, trailing: 0))
    }

    @ViewBuilder private var mail: some View {
        ForEach(Folder.main, id: \.self) { f in folder(f) { Image(systemName: Self.icon(f)) } }
        Button { showCategories.toggle() } label: {
            row(false, "カテゴリ", 0) { Image(systemName: showCategories ? "chevron.down" : "chevron.right") }
        }
        .buttonStyle(.plain)
        if showCategories { ForEach(Folder.categories, id: \.self) { f in folder(f) { Image(systemName: "tag") }.padding(.leading, 12) } }

        heading("アカウント")
        if model.accounts.count > 1 { account(nil) }
        ForEach(model.accounts) { account($0) }

        let labels = model.accounts.filter { model.filter == nil || $0.email == model.filter }
            .flatMap { a in (model.labels[a.email] ?? []).filter(\.isUser).map { l in LabelItem(folder: .label(account: a.email, id: l.id, name: l.name), account: a) } }
        if !labels.isEmpty {
            heading("ラベル")
            ForEach(labels) { l in folder(l.folder) { Image(systemName: "tag.fill").foregroundStyle(Theme.account(l.account)) } }
        }
    }

    private func folder(_ f: Folder, @ViewBuilder icon: @escaping () -> some View) -> some View {
        Button { model.open(f) } label: { row(model.folder == f, f.name, model.count(f), icon: icon) }.buttonStyle(.plain)
            .accessibilityAddTraits(model.folder == f ? .isSelected : [])
    }

    private func account(_ a: Account?) -> some View {
        let on = model.filter == a?.email
        return Button { model.show(account: a?.email) } label: {
            row(on, a?.label ?? "すべてのアカウント", 0) {
                if let a, model.errors[a.email] != nil {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color(hex: 0xB4540A))
                } else if let a { AccountDot(account: a) } else { Image(systemName: "person.2") }
            }
        }
        .buttonStyle(.plain).help(a.flatMap { model.errors[$0.email]?.message } ?? a?.email ?? "")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func row(_ on: Bool, _ title: String, _ count: Int, @ViewBuilder icon: () -> some View) -> some View {
        HStack(spacing: 8) {
            icon().font(.system(size: 12)).frame(width: 18)
            Text(title).font(.system(size: 13, weight: on ? .semibold : .regular)).lineLimit(1)
            Spacer(minLength: 0)
            if count > 0 { Text("\(count)").font(.system(size: 12)).foregroundStyle(Theme.sub) }
        }
        .padding(.horizontal, 10).frame(height: 30)
        .background(on ? Theme.selected : .clear, in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
    }

    @ViewBuilder private var calendars: some View {
        ForEach(model.accounts) { a in
            heading(a.label)
            ForEach(calendar.calendars.filter { $0.account == a.email }) { c in
                let on = calendar.isShown(c)
                Button { calendar.toggle(c) } label: {
                    row(false, c.name, 0) { Image(systemName: on ? "checkmark.square.fill" : "square").font(.system(size: 14)).foregroundStyle(Color(css: c.color)) }
                }
                .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private static func icon(_ f: Folder) -> String {
        ["INBOX": "tray", "STARRED": "star", "IMPORTANT": "bookmark", "SENT": "paperplane", "DRAFT": "doc", "SPAM": "exclamationmark.octagon", "TRASH": "trash"][f.labelID ?? ""] ?? "archivebox"
    }
}

private struct UpdateBanner: View {
    @ObservedObject var updater: Updater

    var body: some View {
        VStack(spacing: 0) {
            if case .working(let text) = updater.state {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text(text).font(.system(size: 12)) }.padding(8)
            } else if let new = updater.found {
                Button { updater.asking = true } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("新しい版 \(new.version) があります").font(.system(size: 12))
                        Text("更新する").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.accent)
                    }
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.marker, in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .alert("ClaudeMail \(updater.found?.version ?? "") に更新しますか？", isPresented: $updater.asking) {
            Button("更新して再起動") { updater.install() }
            Button("あとで", role: .cancel) {}
        } message: { Text(updater.found?.notes ?? "") }
        .background {
            Color.clear.alert("更新", isPresented: Binding(get: { updater.problem != nil }, set: { if !$0 { updater.problem = nil } })) {
                Button("OK") {}
            } message: { Text(updater.problem ?? "") }
        }
    }
}

private struct LabelItem: Identifiable {
    var id: Folder { folder }
    var folder: Folder
    var account: Account
}

private struct ThreadList: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(model.folder.name).font(.system(size: 15, weight: .bold)).lineLimit(1)
                Spacer()
                if model.loading { ProgressView().controlSize(.small) }
                IconButton(title: "新しいメールを確かめる（⌘R）", icon: "arrow.clockwise") { model.refresh(quiet: false) }
            }
            .padding(EdgeInsets(top: 12, leading: 14, bottom: 4, trailing: 8))
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.sub)
                TextField("\(model.folder.name)を検索", text: $model.query).textFieldStyle(.plain).font(.system(size: 13)).onSubmit { model.search() }
                if !model.searched.isEmpty {
                    Button { model.query = ""; model.search() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.sub) }
                        .buttonStyle(.plain).accessibilityLabel("検索をやめる")
                }
            }
            .padding(.horizontal, 10).frame(height: 34)
            .background(Theme.side, in: RoundedRectangle(cornerRadius: 8))
            .padding(EdgeInsets(top: 0, leading: 14, bottom: 10, trailing: 14))
            ForEach(model.shownAccounts.filter { model.errors[$0.email] != nil }) { a in
                Text("\(a.label)：\(model.errors[a.email]?.message ?? "")").font(.system(size: 12)).padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading).background(Color(hex: 0xFBE9DC))
            }
            let threads = model.visibleThreads
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(threads) { ThreadRow(thread: $0, selected: model.selectedID == $0.id) }
                    if model.hasMore { Button("続きを読み込む") { model.loadMore() }.buttonStyle(ActionStyle()).padding(16) }
                }
                if threads.isEmpty, !model.loading {
                    Text(model.searched.isEmpty ? "メールはありません" : "見つかりませんでした").font(.system(size: 13)).foregroundStyle(Theme.sub).padding(24)
                }
            }
        }
        .background(Theme.list)
    }
}

private struct ThreadRow: View {
    @EnvironmentObject var model: AppModel
    var thread: MailThread
    var selected: Bool

    var body: some View {
        Button { model.select(thread.id) } label: {
            HStack(alignment: .top, spacing: 10) {
                AccountDot(account: model.account(thread.account), size: 8).padding(.top, 5)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(thread.people(outgoing: model.folder.isOutgoing)).font(.system(size: 13, weight: thread.unread ? .bold : .regular))
                        Spacer(minLength: 4)
                        if thread.starred { Image(systemName: "star.fill").font(.system(size: 11)).foregroundStyle(Color(hex: 0xB98900)).accessibilityLabel("スター付き") }
                        Text(Dates.short(thread.date)).font(.system(size: 12)).foregroundStyle(Theme.sub).fixedSize()
                    }
                    Text(thread.subject).font(.system(size: 13, weight: thread.unread ? .semibold : .regular))
                    HStack {
                        Text(thread.snippet).font(.system(size: 12)).foregroundStyle(Theme.sub)
                        Spacer(minLength: 0)
                        if model.outgoing[thread.id] != nil || thread.labels.contains("DRAFT") {
                            Text("下書き").font(.system(size: 12)).padding(.horizontal, 6).fixedSize()
                                .background(Theme.marker, in: RoundedRectangle(cornerRadius: 4))
                        }
                    }
                }
                .lineLimit(1)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(selected ? Theme.selected : .clear)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

enum Dates {
    private static func text(_ date: Date, _ format: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = format
        return f.string(from: date)
    }
    static func short(_ d: Date) -> String {
        let c = Calendar(identifier: .gregorian)
        if c.isDateInToday(d) { return text(d, "H:mm") }
        return text(d, c.isDate(d, equalTo: Date(), toGranularity: .year) ? "M月d日" : "yyyy/M/d")
    }
    static func long(_ d: Date) -> String { text(d, "yyyy年M月d日(E) H:mm") }
    static func time(_ d: Date) -> String { text(d, "H:mm") }
    static func month(_ d: Date) -> String { text(d, "yyyy年M月") }
    static func weekday(_ d: Date) -> String { text(d, "E") }
}

private struct Reader: View {
    @EnvironmentObject var model: AppModel
    var thread: MailThread
    @State private var opened: Set<String> = []

    private var composing: Bool { model.composing.contains(thread.id) && model.outgoing[thread.id] != nil }
    private var messages: [MailMessage] { model.outgoing[thread.id] == nil ? thread.messages : thread.messages.filter { !$0.isDraft } }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(thread.subject).font(.system(size: 22, weight: .bold)).textSelection(.enabled)
                    ForEach(messages) { m in
                        let last = m.id == messages.last?.id
                        MessageCard(thread: thread, message: m, open: last || opened.contains(m.id)) {
                            if opened.remove(m.id) == nil { opened.insert(m.id) }
                        }
                    }
                }
                .frame(maxWidth: 760, alignment: .leading)
                .padding(EdgeInsets(top: 24, leading: 28, bottom: 24, trailing: 28))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let activity = model.activity[thread.id] {
                Label(activity, systemImage: "bubble.left").font(.system(size: 12)).foregroundStyle(Theme.sub)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 28).padding(.vertical, 6)
            }
            if composing { Composer(key: thread.id, tall: false) } else { askPanel }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var toolbar: some View {
        HStack(spacing: 2) {
            let labels = thread.labels
            if labels.contains("TRASH") || labels.contains("SPAM") {
                IconButton(title: "受信トレイに戻す", icon: "tray.and.arrow.down") { model.move(thread.id, .inbox) }
            } else {
                if labels.contains("INBOX") { IconButton(title: "アーカイブ", icon: "archivebox") { model.move(thread.id, .archive) } }
                else { IconButton(title: "受信トレイに入れる", icon: "tray.and.arrow.down") { model.move(thread.id, .inbox) } }
                IconButton(title: "ゴミ箱に入れる", icon: "trash") { model.move(thread.id, .trash) }
            }
            IconButton(title: thread.starred ? "スターを外す" : "スターを付ける", icon: thread.starred ? "star.fill" : "star") {
                if thread.starred { model.change(thread.id, remove: ["STARRED"]) } else { model.change(thread.id, add: ["STARRED"]) }
            }
            Menu {
                Button(thread.unread ? "既読にする" : "未読にする") {
                    if thread.unread { model.change(thread.id, remove: ["UNREAD"]) } else { model.change(thread.id, add: ["UNREAD"]) }
                }
                if !labels.contains("SPAM") { Button("迷惑メールにする") { model.move(thread.id, .spam) } }
                Menu("ラベル") {
                    ForEach((model.labels[thread.account] ?? []).filter(\.isUser)) { l in
                        Toggle(l.name, isOn: Binding(get: { labels.contains(l.id) }, set: { on in
                            if on { model.change(thread.id, add: [l.id]) } else { model.change(thread.id, remove: [l.id]) }
                        }))
                    }
                }
            } label: { Image(systemName: "ellipsis").frame(width: 32, height: 32) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("ほかの操作").accessibilityLabel("ほかの操作")
            Spacer(minLength: 8)
            Button { model.ask(composing ? .rewrite : .summary) } label: {
                ActionLabel(title: composing ? "書き直しを頼む" : "Claude に聞く", icon: "bubble.left", key: "⌘J")
            }
            .buttonStyle(ActionStyle(primary: !composing))
        }
        .padding(.horizontal, 16).frame(height: 56)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    private var askPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { replyButtons; Spacer(); claudeButtons }
                VStack(alignment: .leading, spacing: 8) { HStack(spacing: 8) { replyButtons }; HStack(spacing: 8) { claudeButtons } }
                VStack(alignment: .leading, spacing: 8) { replyMenu; claudeMenu }
            }
            Text("Claude のボタンを押すと Claude Desktop が開きます。そこで Enter を押すまで、メールの内容は渡りません。")
                .font(.system(size: 12)).foregroundStyle(Theme.sub).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.ground, in: RoundedRectangle(cornerRadius: 12))
        .padding(EdgeInsets(top: 4, leading: 20, bottom: 20, trailing: 20))
        .disabled(thread.latest == nil)
    }

    @ViewBuilder private var replyButtons: some View {
        if model.outgoing[thread.id] != nil {
            Button { model.startReply() } label: { ActionLabel(title: "書きかけを開く", icon: "square.and.pencil") }.buttonStyle(ActionStyle())
        } else {
            Button { model.startReply() } label: { ActionLabel(title: "返信", icon: "arrowshape.turn.up.left") }.buttonStyle(ActionStyle())
            Button("全員に返信") { model.startReply(.replyAll) }.buttonStyle(ActionStyle())
            Button("転送") { model.startReply(.forward) }.buttonStyle(ActionStyle())
        }
    }
    @ViewBuilder private var claudeButtons: some View {
        Button { model.ask(.reply) } label: { ActionLabel(title: "Claude が下書き", icon: "bubble.left", key: "⌘⇧R") }.buttonStyle(ActionStyle(primary: true))
        Menu("ほかの頼み方") { claudeItems }.fixedSize()
    }
    @ViewBuilder private var claudeItems: some View {
        Button("要点と注意点") { model.ask(.summary) }
        Button("断りの返信") { model.ask(.decline) }
        Button("日程を調整") { model.ask(.schedule) }
    }
    private var replyMenu: some View {
        Menu("返信・転送") {
            Button("返信") { model.startReply() }
            Button("全員に返信") { model.startReply(.replyAll) }
            Button("転送") { model.startReply(.forward) }
        }
    }
    private var claudeMenu: some View { Menu("Claude に頼む") { Button("返信を下書き") { model.ask(.reply) }; claudeItems } }
}

private struct MessageCard: View {
    @EnvironmentObject var model: AppModel
    var thread: MailThread
    var message: MailMessage
    var open: Bool
    var toggle: () -> Void
    @State private var allowRemote = false
    @State private var images: [String: String] = [:]

    private var hasRemote: Bool {
        message.html?.range(of: #"(src|background)\s*=\s*["']?\s*https?:|url\(\s*["']?https?:"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button(action: toggle) { header }.buttonStyle(.plain)
            if open {
                content
                ForEach(message.attachments) { file in
                    Button { model.download(file, account: thread.account) } label: {
                        Label("\(file.name)（\(ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))）", systemImage: "paperclip")
                    }
                    .buttonStyle(ActionStyle()).help("ダウンロードする")
                }
                if message.isDraft { Button("下書きの続きを書く") { model.resume(message, in: thread) }.buttonStyle(ActionStyle(primary: true)) }
            }
        }
        .padding(.bottom, 6)
        .task(id: open) { if open, !message.inlineImages.isEmpty, images.isEmpty { images = await model.inlineImages(message, account: thread.account) } }
    }

    @ViewBuilder private var content: some View {
        if let html = message.html {
            if hasRemote, !allowRemote {
                HStack(spacing: 8) {
                    Text("外部の画像は止めています（開いたことが相手に伝わるのを防ぐため）").font(.system(size: 12)).foregroundStyle(Theme.sub).fixedSize(horizontal: false, vertical: true)
                    Button("画像を表示") { allowRemote = true }.buttonStyle(ActionStyle())
                }
            }
            HTMLView(html: html, images: images, allowRemote: allowRemote)
        } else {
            Text(Self.linked(message.text)).font(.system(size: 15)).lineSpacing(7).textSelection(.enabled).tint(Theme.accent)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            let color = Theme.account(model.account(thread.account))
            Text(String(message.from.display.first ?? "？")).font(.system(size: 14, weight: .bold))
                .foregroundStyle(color).frame(width: 36, height: 36)
                .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 9)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(message.isDraft ? "下書き" : message.from.display).font(.system(size: 13, weight: .semibold))
                    if !message.from.name.isEmpty, open { Text(message.from.email).font(.system(size: 12)).foregroundStyle(Theme.sub) }
                }
                Text(open ? "宛先：" + MailAddress.parse([message.to, message.cc].filter { !$0.isEmpty }.joined(separator: ", ")).map(\.display).joined(separator: "、")
                     : message.text.replacingOccurrences(of: "\n", with: " ")).font(.system(size: 12)).foregroundStyle(Theme.sub)
            }
            .lineLimit(1)
            Spacer(minLength: 4)
            Text(open ? Dates.long(message.date) : Dates.short(message.date)).font(.system(size: 12)).foregroundStyle(Theme.sub).fixedSize()
        }
        .contentShape(Rectangle())
    }

    private static func linked(_ text: String) -> AttributedString {
        let s = NSMutableAttributedString(string: text)
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        for hit in detector?.matches(in: text, range: NSRange(location: 0, length: s.length)) ?? [] {
            if let url = hit.url { s.addAttribute(.link, value: url, range: hit.range) }
        }
        return AttributedString(s)
    }
}
