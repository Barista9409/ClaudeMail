import AppKit
import ClaudeMailCore
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    struct Notice: Identifiable {
        let id = UUID()
        var title: String
        var detail: String
    }
    /// 下に数秒だけ出る知らせ。
    struct Toast: Identifiable {
        let id = UUID()
        var text: String
        var button: String?
        var action: () -> Void = {}
    }
    struct List { var threads: [MailThread] = []; var next: String? }
    enum Screen { case mail, calendar }

    // 表示
    @Published var screen = Screen.mail
    @Published var folder = Folder.system("INBOX")
    @Published var filter: String?
    @Published var query = ""
    @Published private(set) var searched = ""
    @Published var selectedID: ThreadKey?
    /// 2 件以上をまとめて選んでいるときだけ入る。
    @Published private(set) var picked: Set<ThreadKey> = []
    private var anchor: ThreadKey?
    /// 値が変わるたびに、検索欄や Claude への入力欄へ移る。
    @Published private(set) var searchFocus = 0
    @Published private(set) var claudeFocus = Focus()
    struct Focus: Equatable { var key: ThreadKey?; var count = 0 }
    var notice: Notice? { didSet { if let notice { present(notice) } } }
    private var alert: NSAlert?
    @Published var toast: Toast?
    @Published private(set) var loading = false
    private var listing: Task<Void, Never>?
    /// 前に開いたフォルダーの一覧。開き直したときは、まずこれを出し、裏で新しくする。
    private var shelves: [Folder: [String: List]] = [:]
    /// いま出している一覧のフォルダー。検索の結果なら nil。
    private var shelf: Folder?

    // 別の窓
    /// 1 通だけで開いている窓。
    @Published private(set) var windows: [ThreadKey: NSWindow] = [:]
    @Published private(set) var calendarWindow: NSWindow?
    var opener: OpenWindowAction?

    // メール
    @Published private(set) var lists: [String: List] = [:]
    @Published private(set) var labels: [String: [MailLabel]] = [:]
    @Published private(set) var full: [ThreadKey: MailThread] = [:]
    @Published private(set) var errors: [String: GoogleError] = [:]

    // 書いているメール
    @Published private(set) var outgoing: [ThreadKey: Outgoing] = [:]
    @Published var composing: Set<ThreadKey> = []
    @Published private(set) var newKey: ThreadKey?
    @Published private(set) var sending: [ThreadKey: Outgoing] = [:]
    @Published private(set) var saved: [ThreadKey: String] = [:]
    private var draftIDs: [ThreadKey: String] = [:]
    private var dirty: Set<ThreadKey> = []
    private var saveTimers: [ThreadKey: Task<Void, Never>] = [:]
    private var saveTasks: [ThreadKey: Task<Void, Never>] = [:]
    private var sendTimers: [ThreadKey: Task<Void, Never>] = [:]

    // Claude
    @Published var pending: [ThreadKey: String] = [:]
    @Published var activity: [ThreadKey: String] = [:]
    @Published var knowledgeFile: URL { didSet { UserDefaults.standard.set(knowledgeFile.path, forKey: "knowledgeFile") } }
    @Published var alwaysInline: Bool { didSet { UserDefaults.standard.set(alwaysInline, forKey: "alwaysInline") } }
    fileprivate(set) var handoffs = Handoffs()
    /// Claude に頼んだときの返信欄の文。そのままなら、確認せずに置き換えてよい。
    private var askedText: [ThreadKey: String] = [:]
    private var server: BridgeServer?

    // 受信トレイのグループ（Groups.swift）
    @Published var groups = GroupBook()
    @Published var grouped = UserDefaults.standard.object(forKey: "grouped") as? Bool ?? true { didSet { UserDefaults.standard.set(grouped, forKey: "grouped") } }
    @Published var folded = Set((UserDefaults.standard.stringArray(forKey: "folded") ?? ["broadcast"]).compactMap(MailGroup.init)) {
        didSet { UserDefaults.standard.set(folded.map(\.rawValue), forKey: "folded") }
    }
    var reading: Set<ThreadKey> = []

    // 相手・署名・新着（MailExtras.swift）
    var contacts = ContactBook()
    var scanned: Set<String> = []
    var senders: [String: GmailAPI.Sender] = [:]
    /// ここで書いた署名。なければ Gmail の署名を使う。
    @Published var signatures = UserDefaults.standard.dictionary(forKey: "signatures") as? [String: String] ?? [:] {
        didSet { UserDefaults.standard.set(signatures, forKey: "signatures"); outgoing.keys.forEach(sign) }
    }
    @Published var notifies = UserDefaults.standard.object(forKey: "notifies") as? Bool ?? true {
        didSet { UserDefaults.standard.set(notifies, forKey: "notifies"); if notifies { Notifier.shared.ask() } }
    }
    @Published var notifiesAds = UserDefaults.standard.bool(forKey: "notifiesAds") { didSet { UserDefaults.standard.set(notifiesAds, forKey: "notifiesAds") } }
    var unreadSeen: [String: [String: String]] = [:]
    var noticed: Set<String> = []
    let started = Date()
    /// 招待への返事。`アカウント/UID` ごと。
    @Published var answers: [String: Invite.Answer] = [:]
    @Published var fetchedInvites: [String: Invite] = [:]
    @Published var settingsTab = "accounts"
    /// 振り分けを足したい差出人。
    @Published var filterFrom: ThreadKey?
    /// 予定に付いたファイルを、アプリの中で見る許可をしたアカウント。
    @Published var driveAccounts = Set(UserDefaults.standard.stringArray(forKey: "driveAccounts") ?? []) {
        didSet { UserDefaults.standard.set(driveAccounts.sorted(), forKey: "driveAccounts") }
    }
    /// 予定のファイルの中身。ドライブの番号ごと。
    var driveFiles: [String: URL] = [:]
    /// 振り分けと自動返信を変える許可のあるアカウント。
    @Published var settingsAccounts = Set(UserDefaults.standard.stringArray(forKey: "settingsAccounts") ?? []) {
        didSet { UserDefaults.standard.set(settingsAccounts.sorted(), forKey: "settingsAccounts") }
    }

    // 外部の画像
    @Published var alwaysImages = UserDefaults.standard.bool(forKey: "alwaysImages") { didSet { UserDefaults.standard.set(alwaysImages, forKey: "alwaysImages") } }
    @Published private(set) var imageSenders = Set(UserDefaults.standard.stringArray(forKey: "imageSenders") ?? [])
    func trustImages(_ sender: String) {
        imageSenders.insert(sender.lowercased())
        UserDefaults.standard.set(imageSenders.sorted(), forKey: "imageSenders")
    }
    /// 迷惑メールでは、いつも止める。
    func showsImages(_ message: MailMessage) -> Bool {
        !message.labels.contains("SPAM") && (alwaysImages || imageSenders.contains(message.from.email.lowercased()))
    }

    // アカウント
    @Published private(set) var vault = Vault()
    @Published private(set) var signingIn = false
    private(set) var sessions: [String: GoogleSession] = [:]
    private var store: VaultStore = KeychainStore()
    private var endpoints = GoogleEndpoints()
    private var openLogin: (URL) -> Void = { NSWorkspace.shared.open($0) }
    private var listener: LoopbackListener?
    private var poll: Timer?
    private var generation = 0
    private(set) var lastUndo: (() -> Void)?
    let calendar = CalendarModel()
    let updater = Updater()

    /// 自動テストでは、普段使っている ClaudeMail のファイルに触らないよう、別の場所にする。
    static let folderURL = SelfTest.isOn ? ProcessInfo.processInfo.environment["CLAUDEMAIL_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? usualFolder : usualFolder
    private static let usualFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("ClaudeMail", isDirectory: true)

    init() {
        let saved = UserDefaults.standard.string(forKey: "knowledgeFile")
        knowledgeFile = saved.map { URL(fileURLWithPath: $0) } ?? Self.folderURL.appendingPathComponent("mail-knowledge.md")
        alwaysInline = UserDefaults.standard.bool(forKey: "alwaysInline")
    }

    func useTestServer(_ base: URL) {
        endpoints = GoogleEndpoints(testServer: base)
        store = MemoryStore(Vault(client: OAuthClient(id: "test-id", secret: "test-secret")))
        openLogin = { url in Task { _ = try? await sendOverNetwork(URLRequest(url: url)) } }
    }

    func start() {
        do {
            server = try BridgeServer(directory: Self.folderURL) { [weak self] data, token in
                DispatchQueue.main.sync {
                    MainActor.assumeIsolated {
                        guard let self else { return Data() }
                        return BridgeRouter.reply(to: data, token: token, backend: Backend(model: self))
                    }
                }
            }
            if !FileManager.default.fileExists(atPath: knowledgeFile.path), knowledgeFile.path.hasPrefix(Self.folderURL.path) {
                try Data(Self.knowledgeTemplate.utf8).write(to: knowledgeFile)
            }
        } catch {
            fail("Claude とつなぐ準備ができませんでした", error)
        }
        calendar.report = { [weak self] in self?.fail($0, $1) }
        calendar.say = { [weak self] text, undo in self?.toast = Toast(text: text, button: "元に戻す", action: undo) }
        startExtras()
        do { vault = try store.load() } catch { fail("Google のログイン情報を読めませんでした", error) }
        accountsChanged()
        updater.prepare = { [weak self] in await self?.finish() }
        updater.vault = { [weak self] in self?.vault ?? Vault() }
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] note in
            guard let window = note.object as? NSWindow else { return }
            MainActor.assumeIsolated { self?.closed(window) }
        }
        poll = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh(quiet: true) }
        }
    }

    func stop() { server?.stop() }

    // MARK: 窓

    /// 知らせは、今使っている窓に出す。
    private func present(_ notice: Notice) {
        DispatchQueue.main.async { [self] in
            let new = alert ?? NSAlert()
            new.messageText = notice.title
            new.informativeText = notice.detail
            guard alert == nil else { return new.layout() }
            guard let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeKey }) else { new.runModal(); return }
            alert = new
            new.beginSheetModal(for: window) { [weak self] _ in self?.alert = nil }
        }
    }

    /// いちばん前が 1 通だけの窓なら、そのメール。
    var frontMail: ThreadKey? { NSApp.keyWindow.flatMap { front in windows.first { $0.value === front }?.key } }
    /// メニューやキー操作の相手。
    var current: ThreadKey? {
        if let key = frontMail { return key }
        return screen == .mail && picked.isEmpty ? newKey ?? selected?.id : nil
    }

    func openWindow(_ key: ThreadKey) {
        if full[key] == nil { load(key) }
        opener?(id: "mail", value: key)
    }
    func opened(_ key: ThreadKey, in window: NSWindow) {
        guard windows[key] !== window else { return }
        windows[key] = window
        if full[key] == nil { load(key) }
    }

    func showCalendar() {
        if let calendarWindow { calendarWindow.makeKeyAndOrderFront(nil) } else { screen = .calendar; showMain() }
    }
    func showMail() { screen = .mail; showMain() }
    /// カレンダーを別の窓に出したら、元の窓はメールに戻す。
    func openCalendarWindow() { screen = .mail; opener?(id: "calendar") }
    func openedCalendar(in window: NSWindow) {
        guard calendarWindow !== window else { return }
        calendarWindow = window
        calendar.reload()
    }
    func showMain() { opener?(id: "main") }

    private func closed(_ window: NSWindow) {
        if let key = windows.first(where: { $0.value === window })?.key { windows[key] = nil }
        if calendarWindow === window { calendarWindow = nil }
    }

    func fail(_ title: String, _ error: Error) {
        if error is CancellationError { return }
        notice = Notice(title: title, detail: (error as? BridgeError)?.message ?? error.localizedDescription)
    }

    // MARK: アカウント

    var accounts: [Account] { vault.accounts }
    var shownAccounts: [Account] {
        if case .label(let account, _, _) = scope { return accounts.filter { $0.email == account } }
        return accounts.filter { filter == nil || $0.email == filter }
    }
    func account(_ email: String) -> Account? { accounts.first { $0.email == email } }
    func label(_ email: String) -> String { account(email)?.label ?? email }

    private func save(_ change: (inout Vault) -> Void) throws {
        var new = vault
        change(&new)
        try store.save(new)
        vault = new
    }

    func importClient(_ file: URL) {
        do {
            let client = try OAuthClient(json: Data(contentsOf: file))
            try save { $0.client = client }
        } catch { fail("ファイルを読み込めませんでした", error) }
    }

    /// `hint` は、ログインし直すアカウント。`settings` は、振り分けと自動返信を変える許可、`drive` は予定のファイルを見る許可も求めるとき。
    func addAccount(hint: String? = nil, settings: Bool = false, drive: Bool = false) {
        let settings = settings || hint.map(settingsAccounts.contains) == true
        let drive = drive || hint.map(driveAccounts.contains) == true
        guard let client = vault.client, !signingIn else { return }
        signingIn = true
        Task {
            defer { signingIn = false; listener = nil }
            do {
                let listener = try LoopbackListener()
                self.listener = listener
                let flow = OAuthSignIn(client: client, endpoints: endpoints, port: listener.port, settings: settings, drive: drive, hint: hint)
                openLogin(flow.url)
                let tokens = try await flow.finish(callback: try await listener.wait())
                let session = GoogleSession(client: client, refreshToken: tokens.refresh ?? "", tokens: tokens, endpoints: endpoints)
                let email = try await GmailAPI.address(of: session)
                try save { vault in
                    if let i = vault.accounts.firstIndex(where: { $0.email == email }) {
                        vault.accounts[i].refreshToken = tokens.refresh ?? ""
                    } else {
                        let color = (0..<Theme.accountColors.count).first { c in !vault.accounts.contains { $0.color == c } } ?? vault.accounts.count
                        vault.accounts.append(Account(email: email, label: email, refreshToken: tokens.refresh ?? "", color: color))
                    }
                }
                sessions[email] = session
                errors[email] = nil
                if settings { settingsAccounts.insert(email) } else { settingsAccounts.remove(email) }
                if drive { driveAccounts.insert(email) } else { driveAccounts.remove(email) }
                NSApp.activate(ignoringOtherApps: true)
                accountsChanged()
            } catch { fail("ログインできませんでした", error) }
        }
    }
    func cancelSignIn() { listener?.cancel() }

    func rename(_ email: String, to label: String) {
        let label = label.trimmingCharacters(in: .whitespaces)
        do {
            try save { vault in
                if let i = vault.accounts.firstIndex(where: { $0.email == email }) { vault.accounts[i].label = label.isEmpty ? email : label }
            }
        } catch { fail("名前を変えられませんでした", error) }
    }

    func removeAccount(_ email: String) {
        do { try save { $0.accounts.removeAll { $0.email == email } } } catch { return fail("外せませんでした", error) }
        sessions[email] = nil
        forget(email)
        lists[email] = nil
        for folder in Array(shelves.keys) { shelves[folder]?[email] = nil }
        labels[email] = nil
        errors[email] = nil
        full = full.filter { $0.key.account != email }
        if filter == email { filter = nil }
        if case .label(email, _, _) = folder { folder = .system("INBOX") }
        if selectedID?.account == email { selectedID = nil }
        for (key, window) in windows where key.account == email { window.close() }
        accountsChanged()
    }

    private func accountsChanged() {
        if let client = vault.client {
            for a in accounts where sessions[a.email] == nil {
                sessions[a.email] = GoogleSession(client: client, refreshToken: a.refreshToken, endpoints: endpoints)
            }
        }
        calendar.use(accounts.compactMap { a in sessions[a.email].map { CalendarAPI(session: $0, account: a.email) } })
        reload()
    }

    func gmail(_ email: String) throws -> GmailAPI {
        guard let session = sessions[email] else { throw GoogleError("このアカウントは外されています。") }
        return GmailAPI(session: session, account: email)
    }

    func calendarAPI(_ email: String) throws -> CalendarAPI {
        guard let session = sessions[email] else { throw GoogleError("このアカウントは外されています。") }
        return CalendarAPI(session: session, account: email)
    }

    // MARK: 一覧

    /// 検索は、迷惑メールとゴミ箱の中を除いて、すべてのメールから探す。
    var scope: Folder { searched.isEmpty || [.system("SPAM"), .system("TRASH")].contains(folder) ? folder : .all }

    /// 画面に並んでいる順。グループに分けているときは、たたんだ所を含まない。
    var visibleThreads: [MailThread] { grouping ? sections.filter { !folded.contains($0.group) }.flatMap(\.threads) : allThreads }

    var allThreads: [MailThread] {
        ThreadMerge.merge(shownAccounts.compactMap { a in lists[a.email].map { ($0.threads, $0.next != nil) } })
    }
    var hasMore: Bool { shownAccounts.contains { lists[$0.email]?.next != nil } }
    var selected: MailThread? { selectedID.flatMap { full[$0] } }

    func count(_ folder: Folder) -> Int {
        guard let id = folder.labelID else { return 0 }
        let shown: [String]
        if case .label(let account, _, _) = folder { shown = [account] } else { shown = accounts.map(\.email).filter { filter == nil || $0 == filter } }
        return shown.reduce(0) { sum, email in
            let label = labels[email]?.first { $0.id == id }
            return sum + ((id == "DRAFT" ? label?.total : label?.unread) ?? 0)
        }
    }

    func open(_ folder: Folder) {
        screen = .mail
        self.folder = folder
        (query, searched) = ("", "")
        newKey = nil
        unselect()
        reload()
    }
    func show(account: String?) {
        filter = account
        if case .label(let owner, _, _) = folder, account != nil, owner != account { folder = .system("INBOX") }
        unselect()
        reload()
    }
    func search() {
        searched = query.trimmingCharacters(in: .whitespaces)
        unselect()
        reload()
    }
    func focusSearch() { showMail(); searchFocus += 1 }
    private func unselect() { selectedID = nil; picked = []; anchor = nil }

    func reload() {
        if let shelf { shelves[shelf] = lists }
        shelf = searched.isEmpty ? scope : nil
        lists = shelf.flatMap { shelves[$0] } ?? [:]
        refresh(quiet: false)
    }

    func refresh(quiet: Bool) {
        generation += 1
        let now = generation
        let (folder, searched) = (scope, searched)
        if !quiet { loading = true }
        // 前のフォルダーの読み込みが残っていたら、やめる。読めた分は覚えてあるので、無駄にならない。
        listing?.cancel()
        listing = Task {
            await GoogleSession.$ceiling.withValue(GoogleSession.listing) {
                await withTaskGroup(of: Void.self) { group in
                    for a in shownAccounts { group.addTask { await self.loadFirst(a.email, folder, searched, now, quiet) } }
                }
            }
            guard now == generation else { return }
            loading = false
            // 新着と相手の確認は、一覧のあとに、余りの分で行う。
            for a in accounts {
                Task { await GoogleSession.$ceiling.withValue(GoogleSession.background) { await checkNew(a.email); await learn(a.email) } }
            }
        }
        for a in accounts {
            Task { if let new = try? await gmail(a.email).labels() { labels[a.email] = new } }
        }
        if screen == .calendar || calendarWindow != nil { calendar.reload() }
    }

    private func loadFirst(_ email: String, _ folder: Folder, _ query: String, _ now: Int, _ quiet: Bool) async {
        do {
            let old = lists[email]
            let known = Dictionary((old?.threads ?? []).map { ($0.threadID, $0) }) { $1 }
            // 初めて開くフォルダーは、上の数件だけ先に出す。読んだ分は使い回すので、二度読みにはならない。
            if old == nil {
                let top = try await gmail(email).list(folder, query: query, page: nil, max: 12)
                guard now == generation else { return }
                if !top.threads.isEmpty { lists[email] = List(threads: top.threads) }
            }
            let page = try await gmail(email).list(folder, query: query, page: nil, known: known)
            guard now == generation else { return }
            var list = List(threads: page.threads, next: page.next)
            // 続きまで読み込んであるときは、古い側を残す。
            if let old, let floor = page.threads.map(\.date).min(), page.next != nil, old.threads.count > page.threads.count {
                let ids = Set(page.threads.map(\.threadID))
                list.threads += old.threads.filter { $0.date < floor && !ids.contains($0.threadID) }
                list.next = old.next
            }
            lists[email] = list
            errors[email] = nil
            if folder != .system("SPAM") { meet(page.threads) }
            if folder == .system("INBOX") { readForGroups(page.threads) }
            for key in Set(windows.keys).union([selectedID].compactMap { $0 }) where key.account == email {
                if let new = page.threads.first(where: { $0.id == key }), full[key]?.historyID != new.historyID { load(key) }
            }
        } catch {
            guard now == generation, !(error is CancellationError) else { return }
            errors[email] = error as? GoogleError ?? GoogleError(error.localizedDescription)
            if lists[email] == nil { lists[email] = List() }
        }
    }

    func loadMore() {
        guard !loading else { return }
        loading = true
        let (now, folder, searched) = (generation, scope, searched)
        Task {
            for a in shownAccounts {
                guard let next = lists[a.email]?.next else { continue }
                do {
                    let page = try await GoogleSession.$ceiling.withValue(GoogleSession.listing) { try await gmail(a.email).list(folder, query: searched, page: next) }
                    guard now == generation else { return }
                    let ids = Set(lists[a.email]?.threads.map(\.threadID) ?? [])
                    lists[a.email]?.threads += page.threads.filter { !ids.contains($0.threadID) }
                    lists[a.email]?.next = page.next
                    if folder == .system("INBOX") { readForGroups(page.threads) }
                } catch { fail("続きを読み込めませんでした", error); break }
            }
            if now == generation { loading = false }
        }
    }

    // MARK: 開く・整理する

    func select(_ key: ThreadKey) {
        newKey = nil
        picked = []
        anchor = key
        selectedID = key
        load(key, opening: true)
    }

    /// 一覧の行を押したとき。Shift で範囲、⌘ で 1 件ずつ足せる。
    func click(_ key: ThreadKey, _ flags: NSEvent.ModifierFlags) {
        let ids = visibleThreads.map(\.id)
        var new = Set(targets)
        if flags.contains(.shift), let from = anchor.flatMap(ids.firstIndex), let to = ids.firstIndex(of: key) {
            new = Set(ids[min(from, to)...max(from, to)])
        } else if flags.contains(.command) {
            if new.remove(key) == nil { new.insert(key) }
            anchor = key
        } else { return select(key) }
        if new.count > 1 { picked = new; newKey = nil }
        else if let one = new.first { select(one) }
        else { unselect() }
    }

    /// 操作の相手。まとめて選んでいればその全部、そうでなければ開いている 1 件。
    var targets: [ThreadKey] {
        if picked.isEmpty { return newKey == nil ? [selectedID].compactMap { $0 } : [] }
        return visibleThreads.map(\.id).filter(picked.contains)
    }
    /// 右クリックやドラッグをした行の相手。
    func targets(from key: ThreadKey) -> [ThreadKey] { picked.contains(key) ? targets : [key] }

    func step(_ by: Int) {
        let ids = visibleThreads.map(\.id)
        let now = (picked.isEmpty ? selectedID : anchor).flatMap(ids.firstIndex)
        if let next = ids[safe: now.map { $0 + by } ?? 0] { select(next) }
    }

    private func load(_ key: ThreadKey, opening: Bool = false) {
        Task {
            do {
                let thread = try await gmail(key.account).thread(key.id)
                full[key] = thread
                if grouped, thread.labels.contains("INBOX") { Task { await readGroup(thread) } }
                guard selectedID == key || windows[key] != nil else { return }
                if thread.unread { change([key], remove: ["UNREAD"]) }
                // 下書きの一覧から開いたら、すぐ続きを書けるようにする。
                if opening, folder == .system("DRAFT"), let last = thread.messages.last(where: \.isDraft) {
                    if outgoing[key] == nil { resume(last, in: thread) } else { composing.insert(key) }
                }
            } catch {
                if selectedID == key || windows[key] != nil { fail("メールを開けませんでした", error) }
            }
        }
    }

    func thread(_ key: ThreadKey) -> MailThread? { lists[key.account]?.threads.first { $0.id == key } ?? full[key] }

    func change(_ keys: [ThreadKey], add: Set<String> = [], remove: Set<String> = []) {
        for key in keys { apply(key, add: add, remove: remove) }
        Task {
            do {
                _ = try await inOrder(keys) { key in try await self.gmail(key.account).modify(key.id, add: add, remove: remove) }
                Set(keys.map(\.account)).forEach(refreshLabels)
            } catch { fail("変更できませんでした", error); refresh(quiet: true) }
        }
    }
    func toggleStar(_ keys: [ThreadKey]) {
        if keys.allSatisfy({ thread($0)?.starred == true }) { change(keys, remove: ["STARRED"]) } else { change(keys, add: ["STARRED"]) }
    }
    private func refreshLabels(_ email: String) { Task { await reloadLabels(email) } }
    func reloadLabels(_ email: String) async { if let new = try? await gmail(email).labels() { labels[email] = new } }
    private func apply(_ key: ThreadKey, add: Set<String>, remove: Set<String>) {
        full[key]?.setLabels(add: add, remove: remove)
        if let i = lists[key.account]?.threads.firstIndex(where: { $0.id == key }) {
            lists[key.account]?.threads[i].setLabels(add: add, remove: remove)
        }
        for folder in Array(shelves.keys) where folder != shelf {
            guard let i = shelves[folder]?[key.account]?.threads.firstIndex(where: { $0.id == key }) else { continue }
            shelves[folder]?[key.account]?.threads[i].setLabels(add: add, remove: remove)
            if let labels = shelves[folder]?[key.account]?.threads[i].labels, !folder.holds(labels) { shelves[folder]?[key.account]?.threads.remove(at: i) }
        }
    }

    func move(_ keys: [ThreadKey], to place: Place) {
        var keys = keys
        if case .label(let account, _, let name) = place {
            let mine = keys.filter { $0.account == account }
            if mine.count < keys.count { notice = Notice(title: "移せないメールがあります", detail: "「\(name)」は \(label(account)) のラベルです。ほかのアカウントのメールは移せません。") }
            keys = mine
        }
        let jobs = keys.compactMap { key -> (key: ThreadKey, change: LabelChange)? in
            guard let thread = thread(key) else { return nil }
            let change = LabelChange(to: place, from: scope, labels: thread.labels)
            return change.isEmpty ? nil : (key, change)
        }
        guard !jobs.isEmpty else { return }
        let front = frontMail.flatMap { keys == [$0] ? $0 : nil }
        leave(jobs, openNext: front == nil)
        // 1 通だけの窓で片づけたら、その窓は閉じる。
        if let front, place != .inbox { windows[front]?.close() }
        Task {
            do {
                try await carry(jobs)
                let undo = { [weak self] in
                    self?.lastUndo = nil
                    Task {
                        do { try await self?.carry(jobs.map { ($0.key, $0.change.reversed) }) } catch { self?.fail("元に戻せませんでした", error) }
                        self?.refresh(quiet: true)
                    }
                    return
                }
                lastUndo = undo
                toast = Toast(text: (jobs.count > 1 ? "\(jobs.count) 件を" : "") + place.done, button: "元に戻す", action: undo)
            } catch { fail("移せませんでした", error); refresh(quiet: true) }
        }
    }

    private func carry(_ jobs: [(key: ThreadKey, change: LabelChange)]) async throws {
        _ = try await inOrder(jobs) { job in
            let api = try await self.gmail(job.key.account)
            // ゴミ箱の出し入れには、専用の入口がある。
            if job.change.remove.contains("TRASH") { try await api.untrash(job.key.id) }
            let (add, remove) = (job.change.add.subtracting(["TRASH"]), job.change.remove.subtracting(["TRASH"]))
            if !add.isEmpty || !remove.isEmpty { try await api.modify(job.key.id, add: add, remove: remove) }
            if job.change.add.contains("TRASH") { try await api.trash(job.key.id) }
        }
        Set(jobs.map(\.key.account)).forEach(refreshLabels)
    }

    /// 今の場所からなくなるものを一覧から外し、開いていたメールなら次を開く。
    private func leave(_ jobs: [(key: ThreadKey, change: LabelChange)], openNext: Bool) {
        let ids = visibleThreads.map(\.id)
        for job in jobs { apply(job.key, add: job.change.add, remove: job.change.remove) }
        let gone = Set(jobs.map(\.key).filter { key in thread(key).map { !scope.holds($0.labels) } ?? true })
        guard !gone.isEmpty else { return }
        for account in Set(gone.map(\.account)) { lists[account]?.threads.removeAll { gone.contains($0.id) } }
        let wasMany = !picked.isEmpty
        picked.subtract(gone)
        if picked.count < 2 { picked = [] }
        guard wasMany || selectedID.map(gone.contains) == true else { return }
        let last = ids.lastIndex(where: gone.contains) ?? 0
        selectedID = nil
        // まとめて片づけた後は、勝手に次を開いて既読にしない。
        if openNext, !wasMany, let next = ids[safe: last + 1] ?? ids[safe: last - 1] { select(next) }
    }

    func download(_ file: MailAttachment, account: String) {
        Task {
            do {
                let data = try await gmail(account).attachment(message: file.messageID, id: file.attachmentID)
                let url = try Self.write(data, as: file.name, in: FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0])
                toast = Toast(text: "「\(url.lastPathComponent)」をダウンロードしました", button: "Finder で見る") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            } catch { fail("ダウンロードできませんでした", error) }
        }
    }

    func inlineImages(_ message: MailMessage, account: String) async -> [String: String] {
        var found: [String: String] = [:]
        for image in message.inlineImages where message.html?.contains("cid:\(image.contentID)") == true {
            if let data = try? await gmail(account).attachment(message: message.id, id: image.attachmentID) {
                found[image.contentID] = "data:\(image.type);base64,\(data.base64EncodedString())"
            }
        }
        return found
    }

    // MARK: 書く

    func composeNew() {
        guard let account = filter ?? accounts.first?.email else { return }
        showMail()
        picked = []
        if let open = outgoing.keys.first(where: { $0.account.isEmpty }) { newKey = open; return }
        let key = ThreadKey(account: "", id: UUID().uuidString)
        outgoing[key] = Outgoing(account: account)
        sign(key)
        newKey = key
    }

    func startReply(_ kind: Outgoing.Kind = .reply, to key: ThreadKey? = nil) {
        guard let thread = (key ?? current).flatMap({ full[$0] }), let message = thread.latest else { return }
        let key = thread.id
        guard sending[key] == nil else { toast = Toast(text: "前の返信を送っています。少し待ってください"); return }
        if outgoing[key] == nil { outgoing[key] = Outgoing(kind, to: message, in: thread); sign(key) }
        composing.insert(key)
        if kind == .forward { Task { await attachOriginals(message, key) } }
    }
    private func attachOriginals(_ message: MailMessage, _ key: ThreadKey) async {
        do {
            for file in message.attachments {
                let data = try await gmail(key.account).attachment(message: file.messageID, id: file.attachmentID)
                outgoing[key]?.files.append(OutgoingFile(name: file.name, type: file.type, data: data))
            }
            touch(key)
        } catch { fail("元のメールの添付を付けられませんでした", error) }
    }

    /// Gmail に保存してある下書きの続きを書く。
    func resume(_ message: MailMessage, in thread: MailThread) {
        Task {
            do {
                guard let id = try await gmail(thread.account).draftID(message: message.id) else { throw GoogleError("下書きが見つかりませんでした。", kind: .notFound) }
                if let open = draftIDs.first(where: { $0.value == id })?.key {
                    if open.account.isEmpty { newKey = open; selectedID = nil } else { selectedID = open; composing.insert(open) }
                    return
                }
                var mail = Outgoing(resuming: message, in: thread)
                for file in message.attachments {
                    let data = try await gmail(thread.account).attachment(message: file.messageID, id: file.attachmentID)
                    mail.files.append(OutgoingFile(name: file.name, type: file.type, data: data))
                }
                let used = Set(mail.draft.styles.compactMap(\.image)), styles = mail.draft.styles
                var images: [String: DraftImage] = [:]
                for image in message.inlineImages where used.contains(image.contentID) {
                    images[image.contentID] = DraftImage(type: image.type, data: try await gmail(thread.account).attachment(message: message.id, id: image.attachmentID))
                }
                mail.draft.decorate(styles, images: images)
                guard outgoing[thread.id] == nil else { composing.insert(thread.id); return }
                outgoing[thread.id] = mail
                sign(thread.id)
                draftIDs[thread.id] = id
                composing.insert(thread.id)
            } catch { fail("下書きを開けませんでした", error) }
        }
    }

    /// 署名だけでは、下書きを保存し直さない。
    func setSignature(_ text: String, _ key: ThreadKey, for email: String) {
        if outgoing[key]?.account == email, outgoing[key]?.signature != text { outgoing[key]?.signature = text }
    }

    func edit(_ key: ThreadKey, _ change: (inout Outgoing) -> Void) {
        guard var mail = outgoing[key] else { return }
        change(&mail)
        guard mail != outgoing[key] else { return }
        outgoing[key] = mail
        touch(key)
    }

    /// 新規メールの送り主を変える。前のアカウントに保存した下書きは消す。
    func changeSender(_ key: ThreadKey, to email: String) {
        guard let old = outgoing[key]?.account, old != email else { return }
        saveTimers[key]?.cancel()
        dirty.remove(key)
        Task {
            await saveTasks[key]?.value
            if let id = draftIDs.removeValue(forKey: key) { try? await gmail(old).deleteDraft(id) }
            edit(key) { $0.account = email }
            sign(key)
        }
    }

    /// 書き終えて 2 秒たったら、Gmail の下書きに保存する。添付が大きいときは間を空ける。
    private func touch(_ key: ThreadKey) {
        dirty.insert(key)
        saved[key] = nil
        saveTimers[key]?.cancel()
        let heavy = (outgoing[key]?.weight ?? 0) > 1_000_000
        saveTimers[key] = Task {
            try? await Task.sleep(for: .seconds(heavy ? 15 : 2))
            if !Task.isCancelled { saveDraft(key) }
        }
    }

    @discardableResult
    private func saveDraft(_ key: ThreadKey) -> Task<Void, Never> {
        let before = saveTasks[key]
        let task = Task {
            await before?.value
            guard dirty.contains(key), let mail = outgoing[key] else { return }
            dirty.remove(key)
            do {
                let api = try gmail(mail.account)
                if mail.isEmpty {
                    if let id = draftIDs.removeValue(forKey: key) { try await api.deleteDraft(id) }
                } else {
                    let mime = await mail.mime(senderName: sender(mail.account).name, final: false)
                    do {
                        draftIDs[key] = try await api.saveDraft(mime, thread: mail.threadID, id: draftIDs[key])
                    } catch let e as GoogleError where e.kind == .notFound && draftIDs[key] != nil {
                        draftIDs[key] = try await api.saveDraft(mime, thread: mail.threadID, id: nil)
                    }
                    if !dirty.contains(key) { saved[key] = "Gmail の下書きに保存しました" }
                }
            } catch {
                dirty.insert(key)
                saved[key] = "下書きを保存できていません（\(error.localizedDescription)）"
            }
        }
        saveTasks[key] = task
        return task
    }

    func discard(_ key: ThreadKey) {
        guard let mail = outgoing[key] else { return }
        close(key)
        Task {
            await saveTasks[key]?.value
            if let id = draftIDs.removeValue(forKey: key) { try? await gmail(mail.account).deleteDraft(id) }
        }
        toast = Toast(text: "下書きを破棄しました", button: "元に戻す") { [weak self] in self?.bringBack(key, mail) }
    }
    private func close(_ key: ThreadKey) {
        saveTimers[key]?.cancel()
        dirty.remove(key)
        outgoing[key] = nil
        composing.remove(key)
        pending[key] = nil
        if newKey == key { newKey = nil }
    }
    private func bringBack(_ key: ThreadKey, _ mail: Outgoing) {
        outgoing[key] = mail
        if key.account.isEmpty { newKey = key } else { composing.insert(key) }
        touch(key)
    }

    /// 5 秒待ってから送る。その間は取り消せる。
    func send(_ key: ThreadKey) {
        guard let mail = outgoing[key] else { return }
        if let problem = mail.problem { notice = Notice(title: "まだ送れません", detail: problem); return }
        close(key)
        sending[key] = mail
        toast = Toast(text: "送信します…", button: "取り消す") { [weak self] in
            guard let self, let timer = self.sendTimers.removeValue(forKey: key) else { return }
            timer.cancel()
            self.sending[key] = nil
            self.bringBack(key, mail)
        }
        sendTimers[key] = Task {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { await deliver(key) }
        }
    }

    private func deliver(_ key: ThreadKey) async {
        guard sendTimers.removeValue(forKey: key) != nil, var mail = sending[key] else { return }
        toast = Toast(text: "送信しています…")
        await saveTasks[key]?.value
        if mail.signature.isEmpty { mail.signature = await signature(mail.account) }
        do {
            let api = try gmail(mail.account)
            let mime = await mail.mime(senderName: sender(mail.account).name, final: true)
            var id = draftIDs[key]
            if let old = id {
                do { id = try await api.saveDraft(mime, thread: mail.threadID, id: old) }
                catch let e as GoogleError where e.kind == .notFound { id = nil }
            }
            if let id { try await api.sendDraft(id) } else { try await api.send(mime, thread: mail.threadID) }
            draftIDs[key] = nil
            sending[key] = nil
            toast = Toast(text: "送信しました")
            for a in mail.recipients { contacts.add(a, date: Date(), sent: true, account: mail.account) }
            saveContacts()
            if selectedID == key || windows[key] != nil { load(key) }
            refresh(quiet: true)
        } catch {
            sending[key] = nil
            bringBack(key, mail)
            toast = nil
            let unsure = (error as? GoogleError)?.kind == .network
            notice = Notice(title: "送信できませんでした", detail: error.localizedDescription + (unsure ? "\n送り直す前に、「送信済み」に入っていないか確かめてください。" : ""))
        }
    }

    /// 終了の前に、待っている送信と下書きの保存を済ませる。
    var hasUnfinished: Bool { !sending.isEmpty || !dirty.isEmpty }
    func finish() async {
        for (key, timer) in sendTimers { timer.cancel(); await deliver(key) }
        for key in dirty { await saveDraft(key).value }
    }

    // MARK: Claude

    static var claudeApp: URL? { NSWorkspace.shared.urlForApplication(toOpen: URL(string: "claude://claude.ai/new")!) }

    /// 拡張機能が最後に動いた日時。
    static var extensionSeen: Date? {
        let file = folderURL.appendingPathComponent("extension-seen").path
        return (try? FileManager.default.attributesOfItem(atPath: file))?[.modificationDate] as? Date
    }

    func handOff(_ key: ThreadKey, id: String? = nil) -> String { handoffs.issue(key, id: id) }

    func focusClaude() {
        guard let key = current else { return }
        claudeFocus = Focus(key: key, count: claudeFocus.count + 1)
    }

    /// 続きで頼んだ内容。新しいチャットで頼み直すときに使う。
    @Published private(set) var continuedAsk: (key: ThreadKey, request: ClaudeRequest, wish: String)?

    func askAnew() {
        guard let last = continuedAsk else { return }
        ask(last.request, wish: last.wish, about: last.key, anew: true)
    }

    func ask(_ request: ClaudeRequest, wish: String = "", about key: ThreadKey? = nil, anew: Bool = false) {
        guard let key = key ?? current, let thread = handedThread(key) else { return }
        guard let claude = Self.claudeApp else {
            notice = Notice(title: "Claude Desktop が見つかりません", detail: "claude.com/download から Mac 版を入れて、ログインしてください。")
            return
        }
        let draft = outgoing[key]?.draft.plain ?? ""
        askedText[key] = outgoing[key]?.draft.text ?? ""
        continuedAsk = nil
        // 特定のチャットに指示を入れて開くリンクはないので、コピーして Claude を前に出す。
        if !anew, !alwaysInline, Self.extensionSeen != nil, let id = handoffs.continued(key) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(request.prompt(handoffID: id, wish: wish), forType: .string)
            continuedAsk = (key, request, wish)
            activity[key] = "コピーしました。さっきのチャットで ⌘V、Enter を押してください"
            NSWorkspace.shared.openApplication(at: claude, configuration: NSWorkspace.OpenConfiguration())
            return
        }
        let prompt: String
        if alwaysInline || Self.extensionSeen == nil {
            let inline = request.inlinePrompt(thread: thread, draft: draft, wish: wish)
            prompt = inline.text
            activity[key] = inline.truncated
                ? "長いため、古い部分を省いて渡しました。Claude で Enter を押してください" : "Claude で Enter を押してください。返事は手で写します"
        } else {
            prompt = request.prompt(handoffID: handOff(key), wish: wish)
            activity[key] = "Claude で Enter を押してください"
        }
        NSWorkspace.shared.open(ClaudeRequest.link(prompt: prompt))
    }

    /// Claude に渡す内容。新しいメールには、元になるやり取りがない。
    fileprivate func handedThread(_ key: ThreadKey) -> MailThread? {
        if key.account.isEmpty { return outgoing[key].map { MailThread(account: $0.account, threadID: key.id, historyID: "", snippet: "", messages: []) } }
        return full[key]
    }

    fileprivate func receive(_ body: String, for key: ThreadKey) -> WriteStatus {
        let now = outgoing[key]?.draft
        let changed = now?.hasHumanText == true && askedText[key] != now?.text
        askedText[key] = nil
        continuedAsk = nil
        if changed {
            pending[key] = body
            composing.insert(key)
            activity[key] = "Claude の下書きが届きました"
        } else { insert(body, into: key) }
        comeBack(to: key)
        return changed ? .waiting : .inserted
    }

    /// 下書きが届いたら、確かめられるように ClaudeMail を前に出す。別のメールを見ている最中なら、知らせるだけにする。
    private func comeBack(to key: ThreadKey) {
        let seen = windows[key]?.isKeyWindow == true || frontMail == nil && screen == .mail && (newKey ?? selectedID) == key
        guard !seen || !NSApp.isActive else { return }
        let show = { [weak self] in
            guard let self else { return }
            if let window = self.windows[key] { return window.makeKeyAndOrderFront(nil) }
            self.showMail()
            self.picked = []
            if key.account.isEmpty { self.newKey = key } else { self.newKey = nil; self.selectedID = key }
        }
        if NSApp.isActive {
            toast = Toast(text: "Claude の下書きが届きました", button: "開く", action: show)
        } else {
            show()
            NSApp.activate(ignoringOtherApps: true)
            NSApp.requestUserAttention(.informationalRequest)
        }
    }

    func acceptPending(_ key: ThreadKey) {
        guard let body = pending.removeValue(forKey: key) else { return }
        insert(body, into: key)
    }

    private func insert(_ body: String, into key: ThreadKey) {
        prepare(key)
        edit(key) { $0.draft.insertFromClaude(body) }
        activity[key] = "下書きが入りました。確かめて送ってください"
    }
    private func prepare(_ key: ThreadKey) {
        if outgoing[key] == nil, let thread = full[key], let message = thread.latest { outgoing[key] = Outgoing(.reply, to: message, in: thread); sign(key) }
        composing.insert(key)
    }

    func installExtension() {
        guard let file = Bundle.main.url(forResource: "ClaudeMail", withExtension: "mcpb"), let app = Self.claudeApp else {
            notice = Notice(title: "拡張機能を入れられません", detail: "Claude Desktop が入っているか確認してください。")
            return
        }
        NSWorkspace.shared.open([file], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    fileprivate func knowledge() -> String { (try? String(contentsOf: knowledgeFile, encoding: .utf8)) ?? "" }

    private static let knowledgeTemplate = """
    # メールの書き方のメモ
    （ここに書いたことを、Claude が返信の下書きに使います。自由に書き換えてください）

    - 結論を先に書く
    - 短く、丁寧に
    """
}

private struct Backend: BridgeBackend {
    let model: AppModel

    func readMail(handoffID: String) throws -> ReadMailResult {
        try MainActor.assumeIsolated {
            let thread = try find(handoffID)
            let key = try self.key(handoffID)
            model.handoffs.didRead(handoffID)
            model.activity[key] = "Claude が読んでいます…"
            return ReadMailResult(thread: thread, knowledge: model.knowledge(), draft: model.outgoing[key]?.draft.plain ?? "")
        }
    }

    func writeReplyDraft(handoffID: String, body: String) throws -> WriteStatus {
        try MainActor.assumeIsolated {
            _ = try find(handoffID)
            let key = try self.key(handoffID)
            guard model.sending[key] == nil else { throw BridgeError("この返信は、今送信しているところです。") }
            return model.receive(body, for: key)
        }
    }

    @MainActor private func find(_ handoffID: String) throws -> MailThread {
        guard let thread = model.handedThread(try self.key(handoffID)) else { throw BridgeError.unknownHandoff }
        return thread
    }
    @MainActor private func key(_ handoffID: String) throws -> ThreadKey {
        guard let key = model.handoffs.thread(for: handoffID) else { throw BridgeError.unknownHandoff }
        return key
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
