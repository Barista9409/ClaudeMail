import ClaudeMailCore
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    /// 利用者が動かした一覧の幅。0 は、窓の幅に合わせておまかせ。
    @AppStorage("listWidth") private var chosen = 0.0

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let open = model.sidebar || model.accounts.isEmpty
            let side: CGFloat = !open ? 0 : width < 1080 ? 196 : width < 1600 ? 220 : 244
            let list = chosen > 0 ? min(max(chosen, 240), (width - side) * 0.5) : width < 1080 ? 262 : width < 1600 ? 320 : 400
            HStack(spacing: 0) {
                if open { Sidebar(calendar: model.calendar, updater: model.updater).frame(width: side) }
                if model.accounts.isEmpty {
                    Welcome()
                } else {
                    let away = model.screen == .calendar
                    ZStack {
                        // カレンダーを見ている間も残しておき、戻ったときに読んでいた所から続けられるようにする。
                        HStack(spacing: 0) {
                    ThreadList().frame(width: list)
                    Rectangle().fill(Theme.line).frame(width: 1)
                        .overlay {
                            Color.clear.frame(width: 9).contentShape(Rectangle()).pointerStyle(.columnResize)
                                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { chosen = max($0.location.x - side, 240) })
                                .onTapGesture(count: 2) { chosen = 0 }
                                .help("ドラッグで幅を変える。ダブルクリックで元に戻る")
                        }
                        .zIndex(1)
                    detail
                        }
                        .opacity(away ? 0 : 1).disabled(away).accessibilityHidden(away)
                        if away { CalendarView(calendar: model.calendar).padding(.top, open ? 0 : 24).background(Color.white) }
                    }
                }
            }
        }
        .onGeometryChange(for: Bool?.self) { $0.size.width > 0 ? $0.size.width < 820 : nil } action: { if let narrow = $0 { model.fold(narrow) } }
        .overlay(alignment: .bottomLeading) { ToastView() }
        .foregroundStyle(Theme.ink)
        .background(Color.white)
        .ignoresSafeArea()
        .preferredColorScheme(.light)
        .sheet(isPresented: Binding(get: { model.sweepOpen }, set: { if !$0 { model.endSweep() } })) { DraftSweep() }
        .sheet(isPresented: $model.sideEditing) { SideEditor() }
        .onAppear { model.opener = openWindow }
    }

    @ViewBuilder private var detail: some View {
        if model.picked.count > 1 {
            BulkPanel(keys: model.targets)
        } else if let key = model.newKey {
            VStack(spacing: 0) {
                Text("新規メール").font(.system(size: 22, weight: .bold)).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(EdgeInsets(top: 24, leading: 24, bottom: 12, trailing: 24))
                Composer(key: key, isNew: true)
            }
            .frame(maxWidth: 960).frame(maxWidth: .infinity)
            .id(key)
        } else if let thread = model.selected {
            Reader(thread: thread).id(thread.id)
        } else {
            VStack {
                if let key = model.selectedID, let why = model.unopened[key] {
                    Text("メールを開けませんでした").font(.system(size: 15, weight: .bold))
                    Text(why).font(.system(size: 13)).foregroundStyle(Theme.sub)
                    Button("もう一度") { model.retry(key) }.buttonStyle(ActionStyle()).padding(.top, 8)
                } else if model.selectedID != nil { ProgressView() } else { Text("メールを選んでください").foregroundStyle(Theme.sub) }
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

struct ToastView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        // 右側の下端には、Claude の欄や「送信」がある。隠さないよう、Gmail と同じ左下に出す。
        VStack(alignment: .leading, spacing: 8) {
            if let toast = model.outbox { bar(toast) { toast.action() } }
            if let toast = model.toast {
                bar(toast) { model.toast = nil; toast.action() }
                    .task(id: toast.id) {
                        try? await Task.sleep(for: .seconds(6))
                        if !Task.isCancelled, model.toast?.id == toast.id { model.toast = nil }
                    }
            }
        }
        .padding(14)
    }

    private func bar(_ toast: AppModel.Toast, _ action: @escaping () -> Void) -> some View {
            HStack(spacing: 16) {
                Text(toast.text).font(.system(size: 13)).lineLimit(1)
                if let button = toast.button {
                    Button(button, action: action)
                        .buttonStyle(.plain).font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.marker)
                }
            }
            .padding(.horizontal, 18).frame(height: 44)
            .foregroundStyle(Color.white)
            .background(Theme.ink, in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct Sidebar: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var calendar: CalendarModel
    @ObservedObject var updater: Updater
    @State private var showCategories = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("表示", selection: Binding(get: { model.screen }, set: { $0 == .mail ? model.showMail() : model.showCalendar() })) {
                Text("メール").tag(AppModel.Screen.mail)
                Text("カレンダー").tag(AppModel.Screen.calendar)
            }
            .pickerStyle(.segmented).labelsHidden()
            Button { model.screen == .mail ? model.composeNew() : calendar.new() } label: {
                ActionLabel(title: model.screen == .mail ? "メールを書く" : "予定を追加", icon: model.screen == .mail ? "square.and.pencil" : "plus")
            }
            .buttonStyle(ActionStyle(primary: true, wide: true)).disabled(model.accounts.isEmpty)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if model.screen == .mail { mail } else { calendars }
                }
            }
            UpdateBanner(updater: updater)
            HStack(spacing: 0) {
            SettingsLink {
                Label("設定", systemImage: "slider.horizontal.3").font(.system(size: 13)).padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !model.accounts.isEmpty { IconButton(title: "左の欄を隠す（⌃⌘S）", icon: "sidebar.left") { model.sidebar = false } }
            }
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
        ForEach(model.side.shown(AppModel.mainKeys), id: \.self) { key in
            if let f = Folder.main.first(where: { $0.sideKey == key }) {
                folder(f, in: AppModel.mainKeys) { Image(systemName: Self.icon(f)) }
            } else {
                Button { showCategories.toggle() } label: {
                    row(false, "カテゴリ", "") { Image(systemName: showCategories ? "chevron.down" : "chevron.right") }
                }
                .buttonStyle(.plain).contextMenu { SideMenu(key: key, all: AppModel.mainKeys) }
                if showCategories { ForEach(Folder.categories, id: \.self) { f in folder(f) { Image(systemName: "tag") }.padding(.leading, 12) } }
            }
        }

        let owners = model.accounts.filter { model.filter == nil || $0.email == model.filter }
        let labels = model.labelFolders, keys = labels.map(\.folder.sideKey)
        if !owners.isEmpty {
            HStack {
                heading("ラベル")
                Spacer()
                Group {
                    if owners.count == 1 { IconButton(title: "新しいラベル", icon: "plus") { model.newLabel(owners[0].email) } } else {
                        Menu { ForEach(owners) { a in Button("\(a.label) に作る…") { model.newLabel(a.email) } } } label: { Image(systemName: "plus").font(.system(size: 14)).frame(width: 32, height: 32) }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("新しいラベル").accessibilityLabel("新しいラベル")
                    }
                }
                .padding(.top, 8)
            }
            ForEach(model.side.shown(keys), id: \.self) { key in
                if let l = labels.first(where: { $0.folder.sideKey == key }) {
                    folder(l.folder, in: keys) { Image(systemName: "tag.fill").foregroundStyle(Theme.account(l.account)) }
                }
            }
            Button { model.sideEditing = true } label: {
                row(false, "表示する項目と順番…", "") { Image(systemName: "slider.horizontal.3") }.foregroundStyle(Theme.sub)
            }
            .buttonStyle(.plain).padding(.top, 8)
        }
    }

    private func folder(_ f: Folder, in all: [String] = [], @ViewBuilder icon: @escaping () -> some View) -> some View {
        Button { model.open(f) } label: { row(model.folder == f, f.name, model.countText(f), icon: icon) }.buttonStyle(.plain)
            .accessibilityAddTraits(model.folder == f ? .isSelected : [])
            .contextMenu {
                if f != .system("DRAFT") { Button("すべて既読にする…") { model.askReadAll(f) }.disabled(!model.canReadAll(f)) }
                if f == .system("SPAM") { Button("すべてゴミ箱に移動…") { model.askTrashSpam() }.disabled(model.clearing != nil) }
                if case .label(let account, let id, let name) = f { Button("名前を変える…") { model.renameLabel(id, name, account) } }
                if !all.isEmpty { Divider(); SideMenu(key: f.sideKey, all: all) }
            }
            .modifier(MailDrop(place: Place(f)))
            .testSpot("folder:\(f.name)")
    }

    private func row(_ on: Bool, _ title: String, _ count: String, @ViewBuilder icon: () -> some View) -> some View {
        HStack(spacing: 8) {
            icon().font(.system(size: 12)).frame(width: 18)
            Text(title).font(.system(size: 13, weight: on ? .semibold : .regular)).lineLimit(1)
            if !count.isEmpty { Text(count).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.sub).fixedSize().padding(.leading, -6) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).frame(height: 30)
        .background(on ? Theme.selected : .clear, in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
    }

    @ViewBuilder private var calendars: some View {
        MiniMonth(calendar: calendar, picked: calendar.day) { calendar.day = $0 }.padding(.top, 10)
        ForEach(model.accounts) { a in
            heading(a.label)
            ForEach(calendar.calendars.filter { $0.account == a.email }) { c in
                let on = calendar.isShown(c)
                Button { calendar.toggle(c) } label: {
                    row(false, c.name, "") { Image(systemName: on ? "checkmark.square.fill" : "square").font(.system(size: 14)).foregroundStyle(Color(css: c.color)) }
                }
                .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private static func icon(_ f: Folder) -> String {
        ["INBOX": "tray", "STARRED": "star", "IMPORTANT": "bookmark", "SENT": "paperplane", "DRAFT": "doc", "SPAM": "exclamationmark.octagon", "TRASH": "trash"][f.labelID ?? ""] ?? (f == .archive ? "archivebox" : "tray.2")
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

private struct ThreadList: View {
    @EnvironmentObject var model: AppModel
    /// ドラッグしてきたメールが載っているグループ。
    @State private var over: MailGroup?
    @State private var rounds = 0
    @FocusState private var searching: Bool

    var body: some View {
        VStack(spacing: 0) {
            // 名前が入りきらない幅では、ボタンを次の行に下げる。どこを見ているかが、いつも分かるようにする。
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { title.fixedSize(); Spacer(minLength: 0); tools }
                VStack(spacing: 0) {
                    HStack(spacing: 6) { title; Spacer(minLength: 0) }.frame(height: 32)
                    HStack(spacing: 6) { Spacer(minLength: 0); tools }
                }
            }
            .padding(EdgeInsets(top: model.sidebar ? 12 : 36, leading: 14, bottom: 4, trailing: 8))
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.sub)
                TextField([.system("SPAM"), .system("TRASH")].contains(model.folder) ? "\(model.folder.name)を検索" : "すべてのメールを検索", text: $model.query)
                    .textFieldStyle(.plain).font(.system(size: 13)).focused($searching)
                    .onSubmit { searching = false; model.search() }
                    .onExitCommand { searching = false }
                if !model.searched.isEmpty {
                    Button { model.query = ""; model.search() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.sub) }
                        .buttonStyle(.plain).accessibilityLabel("検索を終える").help("検索を終える")
                }
            }
            .padding(.horizontal, 10).frame(height: 34)
            .background(Theme.side, in: RoundedRectangle(cornerRadius: 8))
            .padding(EdgeInsets(top: 0, leading: 14, bottom: 8, trailing: 14))
            if model.accounts.count > 1 { chips }
            ForEach(model.shownAccounts.filter { model.errors[$0.email] != nil }) { a in
                HStack(spacing: 8) {
                    Text("\(a.label)：\(model.errors[a.email]?.message ?? "")").font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading)
                    if model.errors[a.email]?.kind == .signInAgain {
                        Button("ログインし直す") { model.addAccount(hint: a.email) }.buttonStyle(ActionStyle(small: true)).disabled(model.signingIn)
                    } else { Button("もう一度") { model.refresh(quiet: false) }.buttonStyle(ActionStyle(small: true)) }
                }
                .padding(10).background(Color(hex: 0xFBE9DC))
            }
            let threads = model.allThreads
            if model.order != .newest {
                HStack(spacing: 8) {
                    Text(model.order.name(outgoing: model.folder.isOutgoing) + (model.hasMore ? "（読み込んだ \(threads.count) 件の中）" : "")).font(.system(size: 12)).foregroundStyle(Theme.sub).lineLimit(1)
                    Spacer(minLength: 0)
                    Button("新しい順に戻す") { model.order = .newest }.buttonStyle(ActionStyle(small: true))
                }
                .padding(EdgeInsets(top: 0, leading: 14, bottom: 8, trailing: 14))
            }
            Rectangle().fill(Theme.line).frame(height: 1)
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                        if model.grouping {
                            ForEach(model.sections, id: \.group) { s in
                                Section {
                                    if !model.folded.contains(s.group) { ForEach(s.threads) { t in row(t).modifier(GroupDrop(group: s.group, over: $over)) } }
                                } header: {
                                    GroupHeader(group: s.group, count: s.threads.count, over: over == s.group).modifier(GroupDrop(group: s.group, over: $over))
                                }
                            }
                        } else { ForEach(threads) { row($0) } }
                        if model.hasMore { MoreRow(rounds: $rounds) }
                    }
                    if threads.isEmpty, model.loading {
                        Text("読み込んでいます…").font(.system(size: 13)).foregroundStyle(Theme.sub).padding(24)
                    } else if threads.isEmpty, model.shownAccounts.allSatisfy({ model.errors[$0.email] == nil }) {
                        Text(model.searched.isEmpty ? "メールはありません" : "見つかりませんでした").font(.system(size: 13)).foregroundStyle(Theme.sub).padding(24)
                    }
                }
                .modifier(LoadsMore(rounds: $rounds))
                .onChange(of: model.selectedID) { if let id = model.selectedID { scroll.scrollTo(id) } }
            }
        }
        .background(Theme.list)
        .onChange(of: model.searchFocus) { searching = true }
    }

    private func row(_ t: MailThread) -> some View {
        ThreadRow(given: t)
    }

    @ViewBuilder private var title: some View {
        if !model.sidebar { IconButton(title: "左の欄を出す（⌃⌘S）", icon: "sidebar.left") { model.sidebar = true } }
        Text(model.searched.isEmpty ? model.folder.name : "「\(model.searched)」の検索結果").font(.system(size: 15, weight: .bold)).lineLimit(1)
    }
    @ViewBuilder private var tools: some View {
        if model.folder == .system("INBOX"), model.searched.isEmpty {
            IconButton(title: model.grouped ? "分けずに見る" : model.groups.order.map(model.groups.name).joined(separator: "・") + "に分ける", icon: model.grouped ? "list.bullet" : "rectangle.grid.1x2") { model.grouped.toggle() }
        }
        Menu {
            Picker("並べ方", selection: $model.order) {
                ForEach(ThreadOrder.allCases, id: \.self) { Text($0.name(outgoing: model.folder.isOutgoing)).tag($0) }
            }
            .pickerStyle(.inline)
        } label: { Image(systemName: "arrow.up.arrow.down").font(.system(size: 14)).frame(width: 32, height: 32) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("並べ方を変える").accessibilityLabel("並べ方を変える")
        if model.folder == .system("DRAFT"), model.searched.isEmpty {
            Button("片づける…") { model.beginSweep() }.buttonStyle(ActionStyle(small: true)).help("いらない下書きを見分けて、まとめてゴミ箱へ移します")
        }
        if model.searched.isEmpty, model.canReadAll(model.folder) {
            if model.clearing != nil { ProgressView().controlSize(.small).frame(width: 32, height: 32).help("既読にしています") }
            else { IconButton(title: "「\(model.folder.name)」をすべて既読にする", icon: "envelope.open") { model.askReadAll(model.folder) } }
        }
        if model.loading { ProgressView().controlSize(.small).frame(width: 32, height: 32).help("読み込んでいます") }
        else { IconButton(title: "新しいメールを確かめる（⌘R）", icon: "arrow.clockwise") { model.refresh(quiet: false, thorough: true) } }
    }

    /// どのアカウントのメールを並べるか。
    private var chips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                chip("すべて", nil)
                ForEach(model.accounts) { a in
                    chip(a.label, a).contextMenu {
                        Button("左へ移動") { model.stepAccount(a.email, -1) }.disabled(model.accounts.first?.email == a.email)
                        Button("右へ移動") { model.stepAccount(a.email, 1) }.disabled(model.accounts.last?.email == a.email)
                    }
                }
            }
            .padding(.horizontal, 14)
        }
        .scrollIndicators(.never).padding(.bottom, 8)
    }
    private func chip(_ title: String, _ a: Account?) -> some View {
        let on = model.filter == a?.email
        return Button { model.show(account: a?.email) } label: {
            HStack(spacing: 6) {
                if let a { AccountDot(account: a, size: 8) }
                Text(title).font(.system(size: 12, weight: on ? .semibold : .regular)).lineLimit(1).frame(maxWidth: 130).fixedSize()
            }
            .padding(.horizontal, 10).frame(height: 26)
            .background(on ? Theme.selected : Color.white, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(on ? Color.clear : Theme.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(a?.email ?? "すべてのアカウント").accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct GroupHeader: View {
    @EnvironmentObject var model: AppModel
    var group: MailGroup
    var count: Int
    var over: Bool

    var body: some View {
        let folded = model.folded.contains(group), name = model.groups.name(group)
        Button { if folded { model.folded.remove(group) } else { model.folded.insert(group) } } label: {
            HStack(spacing: 8) {
                Image(systemName: folded ? "chevron.right" : "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.sub).frame(width: 10)
                Text(name).font(.system(size: 13, weight: .bold)).foregroundStyle([.attend, .submit, .reply].contains(group) && count > 0 ? Theme.accent : Theme.ink)
                Text("\(count)").font(.system(size: 12)).foregroundStyle(Theme.sub)
                Spacer()
            }
            .padding(.horizontal, 14).frame(height: 32)
            .background(over ? Theme.selected : Theme.side)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(group.detail).accessibilityLabel("\(name)、\(count) 件").accessibilityValue(folded ? "たたんでいます" : "開いています")
        .overlay(alignment: .trailing) {
            if group == .notice || group == .broadcast, count > 0 {
                HStack(spacing: 0) {
                    IconButton(title: "「\(name)」の \(count) 件をまとめてアーカイブ", icon: "archivebox") { model.clear(group, to: .archive) }
                    IconButton(title: "「\(name)」の \(count) 件をまとめてゴミ箱に入れる", icon: "trash") { model.clear(group, to: .trash) }
                }
                .foregroundStyle(Theme.sub).padding(.trailing, 6)
            }
        }
        .testSpot("group:\(name)")
    }
}

private struct GroupDrop: ViewModifier {
    @EnvironmentObject var model: AppModel
    var group: MailGroup
    @Binding var over: MailGroup?

    func body(content: Content) -> some View {
        content.dropDestination(for: MailDrag.self) { items, _ in
            over = nil
            model.regroup(items.flatMap(\.keys), to: group)
            return true
        } isTargeted: { on in if on { over = group } else if over == group { over = nil } }
    }
}

private struct ThreadRow: View {
    @EnvironmentObject var model: AppModel
    /// 一覧から渡された中身。いちばん上の行では古いまま残ることがあるので、描くときに最新を引き直す。
    var given: MailThread
    @State private var hovering = false

    var body: some View {
        let thread = model.thread(given.id) ?? given
        let selected = model.isSelected(given.id)
        HStack(alignment: .top, spacing: 10) {
            AccountDot(account: model.account(thread.account), size: 8).padding(.top, 5)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    if thread.unread { Circle().fill(Theme.accent).frame(width: 7, height: 7).accessibilityLabel("未読") }
                    Text(thread.people(outgoing: model.folder.isOutgoing)).font(.system(size: 13, weight: thread.unread ? .bold : .regular))
                    Spacer(minLength: 4)
                    FlagMarks(thread: thread)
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
        .background(selected ? Theme.selected : hovering ? Theme.ground : .clear)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
        .contentShape(Rectangle())
        .onTapGesture {
            NSApp.keyWindow?.makeFirstResponder(nil)
            model.click(thread.id, NSEvent.modifierFlags)
        }
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            if NSEvent.modifierFlags.isDisjoint(with: [.shift, .command]) { model.openWindow(thread.id) }
        })
        .draggable(MailDrag(keys: model.targets(from: thread.id))) {
            let count = model.targets(from: thread.id).count
            Label(count > 1 ? "\(count) 件のメール" : thread.subject, systemImage: "envelope").font(.system(size: 13)).lineLimit(1)
                .foregroundStyle(Theme.ink).padding(.horizontal, 12).frame(maxWidth: 260).frame(height: 34).background(Theme.marker, in: RoundedRectangle(cornerRadius: 8))
        }
        .overlay(alignment: .bottomTrailing) { if hovering { quick(thread) } }
        .onHover { hovering = $0 }
        .contextMenu { ThreadMenu(keys: model.targets(from: thread.id)) }
        .testSpot("row:\(thread.threadID)")
        .onChange(of: [selected, thread.unread], initial: true) { if SelfTest.isOn { SelfTest.rows[thread.threadID] = [selected, thread.unread] } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    /// 開かずに片づけるためのボタン。
    private func quick(_ thread: MailThread) -> some View {
        // まとめて選んだ行の上なら、選んだ全部が相手。
        let keys = model.targets(from: thread.id), many = keys.count > 1 ? "選んだ \(keys.count) 件を" : ""
        return HStack(spacing: 0) {
            FlagButtons(keys: keys)
            if keys.contains(where: { model.thread($0)?.labels.contains("INBOX") == true }) { IconButton(title: many + "アーカイブ", icon: "archivebox") { model.move(keys, to: .archive) } }
            if !thread.labels.contains("TRASH") { IconButton(title: many + "ゴミ箱に入れる", icon: "trash") { model.move(keys, to: .trash) } }
        }
        .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
        .padding(EdgeInsets(top: 0, leading: 0, bottom: 6, trailing: 10))
    }
}

/// 一覧から左の場所へ引きずるときの中身。
struct MailDrag: Codable, Transferable {
    var keys: [ThreadKey]
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "io.github.barista9409.mailer.threads"))
    }
}

private struct MailDrop: ViewModifier {
    @EnvironmentObject var model: AppModel
    /// メールを入れられない場所では nil。
    var place: Place?
    @State private var over = false

    func body(content: Content) -> some View {
        if let place {
            content
                .overlay { if over { RoundedRectangle(cornerRadius: 7).stroke(Theme.accent, lineWidth: 2).background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 7)).allowsHitTesting(false) } }
                .dropDestination(for: MailDrag.self) { items, _ in
                    model.move(items.flatMap(\.keys), to: place)
                    return true
                } isTargeted: { over = $0 }
        } else { content }
    }
}

/// 移し先の一覧。
private struct MoveItems: View {
    @EnvironmentObject var model: AppModel
    var keys: [ThreadKey]

    var body: some View {
        let accounts = Set(keys.map(\.account))
        if !keys.allSatisfy({ model.thread($0)?.labels.contains("INBOX") == true }) { Button("受信トレイ") { model.move(keys, to: .inbox) } }
        if accounts.count == 1, let account = accounts.first {
            Divider()
            ForEach((model.labels[account] ?? []).filter(\.isUser)) { l in
                Button(l.name) { model.move(keys, to: .label(account: account, id: l.id, name: l.name)) }
            }
            Button("新しいラベル…") { model.newLabel(account, moving: keys) }
        }
    }
}

/// 右クリックと「ほかの操作」に出す項目。
private struct ThreadMenu: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openSettings) private var openSettings
    var keys: [ThreadKey]

    var body: some View {
        let threads = keys.compactMap(model.thread)
        let accounts = Set(keys.map(\.account))
        if keys.count == 1, model.windows[keys[0]] == nil {
            Button("新しいウインドウで開く") { model.openWindow(keys[0]) }
            Divider()
        }
        Button(threads.contains(where: \.unread) ? "既読にする" : "未読にする") {
            if threads.contains(where: \.unread) { model.change(keys, remove: ["UNREAD"]) } else { model.change(keys, add: ["UNREAD"]) }
        }
        Button(threads.allSatisfy(\.starred) ? "スターを外す" : "スターを付ける") { model.toggleStar(keys) }
        if model.groups.flagsOn, let account = keys.first?.account {
            ForEach(MailFlag.allCases, id: \.self) { f in
                Button("「\(model.flagName(f, account))」を\(threads.allSatisfy { model.flags($0).contains(f) } ? "外す" : "付ける")") { model.toggleFlag(f, keys) }
            }
        }
        Menu("移動") { MoveItems(keys: keys) }
        if model.grouping {
            Menu("グループを変える") {
                ForEach(model.groups.order, id: \.self) { g in
                    Button(model.groups.name(g)) { model.regroup(keys, to: g) }.disabled(threads.allSatisfy { model.group($0) == g })
                }
            }
        }
        if model.groups.rulesOn, keys.count == 1, let sender = threads.first.flatMap(GroupBook.sender) { RuleMenu(sender: sender) }
        if accounts.count == 1, let account = accounts.first {
            Menu("ラベルを付ける・外す") {
                ForEach((model.labels[account] ?? []).filter(\.isUser)) { l in
                    Toggle(l.name, isOn: Binding(get: { threads.allSatisfy { $0.labels.contains(l.id) } }, set: { on in
                        if on { model.change(keys, add: [l.id]) } else { model.change(keys, remove: [l.id]) }
                    }))
                }
            }
        }
        if keys.count == 1, let latest = threads.first?.latest {
            Button("予定を作る…") { model.makeEvent(keys[0]) }
            Button("この差出人を自動で振り分ける…") {
                model.filterFrom = ThreadKey(account: keys[0].account, id: latest.from.email)
                model.settingsTab = "automatic"
                openSettings()
            }
            if let message = model.full[keys[0]]?.latest { Button("印刷…") { model.printMail(message, account: keys[0].account) } }
        }
        Divider()
        Button("アーカイブ") { model.move(keys, to: .archive) }
        SpamButton(keys: keys)
        Button("ゴミ箱に入れる") { model.move(keys, to: .trash) }
    }
}

private struct SpamButton: View {
    @EnvironmentObject var model: AppModel
    var keys: [ThreadKey]

    var body: some View {
        if keys.allSatisfy({ model.thread($0)?.labels.contains("SPAM") == true }) {
            Button("迷惑メールではない") { model.move(keys, to: .inbox) }
        } else { Button("迷惑メールにする") { model.move(keys, to: .spam) } }
    }
}

/// まとめて選んだときの画面。
private struct BulkPanel: View {
    @EnvironmentObject var model: AppModel
    var keys: [ThreadKey]

    var body: some View {
        VStack(spacing: 14) {
            Text("\(keys.count) 件を選んでいます").font(.system(size: 22, weight: .bold))
            HStack(spacing: 8) {
                Button { model.move(keys, to: .archive) } label: { ActionLabel(title: "アーカイブ", icon: "archivebox") }.buttonStyle(ActionStyle())
                Button { model.move(keys, to: .trash) } label: { ActionLabel(title: "ゴミ箱", icon: "trash") }.buttonStyle(ActionStyle())
            }
            HStack(spacing: 8) {
                Menu("移動") { MoveItems(keys: keys) }.fixedSize()
                Menu("ほかの操作") { ThreadMenu(keys: keys) }.fixedSize()
            }
            Text("左の場所へ、まとめてドラッグもできます").font(.system(size: 13)).foregroundStyle(Theme.sub)
            if let first = keys.first { Button("選択を解除") { model.select(first) }.buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.accent) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

enum Dates {
    private static func text(_ date: Date, _ format: String) -> String {
        // 作るのに時間がかかるので、書式ごとに 1 つを使い回す。
        let f = made.object(forKey: format as NSString) ?? {
            let f = DateFormatter()
            f.locale = Locale(identifier: "ja_JP")
            f.calendar = Calendar(identifier: .gregorian)
            f.dateFormat = format
            made.setObject(f, forKey: format as NSString)
            return f
        }()
        f.timeZone = .current
        return f.string(from: date)
    }
    private static let made = NSCache<NSString, DateFormatter>()
    static func short(_ d: Date) -> String {
        let c = Calendar(identifier: .gregorian)
        if c.isDateInToday(d) { return text(d, "H:mm") }
        return text(d, c.isDate(d, equalTo: Date(), toGranularity: .year) ? "M月d日" : "yyyy/M/d")
    }
    static func long(_ d: Date) -> String { text(d, "yyyy年M月d日(E) H:mm") }
    static func point(_ d: Date) -> String { text(d, "M月d日(E) H:mm") }
    static func day(_ d: Date) -> String { text(d, "M月d日(E)") }
    static func time(_ d: Date) -> String { text(d, "H:mm") }
    static func full(_ d: Date) -> String { text(d, "yyyy年M月d日(E)") }
    static func month(_ d: Date) -> String { text(d, "yyyy年M月") }
    static func weekday(_ d: Date) -> String { text(d, "E") }
}

struct Reader: View {
    @EnvironmentObject var model: AppModel
    var thread: MailThread
    @State private var opened: Set<String> = []
    /// 前のメールを広げて見ているやり取り。
    @State private var unfolded: ThreadKey?

    private func isOpen(_ m: MailMessage) -> Bool { opened.contains(m.id) != (model.fresh[thread.id]?.contains(m.id) == true) }
    private var earlier: [MailMessage] { messages.earlier(unread: model.fresh[thread.id] ?? []) }

    private var composing: Bool { model.composing.contains(thread.id) && model.outgoing[thread.id] != nil }
    private var messages: [MailMessage] {
        let all = model.scope == .system("TRASH") ? thread.messages : thread.live
        return model.outgoing[thread.id] == nil ? all : all.filter { !$0.isDraft }
    }

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                toolbar
                if composing, messages.isEmpty {
                    Composer(key: thread.id).frame(maxWidth: 960).padding(.top, 12)
                } else {
                    // 広い画面では、元のメールを読みながら書けるように横に並べる。並べ方が変わっても、読んでいた所は動かさない。
                    let side = composing && geo.size.width >= 1000
                    let layout = side ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                    layout {
                    mail
                    if composing {
                        Composer(key: thread.id, editorHeight: side ? nil : max(130, geo.size.height * 0.28))
                            .padding(.top, side ? 16 : 0).frame(width: side ? geo.size.width * 0.48 : nil)
                    } else if thread.latest != nil {
                        ClaudeBar(key: thread.id).padding(14).background(Theme.ground, in: RoundedRectangle(cornerRadius: 12))
                            .padding(EdgeInsets(top: 4, leading: 20, bottom: 20, trailing: 20))
                    }
                    }
                }
            }
        }
    }

    private var mail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(thread.subject).font(.system(size: 22, weight: .bold)).textSelection(.enabled)
                let earlier = earlier, folded = unfolded != thread.id
                if !earlier.isEmpty { fold(earlier, folded) }
                ForEach(folded ? messages.filter { m in !earlier.contains { $0.id == m.id } } : messages) { m in
                    let last = m.id == messages.last?.id
                    MessageCard(thread: thread, message: m, open: last || isOpen(m)) {
                        if opened.remove(m.id) == nil { opened.insert(m.id) }
                    }
                    .testSpot("card:\(m.id)")
                }
            }
            .frame(maxWidth: 860, alignment: .leading)
            .padding(EdgeInsets(top: 24, leading: 28, bottom: 24, trailing: 28))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func fold(_ earlier: [MailMessage], _ folded: Bool) -> some View {
        let drafts = earlier.filter(\.isDraft).count
        let names = earlier.filter { !$0.isDraft }.reduce(into: [String]()) { if !$0.contains($1.from.display) { $0.append($1.from.display) } }
        return Button { unfolded = folded ? thread.id : nil } label: {
            HStack(spacing: 8) {
                Image(systemName: folded ? "chevron.right" : "chevron.down").font(.system(size: 12)).frame(width: 14)
                Text("前のメール \(earlier.count) 通" + (drafts > 0 ? "（下書き \(drafts) 通）" : "")).font(.system(size: 13, weight: .semibold)).fixedSize()
                Text(names.prefix(3).joined(separator: "、") + (names.count > 3 ? " ほか" : "")).font(.system(size: 12)).foregroundStyle(Theme.sub).lineLimit(1)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 12).frame(height: 36).background(Theme.ground, in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(folded ? "前のメールを表示する" : "前のメールをたたむ").testSpot("fold")
    }

    private var toolbar: some View {
        HStack(spacing: 2) {
            let labels = thread.labels, keys = [thread.id]
            if labels.contains("INBOX") { IconButton(title: "アーカイブ（E）", icon: "archivebox") { model.move(keys, to: .archive) } }
            else { IconButton(title: "受信トレイに入れる", icon: "tray.and.arrow.down") { model.move(keys, to: .inbox) } }
            if !labels.contains("TRASH") { IconButton(title: "ゴミ箱に入れる（delete）", icon: "trash") { model.move(keys, to: .trash) } }
            Menu { MoveItems(keys: keys) } label: { Label("移動", systemImage: "folder").labelStyle(.titleAndIcon).font(.system(size: 13)) }
                .menuStyle(.borderlessButton).fixedSize().padding(.horizontal, 6).help("フォルダーやラベルに移す")
            IconButton(title: thread.starred ? "スターを外す（S）" : "スターを付ける（S）", icon: thread.starred ? "star.fill" : "star") { model.toggleStar(keys) }
            FlagButtons(keys: keys)
            Menu { ThreadMenu(keys: keys) } label: { Image(systemName: "ellipsis").frame(width: 32, height: 32) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("ほかの操作").accessibilityLabel("ほかの操作")
            Spacer(minLength: 8)
            if !composing, thread.latest != nil { replyButtons }
        }
        .padding(.horizontal, 16).frame(height: 56)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    @ViewBuilder private var replyButtons: some View {
        if model.outgoing[thread.id] != nil {
            Button { model.startReply(to: thread.id) } label: { ActionLabel(title: "書きかけを開く", icon: "square.and.pencil") }.buttonStyle(ActionStyle())
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    reply
                    Button("全員に返信") { model.startReply(.replyAll, to: thread.id) }.buttonStyle(ActionStyle()).help("全員に返信（A）")
                    Button("転送") { model.startReply(.forward, to: thread.id) }.buttonStyle(ActionStyle()).help("転送（F）")
                }
                HStack(spacing: 4) {
                    reply
                    Menu {
                        Button("全員に返信") { model.startReply(.replyAll, to: thread.id) }
                        Button("転送") { model.startReply(.forward, to: thread.id) }
                    } label: { Image(systemName: "chevron.down") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().frame(width: 24, height: 32).help("全員に返信、転送").accessibilityLabel("全員に返信、転送")
                }
            }
        }
    }
    private var reply: some View {
        Button { model.startReply(to: thread.id) } label: { ActionLabel(title: "返信", icon: "arrowshape.turn.up.left") }.buttonStyle(ActionStyle()).help("返信（R）")
    }
}

/// Claude への頼み方を 1 か所にまとめた欄。読んでいるときも、書いているときも使う。
struct ClaudeBar: View {
    @EnvironmentObject var model: AppModel
    var key: ThreadKey
    var writing = false
    @State private var wish = ""
    @State private var canFill = false
    @FocusState private var focused: Bool

    private var text: String { model.outgoing[key]?.draft.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
    private var hint: String {
        if !writing { return "ほかのことを頼む（例：22日でお願いして）" }
        return text.isEmpty ? "Claude に書いてもらう（例：お礼を伝えて）" : "Claude に直してもらう（例：短くして）"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // ボタンは押すだけ、欄は書いて頼む。送る矢印は、書いたときだけ欄の中に出す。
            if !writing {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { title.padding(.trailing, 4); requests }
                    VStack(alignment: .leading, spacing: 6) { title; HStack(spacing: 6) { requests } }
                    HStack(spacing: 6) {
                        title
                        Menu("選ぶ") { ForEach(ClaudeRequest.buttons, id: \.self) { r in Button(r.title) { ask(r) } } }.fixedSize()
                    }
                }
            }
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "bubble.left").foregroundStyle(Theme.accent)
                    TextField("Claude に頼む", text: $wish, prompt: Text(hint)).textFieldStyle(.plain).focused($focused).onSubmit(send)
                        .onExitCommand { focused = false }
                    if !blank {
                        Button(action: send) { Image(systemName: "arrow.up.circle.fill").font(.system(size: 20)).foregroundStyle(Theme.accent) }
                            .buttonStyle(.plain).help("書いた内容で頼む（Enter）").accessibilityLabel("書いた内容で頼む")
                    } else if !focused {
                        Text("⌘J").font(.system(size: 12)).foregroundStyle(Theme.sub)
                    }
                }
                .font(.system(size: 13)).padding(.horizontal, 10).frame(height: 34)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(focused ? Theme.accent : Theme.border, lineWidth: focused ? 2 : 1))
                if writing, blank, !text.isEmpty {
                    Menu("直し方") { ForEach(Self.fixes, id: \.self) { fix in Button(fix) { model.ask(.rewrite, wish: fix, about: key) } } }.fixedSize()
                } else if writing, blank, !key.account.isEmpty {
                    Button(ClaudeRequest.reply.title) { ask(.reply) }.buttonStyle(ActionStyle())
                }
            }
            status
        }
        .onChange(of: model.claudeFocus) { if model.claudeFocus.key == key { focused = true } }
    }

    private var title: some View { Text("Claude に頼む").font(.system(size: 13, weight: .semibold)).fixedSize() }
    private var requests: some View {
        ForEach(ClaudeRequest.buttons, id: \.self) { r in Button(r.title) { ask(r) }.buttonStyle(ActionStyle(small: true)).fixedSize() }
    }

    private static let fixes = ["短く", "丁寧に", "やわらかく", "誤字を直す"]

    @ViewBuilder private var status: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { notes; Spacer(minLength: 12); fill }
            VStack(alignment: .leading, spacing: 6) { HStack(spacing: 8) { notes }; fill }
        }
        .font(.system(size: 12))
        // Claude で拡張機能を入れて戻ってきたら、すぐ選べるようにする。
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in canFill = model.canFill; model.recheckCourier() }
        .onChange(of: [model.canFill], initial: true) { canFill = model.canFill }
    }

    /// 自動で送り、下書きを返信欄にも入れるか。拡張機能が動くまではできないので、選べない。
    private var fill: some View {
        Toggle("Claude と自動連携", isOn: Binding(get: { canFill && model.fillsDraft }, set: { model.setLinked($0) }))
            .toggleStyle(.switch).controlSize(.mini).fixedSize().disabled(!canFill)
            .help(canFill ? "頼むとすぐ Claude に送り、書いた返信の文を返信欄にも入れる。切ると、Claude で Enter を押すまで送らず、返信の文は Claude の画面にだけ出る"
                  : model.alwaysInline ? "設定で、拡張機能を使わないようにしています" : "拡張機能を入れると使えます")
    }

    @ViewBuilder private var notes: some View {
            if let activity = model.activity[key] {
                Text(activity).foregroundStyle(Theme.ink)
            } else if !writing {
                Text(model.linked && model.courierAllowed != false ? "頼むと、すぐ Claude に送ります" : "Claude で Enter を押すまで、内容は渡りません").foregroundStyle(Theme.sub)
            }
            if model.linked, model.courierAllowed == false {
                Button("Enter も自動にする（許可が要ります）") { model.allowCourier() }.buttonStyle(.plain).foregroundStyle(Theme.accent)
                    .help("システム設定の「アクセシビリティ」で、ClaudeMail Helper をオンにします")
            }
            if model.continuedAsk?.key == key {
                Button("さっきのチャットで頼む") { model.askInSameChat() }.buttonStyle(.plain).foregroundStyle(Theme.accent)
            }
            if AppModel.extensionSeen == nil, !model.alwaysInline, AppModel.claudeApp != nil, !writing || model.activity[key] != nil {
                Button("拡張機能を入れて、下書きを返信欄に入れてもらう") { model.installExtension() }.buttonStyle(.plain).foregroundStyle(Theme.accent)
            }
    }

    private var blank: Bool { wish.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private func send() {
        guard !blank else { return }
        ask(!writing ? .free : text.isEmpty ? (key.account.isEmpty ? .compose : .reply) : .rewrite)
    }
    private func ask(_ request: ClaudeRequest) {
        model.ask(request, wish: wish, about: key)
        wish = ""
    }
}

private struct MessageCard: View {
    @EnvironmentObject var model: AppModel
    var thread: MailThread
    var message: MailMessage
    var open: Bool
    var toggle: () -> Void
    @State private var allowRemote = false
    @State private var preview: URL?
    @State private var images: [String: String] = [:]

    private var hasRemote: Bool {
        // 本文全体を調べるので、一度調べたら覚えておく。
        if let known = Self.remotes.object(forKey: message.id as NSString) { return known.boolValue }
        let new = message.html?.range(of: #"(src|background)\s*=\s*["']?\s*https?:|url\(\s*["']?https?:"#, options: [.regularExpression, .caseInsensitive]) != nil
        Self.remotes.setObject(NSNumber(value: new), forKey: message.id as NSString)
        return new
    }
    private static let remotes = NSCache<NSString, NSNumber>()
    private static let texts = NSCache<NSString, NSAttributedString>()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button(action: toggle) { header }.buttonStyle(.plain)
                .contextMenu {
                    Button("このメールを印刷…") { model.printMail(message, account: thread.account) }
                    SpamButton(keys: [thread.id])
                }
            if open {
                if let invite = model.invite(message) { InviteCard(invite: invite, account: thread.account) }
                if message.unsubscribe != nil, !message.labels.contains("SPAM") {
                    Button("配信を止める") { model.unsubscribe(message, account: thread.account) }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.accent)
                        .help("メルマガやお知らせの配信をやめる").padding(.leading, 48).padding(.top, -8)
                }
                content
                ForEach(message.attachments) { file in
                    HStack(spacing: 4) {
                        Button { Task { preview = await model.preview(file, account: thread.account) } } label: {
                            HStack(spacing: 6) {
                            if model.fetching.contains(file.id) { ProgressView().controlSize(.small) }
                            Label("\(file.name)（\(ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))）", systemImage: "paperclip")
                            }
                        }
                        .buttonStyle(ActionStyle()).help("その場で見る")
                        IconButton(title: "「\(file.name)」をダウンロードする", icon: "arrow.down.to.line") { model.download(file, account: thread.account) }
                    }
                }
                if message.isDraft { Button("下書きの続きを書く") { model.resume(message, in: thread) }.buttonStyle(ActionStyle(primary: true)) }
            }
        }
        .padding(.bottom, 6)
        .quickLookPreview($preview)
        .task(id: open) { if open { await model.loadInvite(message, account: thread.account) } }
        .task(id: open) { if open, !message.inlineImages.isEmpty, images.isEmpty { images = await model.inlineImages(message, account: thread.account) } }
    }

    @ViewBuilder private var content: some View {
        if let html = message.html {
            let remote = allowRemote || model.showsImages(message)
            if hasRemote, !remote {
                HStack(spacing: 8) {
                    Text("画像を止めています（読み込むと、開いたことが相手に伝わります）").font(.system(size: 12)).foregroundStyle(Theme.sub).fixedSize(horizontal: false, vertical: true)
                    Button("画像を表示") { allowRemote = true }.buttonStyle(ActionStyle())
                    if !message.labels.contains("SPAM") { Button("この差出人はいつも表示") { model.trustImages(message.from.email) }.buttonStyle(ActionStyle()) }
                }
            }
            // 画像を許したら、表示の部品ごと作り直す。同じ部品に読み直させると、止める設定が残ることがある。
            HTMLView(html: html, images: images, allowRemote: remote).id(remote)
        } else {
            Text(Self.linked(message)).font(.system(size: 15)).lineSpacing(7).textSelection(.enabled).tint(Theme.accent)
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
                     : String(message.text.prefix(200)).replacingOccurrences(of: "\n", with: " ")).font(.system(size: 12)).foregroundStyle(Theme.sub)
            }
            .lineLimit(1)
            Spacer(minLength: 4)
            Text(open ? Dates.long(message.date) : Dates.short(message.date)).font(.system(size: 12)).foregroundStyle(Theme.sub).fixedSize()
        }
        .contentShape(Rectangle())
    }

    private static func linked(_ message: MailMessage) -> AttributedString {
        let text = message.text
        if let known = texts.object(forKey: message.id as NSString) { return AttributedString(known) }
        let s = NSMutableAttributedString(string: text)
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        for hit in detector?.matches(in: text, range: NSRange(location: 0, length: s.length)) ?? [] {
            if let url = hit.url { s.addAttribute(.link, value: url, range: hit.range) }
        }
        texts.setObject(s, forKey: message.id as NSString)
        return AttributedString(s)
    }
}

/// 会議の招待。ここから返事ができる。
private struct InviteCard: View {
    @EnvironmentObject var model: AppModel
    var invite: Invite
    var account: String
    @State private var working = false

    private var when: String {
        if invite.allDay {
            let last = invite.end.addingTimeInterval(-1)
            return Dates.day(invite.start) + (Calendar.current.isDate(last, inSameDayAs: invite.start) ? "" : " 〜 " + Dates.day(last))
        }
        return Dates.point(invite.start) + " 〜 " + (Calendar.current.isDate(invite.end, inSameDayAs: invite.start) ? Dates.time(invite.end) : Dates.point(invite.end))
    }

    var body: some View {
        let now = model.answers["\(account)/\(invite.uid)"]
        VStack(alignment: .leading, spacing: 10) {
            Label(invite.title, systemImage: "calendar").font(.system(size: 15, weight: .bold))
            VStack(alignment: .leading, spacing: 3) {
                Text(when)
                if !invite.place.isEmpty { Text("場所：\(invite.place)") }
                if !invite.organizer.isEmpty { Text("主催：\(invite.organizer)") }
            }
            .font(.system(size: 13)).textSelection(.enabled)
            if invite.cancelled { Text("この会議は取り消されました").font(.system(size: 13, weight: .semibold)) } else {
                HStack(spacing: 8) {
                    ForEach([Invite.Answer.accepted, .declined, .tentative], id: \.self) { a in
                        Button {
                            working = true
                            Task { await model.answer(a, invite, account: account); working = false }
                        } label: { ActionLabel(title: a.name, icon: now == a ? "checkmark" : nil) }
                            .buttonStyle(ActionStyle(primary: now == a)).accessibilityAddTraits(now == a ? .isSelected : [])
                    }
                    Text(now == nil ? "返事は主催者に届きます" : "返事をしました。押すと変えられます").font(.system(size: 12)).foregroundStyle(Theme.sub)
                }
                .disabled(working)
                Button("この日のカレンダーを見る") { model.calendar.open(invite.start, model.calendar.mode); model.showCalendar() }
                    .buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.accent)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.ground, in: RoundedRectangle(cornerRadius: 12))
    }
}
