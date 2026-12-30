import Foundation

/// やり取りした相手。宛先の候補に使う。この Mac の中だけに置く。
public struct ContactBook: Codable, Equatable {
    public struct Entry: Codable, Equatable {
        public var name: String
        public var email: String
        /// こちらから送った回数。
        public var sent: Int
        public var last: Date
        public var accounts: Set<String>
    }
    private var entries: [String: Entry] = [:]
    /// 読み終えた送信済みメール。次からは新しいものだけを読む。
    public private(set) var scanned: Set<String> = []

    public init() {}

    public mutating func add(_ address: MailAddress, date: Date, sent: Bool, account: String) {
        guard address.isValid, address.email.lowercased() != account.lowercased() else { return }
        let key = address.email.lowercased()
        var e = entries[key] ?? Entry(name: "", email: address.email, sent: 0, last: .distantPast, accounts: [])
        if !address.name.isEmpty, e.name.isEmpty || date >= e.last { e.name = address.name }
        if sent { e.sent += 1 }
        e.last = max(e.last, date)
        e.accounts.insert(account)
        entries[key] = e
    }
    /// 送信済みメール 1 通の宛先を覚える。
    public mutating func addSent(id: String, recipients: String, date: Date, account: String) {
        guard scanned.insert("\(account)/\(id)").inserted else { return }
        for a in MailAddress.parse(recipients) { add(a, date: date, sent: true, account: account) }
    }
    public mutating func remove(account: String) {
        scanned = scanned.filter { !$0.hasPrefix(account + "/") }
        for (key, var e) in entries where e.accounts.remove(account) != nil { entries[key] = e.accounts.isEmpty ? nil : e }
    }

    /// こちらから送ったことのある相手か。
    public func hasWritten(_ email: String) -> Bool { (entries[email.lowercased()]?.sent ?? 0) > 0 }

    private static let robots = ["noreply", "no-reply", "no_reply", "donotreply", "do-not-reply", "mailer-daemon"]

    public struct Suggestion: Identifiable, Equatable {
        public var id: String { completion }
        public var address: MailAddress
        /// 選んだ後の、宛先欄の中身。
        public var completion: String
    }
    /// 打ちかけの宛先欄に合う候補。
    public func suggest(_ field: String, limit: Int = 6) -> [Suggestion] {
        let cut = field.lastIndex(where: { ",;、".contains($0) }).map { field.index(after: $0) } ?? field.startIndex
        let word = Self.fold(field[cut...].trimmingCharacters(in: .whitespaces))
        guard !word.isEmpty else { return [] }
        // 1 つ打ち終えた宛先は、似た別の人に替えない。
        let whole = MailAddress(email: word).isValid
        let head = field[..<cut].trimmingCharacters(in: .whitespaces)
        let used = Set(MailAddress.parse(String(field[..<cut])).map { $0.email.lowercased() })
        let hits = entries.compactMap { key, e -> (Entry, Int)? in
            guard !used.contains(key), e.sent > 0 || !Self.robots.contains(where: key.contains) else { return nil }
            let (name, mail) = (Self.fold(e.name), Self.fold(e.email))
            if whole { return mail == word ? (e, 1) : nil }
            if name.hasPrefix(word) || mail.hasPrefix(word) || name.split(separator: " ").contains(where: { $0.hasPrefix(word) }) { return (e, 1) }
            return name.contains(word) || mail.contains(word) ? (e, 0) : nil
        }
        return hits.sorted { ($0.1, min($0.0.sent, 20), $0.0.last) > ($1.1, min($1.0.sent, 20), $1.0.last) }.prefix(limit).map { e, _ in
            let a = MailAddress(name: e.name, email: e.email)
            return Suggestion(address: a, completion: (head.isEmpty ? "" : head + " ") + a.full + ", ")
        }
    }
    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive], locale: nil).replacingOccurrences(of: "\u{3000}", with: " ")
    }
}
