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
    struct List: Equatable { var threads: [MailThread] = []; var more = false; var token: String? }
    enum Screen { case mail, calendar }

    // 表示
    @Published var screen = Screen.mail {
        didSet { if screen != oldValue { NSApp.keyWindow?.makeFirstResponder(nil) } }
    }
    @Published var sidebar = UserDefaults.standard.object(forKey: "sidebar") as? Bool ?? true { didSet { if !folding { UserDefaults.standard.set(sidebar, forKey: "sidebar") } } }
    private var folding = false, wasOpen = false
    /// 窓が狭い間は左の欄をしまい、広げたら戻す。返信や送信のボタンが、窓の外に出ないようにする。
    func fold(_ narrow: Bool) {
        folding = true
        if narrow { wasOpen = sidebar; if sidebar { sidebar = false } } else if wasOpen { sidebar = true; wasOpen = false }
        folding = false
    }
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
    /// アカウントごとの、この Mac に置いた控え。一覧はここから出し、Gmail とは変わった分だけをやり取りする。
    private(set) var stores: [String: MailStore] = [:]
    let cache = MailCache(AppModel.folderURL.appendingPathComponent("cache", isDirectory: true))
    private var syncing: [String: Task<Bool, Error>] = [:]
    private var unsaved: Set<String> = []
    private var saveStores: Task<Void, Never>?
    /// 数え直すラベル。続けて片づけたときは、まとめて 1 回にする。
    private var recounting: [String: Set<String>] = [:]
    /// 起動してから、ラベルをすべて数えたアカウント。
    private var counted: Set<String> = []
    /// 一覧を Gmail と照らし合わせた時刻。
    private var verified: [String: Date] = [:]
    private var opening: Task<Void, Never>?
    /// 開けなかったメールと、その理由。
    @Published private(set) var unopened: [ThreadKey: String] = [:]
    /// 開いたときに未読だったメール。たたまずに見せる。
    @Published private(set) var fresh: [ThreadKey: Set<String>] = [:]
    /// 送る前の 5 秒間だけ出す知らせ。ほかの知らせに消されないよう、分けてある。
    @Published private(set) var outbox: Toast?
    /// 添付を読み込んでいるメール。終わるまで送れない。
    @Published private(set) var attaching: Set<ThreadKey> = []
    /// 開いている途中の添付。
    @Published private(set) var fetching: Set<String> = []
    private let files: NSCache<NSString, NSData> = {
        let new = NSCache<NSString, NSData>()
        new.totalCostLimit = 200_000_000
        return new
    }()
    /// 値が変わるたびに、宛先か本文へ移る。
    @Published private(set) var writeFocus = Focus()

    // 別の窓
    /// 1 通だけで開いている窓。
    @Published private(set) var windows: [ThreadKey: NSWindow] = [:]
    @Published private(set) var calendarWindow: NSWindow?
    var opener: OpenWindowAction?

    // メール
    @Published private(set) var lists: [String: List] = [:]
    /// 続きの読み込みに失敗した。自動では繰り返さない。
    @Published private(set) var moreFailed = false
    /// すべて既読にしている途中か、すべてゴミ箱へ移している途中のフォルダー。
    @Published var clearing: Folder?
    @Published private(set) var labels: [String: [MailLabel]] = [:] {
        didSet {
            let unread = labels.values.joined().filter { $0.id == "INBOX" }.reduce(0) { $0 + $1.unread }
            NSApp?.dockTile.badgeLabel = unread > 0 ? "\(unread)" : nil
        }
    }
    @Published private(set) var full: [ThreadKey: MailThread] = [:]
    @Published private(set) var errors: [String: GoogleError] = [:]

    // 書いているメール
    @Published private(set) var outgoing: [ThreadKey: Outgoing] = [:]
    @Published var composing: Set<ThreadKey> = []
    @Published private(set) var newKey: ThreadKey?
    @Published private(set) var sending: [ThreadKey: Outgoing] = [:]
    @Published private(set) var saved: [ThreadKey: String] = [:]
    var draftIDs: [ThreadKey: String] = [:]
    /// 下書きの番号ごとの、これまでのメールの番号。保存し直すと、メールだけでなくやり取りの番号も変わることがあり、一覧の古い行と結び付けるのに使う。
    private(set) var draftPast: [String: Set<String>] = [:]
    /// 片づける候補。確かめている間は nil。
    @Published var leftDrafts: [LeftDraft]?
    @Published var sweepOpen = false
    @Published var sweepNote = ""
    var sweeping: Task<Void, Never>?
    private var dirty: Set<ThreadKey> = []
    private var saveTimers: [ThreadKey: Task<Void, Never>] = [:]
    /// 送り主を変えた回数。前のアカウントへの保存が後から終わったとき、それと分かるようにする。
    private var turns: [ThreadKey: Int] = [:]
    /// 元のメールの添付を付けている途中の仕事。
    private var attachJobs: [ThreadKey: (id: UUID, task: Task<Void, Never>, message: MailMessage, files: Bool)] = [:]
    private(set) var saveTasks: [ThreadKey: Task<Void, Never>] = [:]
    private var sendTimers: [ThreadKey: Task<Void, Never>] = [:]

    // Claude
    @Published var pending: [ThreadKey: String] = [:]
    @Published var activity: [ThreadKey: String] = [:]
    @Published var knowledgeFile: URL { didSet { UserDefaults.standard.set(knowledgeFile.path, forKey: "knowledgeFile") } }
    /// Claude と自動連携するか。下書きを返信欄にも入れてもらい、Enter も代わりに押す。切っても、下書きは Claude の画面に出る。
    @Published var fillsDraft = UserDefaults.standard.object(forKey: "fillsDraft") as? Bool ?? true { didSet { UserDefaults.standard.set(fillsDraft, forKey: "fillsDraft") } }
    /// Enter を押す部品に、macOS の許可があるか。まだ分からなければ nil。
    @Published var courierAllowed: Bool?
    var delivering = false
    /// 返信欄に入れてもらえるか。できなければ、下書きは Claude の画面に出る。
    var canFill: Bool { !alwaysInline && Self.extensionSeen != nil }
    @Published var alwaysInline: Bool { didSet { UserDefaults.standard.set(alwaysInline, forKey: "alwaysInline") } }
    fileprivate(set) var handoffs = Handoffs()
    /// Claude に頼んだときの返信欄の文。そのままなら、確認せずに置き換えてよい。
    private var askedText: [ThreadKey: String] = [:]
    private var server: BridgeServer?

    // 受信トレイのグループ（Groups.swift）
    @Published var groups = GroupBook() { didSet { known = [:] } }
    /// 一度決めたグループ。画面を描くたびに決め直さない。
    var known: [ThreadKey: (version: String, group: MailGroup)] = [:]
    @Published var grouped = UserDefaults.standard.object(forKey: "grouped") as? Bool ?? true { didSet { UserDefaults.standard.set(grouped, forKey: "grouped") } }
    /// 左の欄の並びと、隠した項目。
    @Published var side = (UserDefaults.standard.data(forKey: "side").flatMap { try? JSONDecoder().decode(SideOrder.self, from: $0) }) ?? SideOrder() {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(side), forKey: "side") }
    }
    @Published var sideEditing = false
    @Published var order = ThreadOrder(rawValue: UserDefaults.standard.string(forKey: "order") ?? "") ?? .newest { didSet { UserDefaults.standard.set(order.rawValue, forKey: "order") } }
    @Published var folded = Set((UserDefaults.standard.stringArray(forKey: "folded") ?? ["broadcast"]).compactMap(MailGroup.init)) {
        didSet { UserDefaults.standard.set(folded.map(\.rawValue), forKey: "folded") }
    }
    var reading: Set<ThreadKey> = []
    /// 旗のラベルを用意している途中のアカウント（Flags.swift）。
    var makingFlags: Set<String> = []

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
    var noticed: Set<String> = []
    /// 起動してから、返事を尋ねた招待。
    var asked: Set<String> = []
    func busy(_ file: String, _ on: Bool) { if on { fetching.insert(file) } else { fetching.remove(file) } }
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
    var lastUndo: (() -> Void)?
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
        if SelfTest.isOn { try? FileManager.default.removeItem(at: Self.folderURL.appendingPathComponent("cache")) }
        calendar.cache = cache
        calendar.tell = { [weak self] in self?.toast = Toast(text: $0) }
        startExtras()
        URLCache.shared.removeAllCachedResponses()
        do { vault = try store.load(); vaultRead = true } catch { fail("Google のログイン情報を読めませんでした", error) }
        accountsChanged()
        updater.prepare = { [weak self] in
            guard let self, await !self.finish() else { return true }
            return self.leaveAnyway()
        }
        updater.vault = { [weak self] in self?.vaultRead == true ? self?.vault : nil }
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] note in
            guard let window = note.object as? NSWindow else { return }
            MainActor.assumeIsolated { self?.closed(window) }
        }
        poll = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh(quiet: true) }
        }
    }

    func stop() {
        server?.stop()
        for email in unsaved { if let store = stores[email] { cache.save(store, email) } }
    }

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
        opener?(id: "mail", value: key)
    }
    func opened(_ key: ThreadKey, in window: NSWindow) {
        guard windows[key] !== window else { return }
        windows[key] = window
        load(key, reading: true)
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

    /// ログイン情報を読めているか。読めないまま書くと、前のアカウントが全部消える。
    private var vaultRead = false
    private func save(_ change: (inout Vault) -> Void) throws {
        if !vaultRead { vault = try store.load(); vaultRead = true }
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

    /// 並び順を 1 つ前か後ろへ。アカウントが並ぶ所は、すべてこの順になる。
    func stepAccount(_ email: String, _ by: Int) {
        guard let i = accounts.firstIndex(where: { $0.email == email }), accounts.indices.contains(i + by) else { return }
        do { try save { $0.accounts.swapAt(i, i + by) } } catch { fail("順番を変えられませんでした", error) }
    }

    func removeAccount(_ email: String) {
        do { try save { $0.accounts.removeAll { $0.email == email } } } catch { return fail("外せませんでした", error) }
        sessions[email] = nil
        forget(email)
        lists[email] = nil
        stores[email] = nil
        unsaved.remove(email)
        counted.remove(email)
        verified = verified.filter { !$0.key.hasPrefix(email + "/") }
        cache.remove(email)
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
        for a in accounts where stores[a.email] == nil {
            let saved = cache.mail(a.email) ?? MailStore()
            stores[a.email] = saved
            labels[a.email] = saved.labels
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
        order.sort(ThreadMerge.merge(shownAccounts.compactMap { a in lists[a.email].map { ($0.threads, $0.more) } }), outgoing: folder.isOutgoing)
    }
    var hasMore: Bool { shownAccounts.contains { lists[$0.email]?.more == true } }
    var selected: MailThread? { selectedID.flatMap { full[$0] } }

    func count(_ folder: Folder) -> Int {
        let id = folder.countID
        let shown: [String]
        if case .label(let account, _, _) = folder { shown = [account] } else { shown = accounts.map(\.email).filter { filter == nil || $0 == filter } }
        return shown.reduce(0) { sum, email in
            let label = labels[email]?.first { $0.id == id }
            return sum + ((id == "DRAFT" ? label?.total : label?.unread) ?? 0)
        }
    }

    /// フォルダー名の後ろに付ける数。下書きは件数、ほかは未読。なければ空。
    func countText(_ folder: Folder) -> String {
        let n = count(folder)
        let over = accounts.contains { a in (filter == nil || a.email == filter) && labels[a.email]?.first { $0.id == folder.countID }?.over == true }
        return n == 0 ? "" : "（\(n)\(over ? "+" : "")）"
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
        lists = [:]
        moreFailed = false
        for a in accounts { publish(a.email) }
        refresh(quiet: false)
    }

    /// 控えから、いま見ている一覧を画面に写す。
    private func publish(_ email: String) {
        guard searched.isEmpty else { return }
        let new = stores[email]?.list(scope).map { List(threads: $0.threads, more: $0.more) }
        if lists[email] != new { lists[email] = new }
    }

    private func keep(_ email: String) {
        unsaved.insert(email)
        guard saveStores == nil else { return }
        saveStores = Task {
            try? await Task.sleep(for: .seconds(3))
            saveStores = nil
            for email in unsaved {
                guard let store = stores[email] else { continue }
                Task.detached(priority: .utility) { [cache] in cache.save(store, email) }
            }
            unsaved = []
        }
    }

    /// `quiet` は 60 秒ごとの確認。`thorough` は、人が「確かめる」を押したとき。
    func refresh(quiet: Bool, thorough: Bool = false) {
        generation += 1
        let now = generation
        let (folder, searched, shown) = (scope, searched, shownAccounts)
        if !quiet { loading = true }
        // 前のフォルダーの読み込みが残っていたら、やめる。読めた分は覚えてあるので、無駄にならない。
        listing?.cancel()
        listing = Task {
            await GoogleSession.$ceiling.withValue(GoogleSession.listing) {
                await withTaskGroup(of: Void.self) { group in
                    for a in shown { group.addTask { await self.update(a.email, folder, searched, now, thorough) } }
                }
            }
            guard now == generation else { return }
            loading = false
            if notifies, !SelfTest.isOn { Notifier.shared.ask() }
            for a in accounts {
                let hidden = !shown.contains { $0.email == a.email }
                Task {
                    await GoogleSession.$ceiling.withValue(GoogleSession.background) {
                        if hidden { _ = try? await sync(a.email) }
                        await learn(a.email)
                    }
                }
            }
        }
        for a in accounts where counted.insert(a.email).inserted || thorough { Task { await reloadLabels(a.email) } }
        if screen == .calendar || calendarWindow != nil { calendar.reload(thorough: thorough) }
    }

    private func update(_ email: String, _ folder: Folder, _ query: String, _ now: Int, _ thorough: Bool) async {
        do {
            if query.isEmpty {
                let first = stores[email]?.needsList(folder) ?? true
                // 初めて開くフォルダーは、先に一覧を出す。前に開いたものは、変わった分だけ確かめる。
                if !first || stores[email]?.history == nil { try await sync(email) }
                if first || thorough || stores[email]?.needsList(folder) == true { try await loadTop(email, folder) }
                if first { try await sync(email) }
                await verify(email, folder, now: thorough)
            } else {
                let changed = try await sync(email)
                if changed || thorough || lists[email] == nil {
                    let page = try await gmail(email).list(folder, query: query, page: nil, known: stores[email]?.threads ?? [:])
                    guard now == generation else { return }
                    var new = List(threads: page.threads, more: page.next != nil, token: page.next)
                    // 続きまで読んであれば、古い側は残す。
                    if let old = lists[email], new.more, old.threads.count > new.threads.count, let floor = page.threads.map(\.date).min() {
                        let ids = Set(page.threads.map(\.threadID)), rest = old.threads.filter { $0.date < floor && !ids.contains($0.threadID) }
                        if !rest.isEmpty { new = List(threads: new.threads + rest, more: old.more, token: old.token) }
                    }
                    lists[email] = new
                }
            }
            if errors[email] != nil { errors[email] = nil }
        } catch {
            guard now == generation, !(error is CancellationError) else { return }
            errors[email] = error as? GoogleError ?? GoogleError(error.localizedDescription)
            if lists[email] == nil { lists[email] = List() }
        }
    }

    /// 出している一覧を Gmail と照らし合わせ、もうそこにないものを読み直す。控えが何かでずれても、ここで直る。
    private func verify(_ email: String, _ folder: Folder, now: Bool) async {
        let name = "\(email)/\(folder.countID)"
        guard now || verified[name].map({ $0 < Date() - 600 }) ?? true else { return }
        do {
            let api = try gmail(email)
            var listed: Set<String> = [], page: String?, tries = 0
            repeat {
                let part = try await api.index(folder, page: page)
                listed.formUnion(part.ids)
                (page, tries) = (part.next, tries + 1)
            } while page != nil && tries < 4 && stores[email]?.strays(folder, listed: listed).isEmpty == false
            let strays = Array((stores[email]?.strays(folder, listed: listed) ?? []).prefix(60))
            var fixed: [MailThread] = []
            for (id, thread) in try await inOrder(strays, { id in (id, try await api.summary(id, version: nil)) }) {
                if let thread { stores[email]?.put(thread); fixed.append(thread) } else { stores[email]?.drop(id) }
            }
            if !strays.isEmpty { settle(email, fixed, []) }
            verified[name] = Date()
        } catch {} // 次の確認で、またやってみる。
    }

    private func loadTop(_ email: String, _ folder: Folder) async throws {
        let api = try gmail(email)
        // 何も出ていないときは、上の数件だけ先に出す。読んだ分は使い回すので、二度読みにはならない。
        if stores[email]?.list(folder) == nil {
            let top = try await api.list(folder, query: "", page: nil, known: stores[email]?.threads ?? [:], max: 12)
            if !top.threads.isEmpty { stores[email]?.setTop(folder, top); publish(email) }
        }
        let page = try await api.list(folder, query: "", page: nil, known: stores[email]?.threads ?? [:])
        stores[email]?.setTop(folder, page)
        settle(email, page.threads, folder == .system("SPAM") ? [] : page.threads)
    }

    /// 新しく読んだ分を、画面・相手の候補・グループ分けに行き渡らせる。
    private func settle(_ email: String, _ threads: [MailThread], _ met: [MailThread]) {
        publish(email)
        keep(email)
        meet(met)
        readForGroups(threads.filter { Folder.system("INBOX").holds($0) })
        for key in Set(windows.keys).union([selectedID].compactMap { $0 }) where key.account == email {
            guard let new = stores[email]?.threads[key.id], let old = full[key] else { continue }
            if let same = old.refreshed(by: new) { if same != old { full[key] = same } } else { load(key) }
        }
    }

    /// 前に確かめた後の変化だけを受け取る。何か変わっていたら true。同じアカウントで重なったら、1 本にまとめる。
    @discardableResult
    private func sync(_ email: String) async throws -> Bool {
        if let running = syncing[email] { return try await running.value }
        let task = Task { try await pull(email) }
        syncing[email] = task
        defer { syncing[email] = nil }
        return try await task.value
    }

    private func pull(_ email: String) async throws -> Bool {
        let api = try gmail(email)
        guard let start = stores[email]?.history else {
            let version = try await api.version()
            stores[email]?.history = version
            return true
        }
        let changes: MailChanges
        do { changes = try await api.changes(since: start) } catch let e as GoogleError where e.kind == .notFound {
            // 長く開かなかったなどで、続きを教えてもらえない。読み直す。
            let version = try await api.version()
            stores[email]?.distrust()
            stores[email]?.history = version
            await reloadLabels(email)
            return true
        }
        guard !changes.steps.isEmpty else {
            stores[email]?.history = changes.latest
            return false
        }
        let touched = changes.threads
        func names() -> Set<String> { touched.reduce(into: []) { $0.formUnion(stores[email]?.threads[$1]?.labels ?? []) } }
        var moved = names()
        let wanted = stores[email]?.apply(changes) ?? []
        publish(email)
        var new: [MailThread] = []
        if wanted.count > 150 { stores[email]?.distrust() } else {
            for (id, thread) in try await inOrder(wanted, { id in (id, try await api.summary(id, version: nil)) }) {
                if let thread { stores[email]?.put(thread); new.append(thread) } else { stores[email]?.drop(id) }
            }
        }
        try await lowerFlags(email, changes)
        stores[email]?.history = changes.latest
        moved.formUnion(names())
        settle(email, new, new.filter { !$0.labels.contains("SPAM") })
        recount(email, moved.union(changes.labels))
        tellNew(email, new)
        return true
    }

    func loadMore() {
        guard !loading else { return }
        loading = true
        moreFailed = false
        let (now, folder, searched) = (generation, scope, searched)
        Task {
            for a in shownAccounts where lists[a.email]?.more == true {
                do {
                    try await GoogleSession.$ceiling.withValue(GoogleSession.listing) {
                        if searched.isEmpty { try await deepen(a.email, folder) } else {
                            let page = try await gmail(a.email).list(folder, query: searched, page: lists[a.email]?.token, known: stores[a.email]?.threads ?? [:])
                            guard now == generation else { return }
                            let ids = Set(lists[a.email]?.threads.map(\.threadID) ?? [])
                            lists[a.email]?.threads += page.threads.filter { !ids.contains($0.threadID) }
                            lists[a.email]?.more = page.next != nil
                            lists[a.email]?.token = page.next
                        }
                    }
                } catch { moreFailed = now == generation; fail("続きを読み込めませんでした", error); break }
            }
            if now == generation { loading = false }
        }
    }
    private func deepen(_ email: String, _ folder: Folder) async throws {
        var token = stores[email]?.token(folder), query = ""
        // 前に終えたときの続きは、いちばん古いメールの日時から探す。
        if token == nil, let oldest = stores[email]?.list(folder)?.threads.last?.date { query = "before:\(Int(oldest.timeIntervalSince1970) + 1)" }
        while true {
            let page = try await gmail(email).list(folder, query: query, page: token, known: stores[email]?.threads ?? [:])
            let added = stores[email]?.append(folder, page, resumable: query.isEmpty) ?? 0
            token = page.next
            if added > 0 || token == nil { settle(email, page.threads, []); return }
        }
    }

    // MARK: 開く・整理する

    func select(_ key: ThreadKey) {
        newKey = nil
        picked = []
        anchor = key
        selectedID = key
        load(key, byUser: true)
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

    /// 一覧に出ているメールを全部選ぶ。たたんだグループの中と、まだ読み込んでいない分は入らない。
    func pickAll() {
        let ids = visibleThreads.map(\.id)
        guard ids.count > 1 else { if let one = ids.first { select(one) }; return }
        // 読んでいる途中のメールが後から届いて、既読になるのを防ぐ。
        opening?.cancel()
        newKey = nil
        anchor = ids[0]
        picked = Set(ids)
        if hasMore { toast = Toast(text: "読み込んだ \(ids.count) 件を選びました。下まで送ると、続きが出ます") }
    }

    /// 一覧で色を付けるか。
    func isSelected(_ key: ThreadKey) -> Bool { newKey == nil && (picked.isEmpty ? selectedID == key : picked.contains(key)) }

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

    /// 前に読んだ本文が今も同じなら、それを使う。`patient` なら、続けて送っている間は取り寄せない。
    func body(_ key: ThreadKey, patient: Bool = false) async throws -> MailThread {
        if let summary = stores[key.account]?.threads[key.id] ?? lists[key.account]?.threads.first(where: { $0.id == key }) {
            if let same = full[key]?.refreshed(by: summary) { return same }
            if let same = await Task.detached(operation: { [cache] in cache.body(key) }).value?.refreshed(by: summary) { return same }
        }
        if patient { try await Task.sleep(for: .milliseconds(150)) }
        let new = try await gmail(key.account).thread(key.id)
        Task.detached(priority: .utility) { [cache] in cache.save(body: new) }
        return new
    }

    /// `byUser` は、人が一覧から選んだとき。既読にするのは、人が開いたときだけ。
    private func load(_ key: ThreadKey, byUser: Bool = false, reading: Bool = false) {
        let task = Task {
            do {
                let thread = try await body(key, patient: byUser)
                if Task.isCancelled { return }
                if full[key] != thread { full[key] = thread }
                unopened[key] = nil
                if grouped, thread.labels.contains("INBOX") { Task { await readGroup(thread) } }
                guard selectedID == key || windows[key] != nil else { return }
                if byUser || reading {
                    let new = Set(thread.live.filter { $0.labels.contains("UNREAD") }.map(\.id))
                    if fresh[key] != new { fresh[key] = new }
                    if !new.isEmpty { change([key], remove: ["UNREAD"]) }
                }
                // 下書きの一覧から開いたら、すぐ続きを書けるようにする。
                if byUser, folder == .system("DRAFT"), let last = thread.live.last(where: \.isDraft) {
                    if outgoing[key] == nil { resume(last, in: thread) } else { composing.insert(key) }
                }
            } catch {
                guard !(error is CancellationError), !Task.isCancelled, selectedID == key || windows[key] != nil, full[key] == nil else { return }
                unopened[key] = error.localizedDescription
            }
        }
        if byUser { opening?.cancel(); opening = task }
    }
    func retry(_ key: ThreadKey) { unopened[key] = nil; load(key, byUser: selectedID == key, reading: true) }

    func thread(_ key: ThreadKey) -> MailThread? {
        lists[key.account]?.threads.first { $0.id == key } ?? stores[key.account]?.threads[key.id] ?? full[key]
    }

    func change(_ keys: [ThreadKey], add: Set<String> = [], remove: Set<String> = []) {
        for key in keys { apply(key, add: add, remove: remove) }
        // スターやラベルを外して、今の一覧に当てはまらなくなった行は、すぐ消す。開いているメールは、読み続けられるように閉じない。
        if !add.union(remove).subtracting(["UNREAD"]).isEmpty {
            Set(keys.map(\.account)).forEach(publish)
            if searched.isEmpty { picked.subtract(keys.filter { key in thread(key).map { !scope.holds($0) } ?? true }) }
            if picked.count < 2 { picked = [] }
        }
        // 未読に戻したら、Gmail と同じように一覧へ戻る。
        if add.contains("UNREAD"), let open = selectedID, keys.contains(open) { unselect() }
        Task {
            do {
                _ = try await inOrder(keys) { key in try await self.gmail(key.account).modify(key.id, add: add, remove: remove) }
                recount(keys, add.union(remove))
            } catch { undone(keys, "変更できませんでした", error) }
        }
    }
    /// 失敗したら、画面だけ変わったままにならないよう、Gmail から読み直す。
    private func undone(_ keys: [ThreadKey], _ title: String, _ error: Error) {
        fail(title, error)
        Task {
            for (email, some) in Dictionary(grouping: keys, by: \.account) {
                // 一覧から外した行は、先頭を読み直しただけでは戻らない。1 件ずつ読んで戻す。
                do {
                    let api = try gmail(email)
                    var back: [MailThread] = []
                    for (id, thread) in try await inOrder(some.map(\.id), { id in (id, try await api.summary(id, version: nil)) }) {
                        if let thread { stores[email]?.put(thread); back.append(thread) } else { stores[email]?.drop(id) }
                    }
                    settle(email, back, [])
                } catch { stores[email]?.distrust(some.map(\.id)) }
            }
            refresh(quiet: true)
        }
    }
    private func recount(_ keys: [ThreadKey], _ changed: Set<String>) {
        for (email, some) in Dictionary(grouping: keys, by: \.account) {
            recount(email, some.reduce(into: changed) { $0.formUnion(thread($1)?.labels ?? []) })
        }
    }
    private func recount(_ email: String, _ changed: Set<String>) {
        let waiting = recounting[email] != nil
        recounting[email, default: []].formUnion(changed)
        guard !waiting else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            let changed = recounting.removeValue(forKey: email) ?? []
            if !changed.isEmpty { await reloadLabels(email, changed: changed) }
        }
    }
    func toggleStar(_ keys: [ThreadKey]) {
        if keys.allSatisfy({ thread($0)?.starred == true }) { change(keys, remove: ["STARRED"]) } else { change(keys, add: ["STARRED"]) }
    }
    /// `changed` を渡すと、そのラベルだけを数え直す。
    func reloadLabels(_ email: String, changed: Set<String>? = nil) async {
        let old = changed == nil ? [] : stores[email]?.labels ?? []
        guard let new = try? await gmail(email).labels(old, changed: changed ?? []), stores[email] != nil else { return }
        stores[email]?.labels = new
        if labels[email] != new { labels[email] = new }
        keep(email)
        await readyFlags(email, new)
    }
    func apply(_ key: ThreadKey, add: Set<String>, remove: Set<String>) {
        full[key]?.setLabels(add: add, remove: remove)
        stores[key.account]?.setLabels(key.id, add: add, remove: remove)
        keep(key.account)
        if let i = lists[key.account]?.threads.firstIndex(where: { $0.id == key }) {
            lists[key.account]?.threads[i].setLabels(add: add, remove: remove)
        }
    }

    /// いま書いている下書きの、メールの番号。
    func writingMessages(_ api: GmailAPI, _ account: String) async throws -> Set<String> {
        var out: Set<String> = []
        for (key, id) in draftIDs where outgoing[key]?.account == account { if let m = try await api.draftMessage(id) { out.insert(m) } }
        return out
    }
    /// 手元の控えと画面で、既読にする・未読に戻す。
    func setUnread(_ messages: Set<String>, _ account: String, _ unread: Bool) {
        stores[account]?.setUnread(messages, unread)
        for (key, thread) in full where key.account == account { if let new = thread.withUnread(messages, unread) { full[key] = new } }
        if let list = lists[account] {
            let new = list.threads.map { $0.withUnread(messages, unread) ?? $0 }
            if new != list.threads { lists[account]?.threads = new }
        }
        keep(account)
    }
    func distrust(_ account: String) { stores[account]?.distrust() }
    /// 下書きだけを、手元でもゴミ箱へ移す・戻す。
    func mark(_ drafts: [(thread: ThreadKey, message: String)], trashed: Bool) {
        for d in drafts {
            func change(_ t: MailThread) -> MailThread {
                var t = t
                for i in t.messages.indices where t.messages[i].id == d.message {
                    if trashed { t.messages[i].labels.insert("TRASH") } else { t.messages[i].labels.remove("TRASH") }
                }
                return t
            }
            if let old = stores[d.thread.account]?.threads[d.thread.id] { stores[d.thread.account]?.put(change(old)) }
            if let old = full[d.thread] { full[d.thread] = change(old) }
        }
        for a in Set(drafts.map(\.thread.account)) { publish(a); keep(a) }
    }

    func move(_ keys: [ThreadKey], to place: Place) {
        // 下書きの一覧では、受け取ったメールまで捨てないよう、下書きだけを移す。
        // メールだけの窓から頼まれたときは、主な窓で何を見ているかに左右されないようにする。
        let front = frontMail.flatMap { keys == [$0] ? $0 : nil }
        let scope = front == nil ? scope : .all
        if place == .trash, scope == .system("DRAFT") {
            let drafts = keys.flatMap { key in (thread(key)?.live ?? []).filter(\.isDraft).map { (thread: key, message: $0.id) } }
            guard !drafts.isEmpty, drafts.count == 1 || Self.sureToTrash(drafts.count) else { return }
            let open = draftIDs
            for key in keys where outgoing[key] != nil { close(key); draftIDs[key] = nil }
            if let id = selectedID, keys.contains(id) { selectedID = nil }
            picked = []
            return trashDrafts(drafts, open: open)
        }
        var keys = keys
        if case .label(let account, _, let name) = place {
            let mine = keys.filter { $0.account == account }
            if mine.count < keys.count { notice = Notice(title: "移せないメールがあります", detail: "「\(name)」は \(label(account)) のラベルです。ほかのアカウントのメールは移せません。") }
            keys = mine
        }
        // 旗のラベルへ移すのは、旗を付けることとみなす。受信トレイからは外さない。
        if case .label(let account, let id, let name) = place, flagIDs(account).values.contains(id) {
            guard !keys.isEmpty else { return }
            change(keys, add: [id])
            toast = Toast(text: "「\(name)」を付けました")
            return
        }
        let jobs = keys.compactMap { key -> (key: ThreadKey, change: LabelChange)? in
            guard let thread = thread(key) else { return nil }
            // ゴミ箱を見ているときは、一部だけがゴミ箱にあるやり取りも、ゴミ箱から出せるようにする。
            let labels = scope == .system("TRASH") ? thread.messages.reduce(into: Set()) { $0.formUnion($1.labels) } : thread.labels
            var change = LabelChange(to: place, from: scope, labels: labels)
            // 受信トレイから片づけたら、旗も外す。元に戻すと、一緒に戻る。
            if change.remove.contains("INBOX") { change.remove.formUnion(labels.intersection(flagIDs(key.account).values)) }
            return change.isEmpty ? nil : (key, change)
        }
        guard !jobs.isEmpty else { return }
        // 検索の結果は控えから作り直せないので、外す行を覚えておく。
        let (words, rows) = (searched, searched.isEmpty ? [] : jobs.compactMap { job in lists[job.key.account]?.threads.first { $0.id == job.key } })
        let putBack = { [weak self] in
            guard let self, !words.isEmpty, self.searched == words else { return }
            for row in rows where self.lists[row.account]?.threads.contains(where: { $0.id == row.id }) == false {
                self.lists[row.account]?.threads.append(row)
                self.lists[row.account]?.threads.sort { ($0.date, $0.threadID) > ($1.date, $1.threadID) }
            }
        }
        leave(jobs, openNext: front == nil)
        // 検索中は、移した行も一覧に残る。選んだままにすると、次に選んだものと一緒にまた動いてしまう。
        if place != .starred, !picked.isEmpty, picked.isSubset(of: keys) { unselect() }
        // 1 通だけの窓で片づけたら、その窓は閉じる。
        if let front, place != .inbox { windows[front]?.close() }
        // 知らせと「元に戻す」は、Gmail の返事を待たずに出す。
        let work = Task { try await carry(jobs) }
        let undo = { [weak self] in
            guard let self else { return }
            self.lastUndo = nil
            for job in jobs { self.apply(job.key, add: job.change.remove, remove: job.change.add) }
            Set(jobs.map(\.key.account)).forEach(self.publish)
            putBack()
            Task {
                guard (try? await work.value) != nil else { return }
                do { try await self.carry(jobs.map { ($0.key, $0.change.reversed) }) } catch { self.undone(jobs.map(\.key), "元に戻せませんでした", error) }
            }
            return
        }
        lastUndo = undo
        let note = Toast(text: (jobs.count > 1 ? "\(jobs.count) 件を" : "") + place.done, button: "元に戻す", action: undo)
        toast = note
        Task {
            do { try await work.value } catch {
                if toast?.id == note.id { toast = nil }
                lastUndo = nil
                putBack()
                undone(jobs.map(\.key), "移せませんでした", error)
            }
        }
    }

    func askTrashSpam() {
        guard clearing == nil else { return }
        let names = spamOwners.map { label($0) }.joined(separator: "、")
        guard Ask.sure("迷惑メールをすべてゴミ箱に移動しますか？", "まだ一覧に出ていない古いメールも移動します。\n対象：\(names)", button: "すべてゴミ箱に移動") else { return }
        trashSpam()
    }
    private var spamOwners: [String] { accounts.map(\.email).filter { filter == nil || $0 == filter } }

    /// 迷惑メールを、一覧に出ていない分も含めて、ゴミ箱へ移す。
    func trashSpam() {
        guard clearing == nil else { return }
        let spam = Folder.system("SPAM"), owners = spamOwners
        clearing = spam
        Task {
            defer { clearing = nil }
            var done: [(key: ThreadKey, change: LabelChange)] = []
            for email in owners {
                var jobs: [(key: ThreadKey, change: LabelChange)] = []
                do {
                    let api = try gmail(email)
                    var ids: [String] = [], page: String?
                    repeat {
                        let part = try await api.messages(spam, page: page)
                        ids += part.found.map(\.thread)
                        page = part.next
                    } while page != nil
                    var seen: Set<String> = []
                    jobs = ids.filter { seen.insert($0).inserted }.map { id in
                        let key = ThreadKey(account: email, id: id)
                        return (key, LabelChange(to: .trash, from: spam, labels: (thread(key)?.labels ?? []).union(["SPAM"])))
                    }
                    guard !jobs.isEmpty else { continue }
                    leave(jobs, openNext: false)
                    try await carry(jobs)
                    done += jobs
                } catch {
                    if jobs.isEmpty { fail("迷惑メールを移せませんでした", error) } else { undone(jobs.map(\.key), "移せなかった迷惑メールがあります", error) }
                }
            }
            guard !done.isEmpty else {
                if notice == nil { toast = Toast(text: "迷惑メールはありません") }
                return
            }
            let moved = done
            let undo = { [weak self] in
                guard let self else { return }
                self.lastUndo = nil
                for job in moved { self.apply(job.key, add: job.change.remove, remove: job.change.add) }
                Set(moved.map(\.key.account)).forEach(self.publish)
                Task {
                    do { try await self.carry(moved.map { ($0.key, $0.change.reversed) }) } catch { self.undone(moved.map(\.key), "元に戻せませんでした", error) }
                    self.refresh(quiet: true)
                }
                return
            }
            lastUndo = undo
            toast = Toast(text: "迷惑メール \(moved.count) 件をゴミ箱に移しました", button: "元に戻す", action: undo)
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
        let changed = jobs.reduce(into: Set<String>()) { $0.formUnion($1.change.add.union($1.change.remove)) }
        recount(jobs.map(\.key), changed)
    }

    /// 今の場所からなくなるものを一覧から外し、開いていたメールなら次を開く。
    private func leave(_ jobs: [(key: ThreadKey, change: LabelChange)], openNext: Bool) {
        let ids = visibleThreads.map(\.id)
        for job in jobs { apply(job.key, add: job.change.add, remove: job.change.remove) }
        let gone = Set(jobs.map(\.key).filter { key in thread(key).map { !scope.holds($0) } ?? true })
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
                fetching.insert(file.id)
                defer { fetching.remove(file.id) }
                let data = try await attachment(file, account)
                let url = try Self.write(data, as: file.name, in: FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0])
                toast = Toast(text: "「\(url.lastPathComponent)」をダウンロードしました", button: "Finder で見る") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            } catch { fail("ダウンロードできませんでした", error) }
        }
    }

    func inlineImages(_ message: MailMessage, account: String) async -> [String: String] {
        var found: [String: String] = [:]
        let all = (try? await inOrder(Outgoing.quotedImages(message)) { image in (image, try? await self.picture(image, message, account)) }) ?? []
        for case (let image, let data?) in all { found[image.contentID] = "data:\(image.type);base64,\(data.base64EncodedString())" }
        return found
    }

    /// 添付の中身。一度読んだものは、しばらく覚えておく。
    func attachment(_ file: MailAttachment, _ account: String) async throws -> Data {
        try await content("\(account)/\(file.id)", account, file.messageID, file.attachmentID) { m in m.attachments.first { $0.partID == file.partID }?.attachmentID }
    }
    func picture(_ image: InlineImage, _ message: MailMessage, _ account: String) async throws -> Data {
        try await content("\(account)/\(message.id)/cid:\(image.contentID)", account, message.id, image.attachmentID) { m in m.inlineImages.first { $0.contentID == image.contentID }?.attachmentID }
    }
    private func content(_ name: String, _ account: String, _ message: String, _ id: String, _ again: (MailMessage) -> String?) async throws -> Data {
        if let known = files.object(forKey: name as NSString) { return known as Data }
        let api = try gmail(account)
        let data: Data
        do { data = try await api.attachment(message: message, id: id) } catch let e as GoogleError where e.kind != .network && e.kind != .signInAgain {
            // 添付の番号は、取り寄せるたびに変わることがある。控えの番号が古ければ、読み直す。
            guard let key = full.first(where: { $0.key.account == account && $0.value.messages.contains { $0.id == message } })?.key,
                  let found = try await api.thread(key.id).messages.first(where: { $0.id == message }), let new = again(found), new != id else { throw e }
            data = try await api.attachment(message: message, id: new)
        }
        files.setObject(data as NSData, forKey: name as NSString, cost: data.count)
        return data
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
        focusWriting(key)
    }

    func startReply(_ kind: Outgoing.Kind = .reply, to key: ThreadKey? = nil) {
        guard let thread = (key ?? current).flatMap({ full[$0] }), let message = thread.latest else { return }
        let key = thread.id
        guard sending[key] == nil else { toast = Toast(text: "前の返信を送っています。少し待ってください"); return }
        composing.insert(key)
        if let now = outgoing[key] {
            if kind == .replyAll, now.kind == .reply { turnReply(key, .replyAll) }
            if (kind == .forward) != (now.kind == .forward) { toast = Toast(text: "書きかけがあるので、続きを開きました") }
        } else if kind != .forward, let draft = thread.live.last(where: \.isDraft) {
            // 前に保存した下書きがあれば、もう 1 つ作らずに、その続きを書く。消した後なら、新しく書く。
            composing.remove(key)
            resume(draft, in: thread) { [weak self] in
                self?.full[key]?.messages.removeAll { $0.id == draft.id }
                self?.startReply(kind, to: key)
            }
            return
        } else {
            outgoing[key] = Outgoing(kind, to: message, in: thread)
            sign(key)
            attachOriginals(message, key, files: kind == .forward)
        }
        focusWriting(key)
    }
    /// 返信と全員に返信を切り替える。書いた文は残す。
    func turnReply(_ key: ThreadKey, _ kind: Outgoing.Kind) {
        guard let thread = full[key], let message = thread.latest else { return }
        edit(key) { $0.turn(kind, to: message, in: thread) }
    }
    /// 「全員に返信」にすると増える相手の数。
    func others(_ key: ThreadKey) -> Int {
        guard let thread = full[key], let message = thread.latest else { return 0 }
        return Outgoing.others(message, in: thread)
    }
    private func focusWriting(_ key: ThreadKey) { writeFocus = Focus(key: key, count: writeFocus.count + 1) }

    /// 元のメールの本文の画像と、転送なら添付も付ける。終わるまで送れない。
    private func attachOriginals(_ message: MailMessage, _ key: ThreadKey, files: Bool) {
        let pictures = Outgoing.quotedImages(message)
        guard !pictures.isEmpty || files && !message.attachments.isEmpty else { return }
        attachJobs[key]?.task.cancel()
        attaching.insert(key)
        let id = UUID()
        let task = Task {
            defer { if attachJobs[key]?.id == id { attachJobs[key] = nil; attaching.remove(key) } }
            do {
                // 途中で破棄されたら、次に書くメールへ混ざらないよう、そろってから一度に付ける。
                var images: [String: DraftImage] = [:], added: [OutgoingFile] = []
                for image in pictures {
                    let data = try await picture(image, message, key.account)
                    images[image.contentID] = DraftImage(type: image.type, data: data)
                }
                for file in files ? message.attachments : [] {
                    let data = try await attachment(file, key.account)
                    added.append(OutgoingFile(name: file.name, type: file.type, data: data))
                }
                guard !Task.isCancelled, outgoing[key] != nil else { return }
                outgoing[key]?.quoteImages.merge(images) { $1 }
                outgoing[key]?.files += added
                if files { touch(key) }
            } catch { if !Task.isCancelled { fail("元のメールの添付を付けられませんでした", error) } }
        }
        attachJobs[key] = (id, task, message, files)
    }

    /// Gmail に保存してある下書きの続きを書く。
    func resume(_ message: MailMessage, in thread: MailThread, ifGone: (() -> Void)? = nil) {
        Task {
            do {
                guard let id = try await gmail(thread.account).draftID(message: message.id) else {
                    if let ifGone { return ifGone() }
                    throw GoogleError("下書きが見つかりませんでした。", kind: .notFound)
                }
                if let open = draftIDs.first(where: { $0.value == id })?.key {
                    if open.account.isEmpty { newKey = open; selectedID = nil } else { selectedID = open; composing.insert(open) }
                    return
                }
                var mail = Outgoing(resuming: message, in: thread)
                for file in message.attachments {
                    let data = try await attachment(file, thread.account)
                    mail.files.append(OutgoingFile(name: file.name, type: file.type, data: data))
                }
                let used = Set(mail.draft.styles.compactMap(\.image)), styles = mail.draft.styles
                var images: [String: DraftImage] = [:]
                for image in message.inlineImages where used.contains(image.contentID) {
                    images[image.contentID] = DraftImage(type: image.type, data: try await picture(image, message, thread.account))
                }
                for image in message.inlineImages where mail.quoteHTML.contains("cid:\(image.contentID)") {
                    mail.quoteImages[image.contentID] = DraftImage(type: image.type, data: try await picture(image, message, thread.account))
                }
                mail.draft.decorate(styles, images: images)
                guard outgoing[thread.id] == nil else { composing.insert(thread.id); return }
                outgoing[thread.id] = mail
                sign(thread.id)
                draftIDs[thread.id] = id
                draftPast[id, default: []].insert(message.id)
                composing.insert(thread.id)
                focusWriting(thread.id)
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
        // すぐに切り替える。待ってからでは、その間に送ると前のアカウントから出てしまう。
        turns[key, default: 0] += 1
        let (running, draft) = (saveTasks[key], draftIDs.removeValue(forKey: key))
        edit(key) { $0.account = email }
        sign(key)
        guard let draft else { return }
        Task {
            await running?.value
            try? await gmail(old).deleteDraft(draft)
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
            let turn = turns[key]
            do {
                let api = try gmail(mail.account)
                if !mail.isWorthSaving {
                    if let id = draftIDs.removeValue(forKey: key) { try await api.deleteDraft(id) }
                } else {
                    let mime = await mail.mime(senderName: sender(mail.account).name, final: false)
                    guard turn == turns[key] else { return }
                    let old = draftIDs[key], kept: (id: String, message: String?)
                    do { kept = try await api.storeDraft(mime, thread: mail.threadID, id: old) } catch let e as GoogleError where e.kind == .notFound && old != nil {
                        guard turn == turns[key] else { return }
                        kept = try await api.storeDraft(mime, thread: mail.threadID, id: nil)
                    }
                    let id = kept.id
                    if let message = kept.message { draftPast[id, default: []].insert(message) }
                    // 保存の途中で送り主が変わった。前のアカウントに残さない。
                    guard turn == turns[key] else { try? await api.deleteDraft(id); return }
                    draftIDs[key] = id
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
        let job = attachJobs[key]
        close(key)
        Task {
            await saveTasks[key]?.value
            guard let id = draftIDs.removeValue(forKey: key) else { return }
            do { try await gmail(mail.account).deleteDraft(id) } catch let e as GoogleError where e.kind == .notFound {} catch {
                fail("下書きが Gmail に残っています。「下書き」から削除してください", error)
            }
            refresh(quiet: true)
        }
        let undo = { [weak self] in
            guard let self else { return }
            self.lastUndo = nil
            // もう別の文を書き始めていたら、上書きしない。
            guard self.outgoing[key] == nil else { self.notice = Notice(title: "元に戻せませんでした", detail: "同じメールに、別の返信を書いています。"); return }
            self.bringBack(key, mail)
            if let job { self.attachOriginals(job.message, key, files: job.files) }
        }
        lastUndo = undo
        toast = Toast(text: "下書きを破棄しました", button: "元に戻す", action: undo)
    }
    func close(_ key: ThreadKey) {
        saveTimers[key]?.cancel()
        dirty.remove(key)
        attachJobs.removeValue(forKey: key)?.task.cancel()
        attaching.remove(key)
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
        guard let mail = outgoing[key], !attaching.contains(key) else { return }
        if let problem = mail.problem { notice = Notice(title: "まだ送れません", detail: problem); return }
        if mail.isBlank, mail.kind != .forward, !Ask.sure("本文が空です", "このまま送りますか？", button: "送信") { return }
        close(key)
        sending[key] = mail
        toast = nil
        outbox = Toast(text: "送信します…", button: "取り消す") { [weak self] in
            self?.outbox = nil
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
        // 続けて送った次のメールの「取り消す」は、消さずに残す。
        let mine = Toast(text: "送信しています…")
        if sendTimers.isEmpty { outbox = mine }
        defer { if outbox?.id == mine.id { outbox = nil } }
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
            refresh(quiet: true)
        } catch {
            sending[key] = nil
            unsent = true
            bringBack(key, mail)
            let unsure = (error as? GoogleError)?.kind == .network
            notice = Notice(title: "送信できませんでした", detail: error.localizedDescription + (unsure ? "\n送り直す前に、「送信済み」に入っていないか確かめてください。" : ""))
        }
    }

    /// 終了の前に、待っている送信と下書きの保存を済ませる。
    var hasUnfinished: Bool { !sending.isEmpty || !dirty.isEmpty }
    /// 済んだら true。残っているのにやめると、その文はなくなる。
    func finish() async -> Bool {
        unsent = false
        for (key, timer) in sendTimers { timer.cancel(); await deliver(key) }
        // もう送り始めているものは、終わるのを待つ。
        for _ in 0..<100 where !sending.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }
        for key in dirty { await saveDraft(key).value }
        return !hasUnfinished && !unsent
    }
    /// 終わろうとして、送れなかったものがある。
    private var unsent = false
    func leaveAnyway() -> Bool {
        // 送れなかったことに気づかないまま終わらせない。理由は、もう画面に出してある。
        if unsent, !hasUnfinished { showMain(); return false }
        return Ask.sure("保存できていないメールがあります", "このまま終わると、書いた文がなくなります。通信の状態を確かめてください。", button: "保存せずに終わる")
    }

    // MARK: Claude

    static var claudeApp: URL? { NSWorkspace.shared.urlForApplication(toOpen: URL(string: "claude://claude.ai/new")!) }

    /// 拡張機能が最後に動いた日時。
    static var extensionSeen: Date? {
        // 画面を描くたびに尋ねられるので、数秒は前の答えを使う。
        if Date().timeIntervalSince(seen.at) < 3 { return seen.value }
        seen = (Date(), readExtensionSeen())
        return seen.value
    }
    private static var seen: (at: Date, value: Date?) = (.distantPast, nil)
    private static func readExtensionSeen() -> Date? {
        let file = folderURL.appendingPathComponent("extension-seen").path
        return (try? FileManager.default.attributesOfItem(atPath: file))?[.modificationDate] as? Date
    }

    func handOff(_ key: ThreadKey, id: String? = nil) -> String { handoffs.issue(key, id: id) }

    func focusClaude() {
        guard let key = current else { return }
        claudeFocus = Focus(key: key, count: claudeFocus.count + 1)
    }

    /// さっきのチャットでも頼める内容。
    @Published private(set) var continuedAsk: (key: ThreadKey, request: ClaudeRequest, wish: String)?

    /// 既存のチャットに指示を入れて開くリンクはないので、コピーして Claude を前に出す。
    func askInSameChat() {
        guard let last = continuedAsk, let claude = Self.claudeApp, let id = handoffs.continued(last.key) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(last.request.prompt(handoffID: id, wish: last.wish, fill: fillsDraft), forType: .string)
        activity[last.key] = "コピーしました。さっきのチャットで ⌘V、Enter を押してください"
        NSWorkspace.shared.openApplication(at: claude, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Claude に頼む。自動連携なら送るところまでやり、そうでなければ、指示を入れた新しいチャットを開く。
    func ask(_ request: ClaudeRequest, wish: String = "", about key: ThreadKey? = nil) {
        guard let key = key ?? current, let thread = handedThread(key) else { return }
        guard Self.claudeApp != nil || SelfTest.isOn else {
            notice = Notice(title: "Claude Desktop が見つかりません", detail: "claude.com/download から Mac 版を入れて、ログインしてください。")
            return
        }
        askedText[key] = outgoing[key]?.draft.text ?? ""
        continuedAsk = nil
        let prompt: String
        if !canFill {
            let inline = request.inlinePrompt(thread: thread, draft: outgoing[key]?.draft.plain ?? "", wish: wish)
            prompt = inline.text
            activity[key] = inline.truncated
                ? "長いため、古い部分を省いて渡しました。Claude で Enter を押してください" : "Claude で Enter を押してください。答えはコピーして返信欄に貼れます"
        } else if linked {
            // 続きなら、さっきのチャットにそのまま送る。
            let old = handoffs.continued(key), id = old ?? handOff(key)
            return deliver(request.prompt(handoffID: id, wish: wish), token: id, for: key, sameChat: old != nil)
        } else {
            if handoffs.continued(key) != nil { continuedAsk = (key, request, wish) }
            prompt = request.prompt(handoffID: handOff(key), wish: wish, fill: false)
            activity[key] = "Claude で Enter を押してください"
        }
        openClaude(prompt)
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
        if outgoing[key] == nil, let thread = full[key], let message = thread.latest {
            outgoing[key] = Outgoing(.reply, to: message, in: thread)
            sign(key)
            attachOriginals(message, key, files: false)
        }
        composing.insert(key)
        focusWriting(key)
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
