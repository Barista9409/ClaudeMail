import Foundation

/// 前に同期した所（historyId）から後の、メールボックスの変化。
public struct MailChanges: Equatable {
    public enum Step: Equatable {
        case arrived(thread: String, message: String)
        case deleted(thread: String, message: String)
        case labels(thread: String, message: String, add: Set<String>, remove: Set<String>)
    }
    public var steps: [(version: String, step: Step)] = []
    /// 次に続きを尋ねる所。
    public var latest: String
    public static func == (a: Self, b: Self) -> Bool { a.latest == b.latest && a.steps.map(\.step) == b.steps.map(\.step) }

    /// 変化のあったやり取り。
    public var threads: Set<String> {
        Set(steps.map { step in
            switch step.step { case .arrived(let id, _), .deleted(let id, _), .labels(let id, _, _, _): id }
        })
    }
    /// 数が変わったかもしれないラベル。
    public var labels: Set<String> {
        steps.reduce(into: []) { if case .labels(_, _, let add, let remove) = $1.step { $0.formUnion(add.union(remove)) } }
    }
}

/// 1 アカウント分の、Mac に置いておくメールの控え。Gmail とは変わった分だけをやり取りする。
public struct MailStore: Codable {
    /// あるフォルダーの一覧のうち、読んである分。
    struct Shelf: Codable {
        var ids: Set<String>
        /// まだ古い側に続きがある。
        var more: Bool
        /// 作り直しが要る。
        var stale = false
        /// 続きの取り寄せ方。アプリを終えると使えなくなるので、保存しない。
        var token: String?
        private enum CodingKeys: String, CodingKey { case ids, more, stale }
    }
    public private(set) var threads: [String: MailThread] = [:]
    private var shelves: [Folder: Shelf] = [:]
    public var history: String?
    public var labels: [MailLabel] = []

    public init() {}

    public func list(_ folder: Folder) -> (threads: [MailThread], more: Bool)? {
        guard let shelf = shelves[folder] else { return nil }
        return (shelf.ids.compactMap { threads[$0] }.sorted { ($0.date, $0.threadID) > ($1.date, $1.threadID) }, shelf.more)
    }
    /// 一覧に出しているのに、Gmail の一覧にはないもの。新しい順。
    public func strays(_ folder: Folder, listed: Set<String>) -> [String] { (list(folder)?.threads ?? []).map(\.threadID).filter { !listed.contains($0) } }
    public func needsList(_ folder: Folder) -> Bool { shelves[folder].map(\.stale) ?? true }
    public func token(_ folder: Folder) -> String? { shelves[folder]?.token }

    private func floor(_ shelf: Shelf) -> Date? { shelf.ids.compactMap { threads[$0]?.date }.min() }

    /// Gmail から読んだ一覧の先頭を入れる。続きまで読んであれば、古い側は残す。
    /// 控えが当てにならないときは、残さない。間に届いた分が、抜けたまま気づかれなくなるため。
    public mutating func setTop(_ folder: Folder, _ page: GmailAPI.Page) {
        let old = shelves[folder]
        for t in page.threads { threads[t.threadID] = t }
        var new = Shelf(ids: Set(page.threads.map(\.threadID)), more: page.next != nil, token: page.next)
        if let old, !old.stale, new.more, let floor = floor(new), old.ids.count > new.ids.count {
            let rest = old.ids.subtracting(new.ids).filter { id in threads[id].map { $0.date < floor && folder.holds($0) } ?? false }
            if !rest.isEmpty { new = Shelf(ids: new.ids.union(rest), more: old.more, token: old.token) }
        }
        shelves[folder] = new
    }
    /// 続きを足す。増えた数を返す。`resumable` でなければ、次の取り寄せ方は覚えない。
    @discardableResult
    public mutating func append(_ folder: Folder, _ page: GmailAPI.Page, resumable: Bool = true) -> Int {
        guard var shelf = shelves[folder] else { return 0 }
        let before = shelf.ids.count
        for t in page.threads { threads[t.threadID] = t; shelf.ids.insert(t.threadID) }
        (shelf.more, shelf.token) = (page.next != nil, resumable ? page.next : nil)
        shelves[folder] = shelf
        return shelf.ids.count - before
    }

    /// 1 件を入れ替え、入るべき一覧に入れ、外れた一覧から出す。
    public mutating func put(_ thread: MailThread) {
        threads[thread.threadID] = thread
        for (folder, shelf) in shelves {
            let inside = shelf.ids.contains(thread.threadID)
            if folder.holds(thread) {
                // 読んである範囲より古いものは、続きを読んだときに出る。
                if !inside, !shelf.more || floor(shelf).map({ thread.date >= $0 }) ?? true { shelves[folder]?.ids.insert(thread.threadID) }
            } else if inside { shelves[folder]?.ids.remove(thread.threadID) }
        }
    }
    public mutating func drop(_ id: String) {
        threads[id] = nil
        for folder in shelves.keys { shelves[folder]?.ids.remove(id) }
    }
    public mutating func setLabels(_ id: String, add: Set<String>, remove: Set<String>) {
        guard var thread = threads[id] else { return }
        thread.setLabels(add: add, remove: remove)
        put(thread)
    }

    /// メール 1 通ずつ、既読にする・未読に戻す。
    public mutating func setUnread(_ messages: Set<String>, _ unread: Bool) {
        for thread in threads.values { if let new = thread.withUnread(messages, unread) { put(new) } }
    }

    /// 変化を当てはめる。中身を読む必要があるやり取りの番号を返す。
    public mutating func apply(_ changes: MailChanges) -> [String] {
        var wanted: [String] = []
        func want(_ id: String) { if !wanted.contains(id) { wanted.append(id) } }
        for (version, step) in changes.steps {
            switch step {
            case .arrived(let id, let message):
                if threads[id]?.messages.contains(where: { $0.id == message }) != true { want(id) }
            case .deleted(let id, let message):
                guard var thread = threads[id] else { continue }
                thread.messages.removeAll { $0.id == message }
                thread.historyID = version
                if thread.messages.isEmpty { drop(id) } else { put(thread) }
            case .labels(let id, let message, let add, let remove):
                guard var thread = threads[id], let i = thread.messages.firstIndex(where: { $0.id == message }) else {
                    // 持っていないメールは、どこかの一覧に加わるときだけ読む。
                    if threads[id] != nil || !add.isDisjoint(with: shelves.keys.compactMap(\.labelID)) { want(id) }
                    continue
                }
                thread.messages[i].labels = thread.messages[i].labels.union(add).subtracting(remove)
                thread.historyID = version
                put(thread)
            }
        }
        return wanted
    }

    /// 控えが当てにならないとき。画面には出したまま、次に Gmail から読み直す。
    public mutating func distrust(_ ids: [String]? = nil) {
        for id in ids ?? Array(threads.keys) { threads[id]?.historyID = "" }
        for folder in shelves.keys { shelves[folder]?.stale = true }
    }
    public mutating func forget(_ folder: Folder) { shelves[folder] = nil }

    /// 保存する分。長くたまった一覧は、新しい側だけにする。
    public var trimmed: MailStore {
        var new = self
        for (folder, shelf) in shelves where shelf.ids.count > 200 {
            new.shelves[folder]?.ids = Set((list(folder)?.threads ?? []).prefix(200).map(\.threadID))
            new.shelves[folder]?.more = true
        }
        let used = new.shelves.values.reduce(into: Set<String>()) { $0.formUnion($1.ids) }
        new.threads = threads.filter { used.contains($0.key) }
        return new
    }
}

extension Folder {
    /// Gmail の一覧と同じ決まりで、このフォルダーに出すやり取りか。1 通でも当たれば出す。
    public func holds(_ thread: MailThread) -> Bool {
        let bins: Set = ["TRASH", "SPAM"]
        if case .system(let id) = self, bins.contains(id) { return thread.messages.contains { $0.labels.contains(id) } }
        let live = thread.messages.filter { $0.labels.isDisjoint(with: bins) }
        switch self {
        case .all: return !live.isEmpty
        case .archive: return !live.contains { $0.labels.contains("INBOX") } && live.contains { $0.labels.isDisjoint(with: ["SENT", "DRAFT"]) }
        case .system(let id), .label(_, let id, _): return live.contains { $0.labels.contains(id) }
        }
    }
}

/// カレンダーの控え。
public struct CalendarStore: Codable {
    public struct Slot: Codable {
        public var from: Date, to: Date
        /// 最後に Google と合っていると確かめた時刻。
        public var checked: Date
        public var events: [CalendarEvent]
        public init(from: Date, to: Date, checked: Date, events: [CalendarEvent]) { (self.from, self.to, self.checked, self.events) = (from, to, checked, events) }
        public func covers(_ from: Date, _ to: Date) -> Bool { self.from <= from && to <= self.to }
    }
    public var calendars: [CalendarInfo] = []
    public var slots: [String: Slot] = [:]
    public init() {}
}

/// 控えをしまう場所。アカウントごとのフォルダーに、一覧と、開いたメールの本文を置く。
public struct MailCache: Sendable {
    let folder: URL
    /// 形を変えたら上げる。古い控えは読まずに作り直す。
    private static let version = 1
    public init(_ folder: URL) { self.folder = folder }

    private struct Box<T: Codable>: Codable { var version: Int; var value: T }

    private func place(_ account: String) -> URL { folder.appendingPathComponent(Data(account.lowercased().utf8).base64URL, isDirectory: true) }
    private func bodies(_ account: String) -> URL { place(account).appendingPathComponent("bodies", isDirectory: true) }

    private func read<T: Codable>(_ type: T.Type, _ file: URL) -> T? {
        guard let data = try? Data(contentsOf: file), let box = try? JSONDecoder().decode(Box<T>.self, from: data), box.version == Self.version else { return nil }
        return box.value
    }
    private func write<T: Codable>(_ value: T, _ file: URL) {
        guard let data = try? JSONEncoder().encode(Box(version: Self.version, value: value)) else { return }
        let dir = file.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        #if os(macOS)
        // いつでも Google から読み直せるので、バックアップには入れない。
        var root = folder, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? root.setResourceValues(values)
        #endif
        guard (try? data.write(to: file, options: .atomic)) != nil else { return }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    public func mail(_ account: String) -> MailStore? { read(MailStore.self, place(account).appendingPathComponent("mail.json")) }
    public func save(_ store: MailStore, _ account: String) { write(store.trimmed, place(account).appendingPathComponent("mail.json")) }
    public func calendar(_ account: String) -> CalendarStore? { read(CalendarStore.self, place(account).appendingPathComponent("calendar.json")) }
    public func save(_ store: CalendarStore, _ account: String) { write(store, place(account).appendingPathComponent("calendar.json")) }

    public func body(_ key: ThreadKey) -> MailThread? { read(MailThread.self, bodies(key.account).appendingPathComponent(key.id + ".json")) }
    public func save(body thread: MailThread) { write(thread, bodies(thread.account).appendingPathComponent(thread.threadID + ".json")) }
    /// 本文は、最近しまった分だけ残す。
    public func tidy(_ account: String, keep: Int = 500) {
        let files = (try? FileManager.default.contentsOfDirectory(at: bodies(account), includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        guard files.count > keep else { return }
        let dated = files.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) }
        for (file, _) in dated.sorted(by: { $0.1 > $1.1 }).dropFirst(keep) { try? FileManager.default.removeItem(at: file) }
    }
    public func remove(_ account: String) { try? FileManager.default.removeItem(at: place(account)) }
}

extension MailThread {
    /// `messages` の未読の印を変えたもの。変わらなければ nil。
    public func withUnread(_ ids: Set<String>, _ unread: Bool) -> MailThread? {
        var new = self
        for i in messages.indices where ids.contains(messages[i].id) { if unread { new.messages[i].labels.insert("UNREAD") } else { new.messages[i].labels.remove("UNREAD") } }
        return new == self ? nil : new
    }

    /// 前に読んだ本文が、いまの一覧と同じメールでできているなら、印だけ新しくして返す。
    public func refreshed(by summary: MailThread) -> MailThread? {
        guard messages.map(\.id) == summary.messages.map(\.id) else { return nil }
        var new = self
        for i in messages.indices { new.messages[i].labels = summary.messages[i].labels }
        new.historyID = summary.historyID
        return new
    }
}
