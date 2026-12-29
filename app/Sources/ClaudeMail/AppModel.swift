import AppKit
import ClaudeMailCore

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
    @Published var notice: Notice?
    @Published var toast: Toast?
    @Published private(set) var loading = false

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
    private(set) var handoffs = Handoffs()
    private var server: BridgeServer?

    // アカウント
    @Published private(set) var vault = Vault()
    @Published private(set) var signingIn = false
    private var sessions: [String: GoogleSession] = [:]
    private var senderNames: [String: String] = [:]
    private var store: VaultStore = KeychainStore()
    private var endpoints = GoogleEndpoints()
    private var openLogin: (URL) -> Void = { NSWorkspace.shared.open($0) }
    private var listener: LoopbackListener?
    private var poll: Timer?
    private var generation = 0
    let calendar = CalendarModel()
    let updater = Updater()

    static let folderURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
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
        do { vault = try store.load() } catch { fail("Google のログイン情報を読めませんでした", error) }
        accountsChanged()
        updater.prepare = { [weak self] in await self?.finish() }
        updater.vault = { [weak self] in self?.vault ?? Vault() }
        poll = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh(quiet: true) }
        }
    }

    func stop() { server?.stop() }

    func fail(_ title: String, _ error: Error) {
        if error is CancellationError { return }
        notice = Notice(title: title, detail: (error as? BridgeError)?.message ?? error.localizedDescription)
    }

    // MARK: アカウント

    var accounts: [Account] { vault.accounts }
    var shownAccounts: [Account] {
        if case .label(let account, _, _) = folder { return accounts.filter { $0.email == account } }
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

    func addAccount() {
        guard let client = vault.client, !signingIn else { return }
        signingIn = true
        Task {
            defer { signingIn = false; listener = nil }
            do {
                let listener = try LoopbackListener()
                self.listener = listener
                let flow = OAuthSignIn(client: client, endpoints: endpoints, port: listener.port)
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
        lists[email] = nil
        labels[email] = nil
        errors[email] = nil
        full = full.filter { $0.key.account != email }
        if filter == email { filter = nil }
        if case .label(email, _, _) = folder { folder = .system("INBOX") }
        if selectedID?.account == email { selectedID = nil }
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

    private func gmail(_ email: String) throws -> GmailAPI {
        guard let session = sessions[email] else { throw GoogleError("このアカウントは外されています。") }
        return GmailAPI(session: session, account: email)
    }

    // MARK: 一覧

    var visibleThreads: [MailThread] {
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
        newKey = nil
        selectedID = nil
        reload()
    }
    func show(account: String?) {
        filter = account
        if case .label(let owner, _, _) = folder, account != nil, owner != account { folder = .system("INBOX") }
        selectedID = nil
        reload()
    }
    func search() {
        searched = query.trimmingCharacters(in: .whitespaces)
        selectedID = nil
        reload()
    }

    func reload() {
        lists = [:]
        refresh(quiet: false)
    }

    func refresh(quiet: Bool) {
        generation += 1
        let now = generation
        let (folder, searched) = (folder, searched)
        if !quiet { loading = true }
        Task {
            await withTaskGroup(of: Void.self) { group in
                for a in shownAccounts { group.addTask { await self.loadFirst(a.email, folder, searched, now, quiet) } }
            }
            if now == generation { loading = false }
        }
        for a in accounts {
            Task { if let new = try? await gmail(a.email).labels() { labels[a.email] = new } }
        }
        if screen == .calendar { calendar.reload() }
    }

    private func loadFirst(_ email: String, _ folder: Folder, _ query: String, _ now: Int, _ quiet: Bool) async {
        do {
            let old = lists[email]
            let known = Dictionary((old?.threads ?? []).map { ($0.threadID, $0) }) { $1 }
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
            if let key = selectedID, key.account == email, let new = page.threads.first(where: { $0.id == key }), full[key]?.historyID != new.historyID { load(key) }
        } catch {
            guard now == generation, !(error is CancellationError) else { return }
            errors[email] = error as? GoogleError ?? GoogleError(error.localizedDescription)
            if lists[email] == nil { lists[email] = List() }
        }
    }

    func loadMore() {
        guard !loading else { return }
        loading = true
        let (now, folder, searched) = (generation, folder, searched)
        Task {
            for a in shownAccounts {
                guard let next = lists[a.email]?.next else { continue }
                do {
                    let page = try await gmail(a.email).list(folder, query: searched, page: next)
                    guard now == generation else { return }
                    let ids = Set(lists[a.email]?.threads.map(\.threadID) ?? [])
                    lists[a.email]?.threads += page.threads.filter { !ids.contains($0.threadID) }
                    lists[a.email]?.next = page.next
                } catch { fail("続きを読み込めませんでした", error); break }
            }
            if now == generation { loading = false }
        }
    }

    // MARK: 開く・整理する

    func select(_ key: ThreadKey) {
        newKey = nil
        selectedID = key
        load(key)
    }

    private func load(_ key: ThreadKey) {
        Task {
            do {
                full[key] = try await gmail(key.account).thread(key.id)
                if selectedID == key, full[key]?.unread == true { change(key, remove: ["UNREAD"]) }
            } catch {
                if selectedID == key { fail("メールを開けませんでした", error) }
            }
        }
    }

    func change(_ key: ThreadKey, add: Set<String> = [], remove: Set<String> = []) {
        apply(key, add: add, remove: remove)
        Task {
            do {
                try await gmail(key.account).modify(key.id, add: add, remove: remove)
                refreshLabels(key.account)
            } catch { fail("変更できませんでした", error); refresh(quiet: true) }
        }
    }
    private func refreshLabels(_ email: String) {
        Task { if let new = try? await gmail(email).labels() { labels[email] = new } }
    }
    private func apply(_ key: ThreadKey, add: Set<String>, remove: Set<String>) {
        full[key]?.setLabels(add: add, remove: remove)
        if let i = lists[key.account]?.threads.firstIndex(where: { $0.id == key }) {
            lists[key.account]?.threads[i].setLabels(add: add, remove: remove)
        }
    }

    enum Move { case archive, trash, spam, inbox }

    func move(_ key: ThreadKey, _ move: Move) {
        let was = (full[key] ?? visibleThreads.first { $0.id == key })?.labels ?? []
        let words: String, add: Set<String>, remove: Set<String>
        switch move {
        case .archive: (words, add, remove) = ("アーカイブしました", [], ["INBOX"])
        case .trash: (words, add, remove) = ("ゴミ箱に入れました", ["TRASH"], ["INBOX"])
        case .spam: (words, add, remove) = ("迷惑メールにしました", ["SPAM"], ["INBOX"])
        case .inbox: (words, add, remove) = ("受信トレイに戻しました", ["INBOX"], ["TRASH", "SPAM"])
        }
        leave(key, add: add, remove: remove)
        Task {
            do {
                let api = try gmail(key.account)
                if move == .trash { try await api.trash(key.id) }
                else {
                    if was.contains("TRASH") { try await api.untrash(key.id) }
                    try await api.modify(key.id, add: add, remove: remove.subtracting(["TRASH"]))
                }
                refreshLabels(key.account)
                toast = Toast(text: words, button: "元に戻す") { [weak self] in self?.undo(key, was, move) }
            } catch { fail("変更できませんでした", error); refresh(quiet: true) }
        }
    }

    private func undo(_ key: ThreadKey, _ was: Set<String>, _ move: Move) {
        Task {
            do {
                let api = try gmail(key.account)
                if move == .trash { try await api.untrash(key.id) }
                if move == .inbox, was.contains("TRASH") { try await api.trash(key.id) }
                else {
                    let movable: Set<String> = ["INBOX", "SPAM"]
                    try await api.modify(key.id, add: was.intersection(movable), remove: movable.subtracting(was))
                }
                refresh(quiet: true)
            } catch { fail("元に戻せませんでした", error) }
        }
    }

    /// 今の場所からなくなるなら、一覧から外して次のメールを開く。
    private func leave(_ key: ThreadKey, add: Set<String>, remove: Set<String>) {
        let ids = visibleThreads.map(\.id)
        apply(key, add: add, remove: remove)
        let labels = add
        let gone = folder.labelID.map(remove.contains) ?? false || !labels.isDisjoint(with: ["TRASH", "SPAM"]) && !labels.contains(folder.labelID ?? "")
        guard gone else { return }
        lists[key.account]?.threads.removeAll { $0.id == key }
        guard selectedID == key else { return }
        selectedID = nil
        if let i = ids.firstIndex(of: key), let next = ids[safe: i + 1] ?? ids[safe: i - 1] { select(next) }
    }

    func download(_ file: MailAttachment, account: String) {
        Task {
            do {
                let data = try await gmail(account).attachment(message: file.messageID, id: file.attachmentID)
                let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
                var name = file.name.components(separatedBy: CharacterSet(charactersIn: "/:\\\0").union(.newlines)).joined(separator: "_")
                while name.hasPrefix(".") { name.removeFirst() }
                if name.isEmpty { name = "添付" }
                var url = folder.appendingPathComponent(name)
                let (base, ext) = (url.deletingPathExtension().lastPathComponent, url.pathExtension)
                var n = 2
                while FileManager.default.fileExists(atPath: url.path) {
                    url = folder.appendingPathComponent("\(base) \(n)" + (ext.isEmpty ? "" : ".\(ext)"))
                    n += 1
                }
                try data.write(to: url, options: .withoutOverwriting)
                // ブラウザーで落としたものと同じく、開く前に macOS の確認が入るようにする。
                var values = URLResourceValues()
                values.quarantineProperties = [kLSQuarantineAgentNameKey as String: "ClaudeMail", kLSQuarantineTypeKey as String: kLSQuarantineTypeEmailAttachment as String]
                try? url.setResourceValues(values)
                let shown = url
                toast = Toast(text: "「\(url.lastPathComponent)」をダウンロードしました", button: "Finder で見る") { NSWorkspace.shared.activateFileViewerSelecting([shown]) }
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
        screen = .mail
        if let open = outgoing.keys.first(where: { $0.account.isEmpty }) { newKey = open; return }
        let key = ThreadKey(account: "", id: UUID().uuidString)
        outgoing[key] = Outgoing(account: account)
        newKey = key
    }

    func startReply(_ kind: Outgoing.Kind = .reply) {
        guard let thread = selected, let message = thread.latest else { return }
        let key = thread.id
        guard sending[key] == nil else { toast = Toast(text: "前の返信を送っています。少し待ってください"); return }
        if outgoing[key] == nil { outgoing[key] = Outgoing(kind, to: message, in: thread) }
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
                    if open.account.isEmpty { newKey = open } else { selectedID = open; composing.insert(open) }
                    return
                }
                var mail = Outgoing(resuming: message, in: thread)
                for file in message.attachments {
                    let data = try await gmail(thread.account).attachment(message: file.messageID, id: file.attachmentID)
                    mail.files.append(OutgoingFile(name: file.name, type: file.type, data: data))
                }
                guard outgoing[thread.id] == nil else { composing.insert(thread.id); return }
                outgoing[thread.id] = mail
                draftIDs[thread.id] = id
                composing.insert(thread.id)
            } catch { fail("下書きを開けませんでした", error) }
        }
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
        }
    }

    /// 書き終えて 2 秒たったら、Gmail の下書きに保存する。添付が大きいときは間を空ける。
    private func touch(_ key: ThreadKey) {
        dirty.insert(key)
        saved[key] = nil
        saveTimers[key]?.cancel()
        let heavy = (outgoing[key]?.files ?? []).reduce(0) { $0 + $1.data.count } > 1_000_000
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
                    let mime = await mail.mime(senderName: name(mail.account), final: false)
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

    private func name(_ email: String) async -> String {
        if let name = senderNames[email] { return name }
        let name = try? await gmail(email).senderName()
        senderNames[email] = name
        return name ?? ""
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
        guard sendTimers.removeValue(forKey: key) != nil, let mail = sending[key] else { return }
        toast = Toast(text: "送信しています…")
        await saveTasks[key]?.value
        do {
            let api = try gmail(mail.account)
            let mime = await mail.mime(senderName: name(mail.account), final: true)
            var id = draftIDs[key]
            if let old = id {
                do { id = try await api.saveDraft(mime, thread: mail.threadID, id: old) }
                catch let e as GoogleError where e.kind == .notFound { id = nil }
            }
            if let id { try await api.sendDraft(id) } else { try await api.send(mime, thread: mail.threadID) }
            draftIDs[key] = nil
            sending[key] = nil
            toast = Toast(text: "送信しました")
            if selectedID == key { load(key) }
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

    func ask(_ request: ClaudeRequest) {
        guard screen == .mail, newKey == nil, let thread = selected else { return }
        guard Self.claudeApp != nil else {
            notice = Notice(title: "Claude Desktop が見つかりません", detail: "claude.com/download から Mac 版を入れて、ログインしてください。")
            return
        }
        let prompt: String
        if alwaysInline || Self.extensionSeen == nil {
            let inline = request.inlinePrompt(thread: thread, draft: outgoing[thread.id]?.draft.text ?? "")
            prompt = inline.text
            activity[thread.id] = inline.truncated
                ? "長いため、古い部分を省いて Claude に渡しました" : "本文を入れて Claude を開きました（拡張機能は使っていません）"
        } else {
            prompt = request.prompt(handoffID: handOff(thread.id))
            activity[thread.id] = "Claude を開きました。Enter を押すと始まります"
        }
        NSWorkspace.shared.open(ClaudeRequest.link(prompt: prompt))
    }

    func acceptPending(_ key: ThreadKey) {
        guard let body = pending.removeValue(forKey: key) else { return }
        insert(body, into: key)
    }

    fileprivate func insert(_ body: String, into key: ThreadKey) {
        prepare(key)
        edit(key) { $0.draft.insertFromClaude(body) }
        activity[key] = "Claude が下書きを入れました"
    }
    fileprivate func prepare(_ key: ThreadKey) {
        if outgoing[key] == nil, let thread = full[key], let message = thread.latest { outgoing[key] = Outgoing(.reply, to: message, in: thread) }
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
            model.activity[thread.id] = "Claude がこのメールを読みました"
            return ReadMailResult(thread: thread, knowledge: model.knowledge(), draft: model.outgoing[thread.id]?.draft.text ?? "")
        }
    }

    func writeReplyDraft(handoffID: String, body: String) throws -> WriteStatus {
        try MainActor.assumeIsolated {
            let key = try find(handoffID).id
            guard model.sending[key] == nil else { throw BridgeError("この返信は、今送信しているところです。") }
            if model.outgoing[key]?.draft.hasHumanText == true {
                model.pending[key] = body
                model.composing.insert(key)
                return .waiting
            }
            model.insert(body, into: key)
            return .inserted
        }
    }

    @MainActor private func find(_ handoffID: String) throws -> MailThread {
        guard let key = model.handoffs.thread(for: handoffID), let thread = model.full[key] else { throw BridgeError.unknownHandoff }
        return thread
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
