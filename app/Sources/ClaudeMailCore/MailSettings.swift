import Foundation

/// Gmail の自動の振り分け。Gmail 側で動くので、Mac を閉じていても効く。
public struct MailFilter: Identifiable, Equatable, Codable {
    public struct Criteria: Equatable, Codable {
        public var from: String?; public var to: String?; public var subject: String?; public var query: String?; public var negatedQuery: String?
        public var hasAttachment: Bool?; public var size: Int?; public var sizeComparison: String?
        public init(from: String? = nil, to: String? = nil, subject: String? = nil, query: String? = nil) {
            self.from = from; self.to = to; self.subject = subject; self.query = query
        }
    }
    public struct Action: Equatable, Codable {
        public var addLabelIds: [String]?; public var removeLabelIds: [String]?; public var forward: String?
        public init(add: [String] = [], remove: [String] = []) { addLabelIds = add; removeLabelIds = remove }
    }
    public var id: String
    public var criteria: Criteria?
    public var action: Action?
    public init(id: String = "", criteria: Criteria, action: Action) { self.id = id; self.criteria = criteria; self.action = action }

    public var condition: String {
        let c = criteria
        var parts = [("差出人", c?.from), ("宛先", c?.to), ("件名", c?.subject), ("含む語", c?.query), ("含まない語", c?.negatedQuery)]
            .compactMap { name, v in v.flatMap { $0.isEmpty ? nil : "\(name)：\($0)" } }
        if c?.hasAttachment == true { parts.append("添付あり") }
        if let size = c?.size { parts.append("大きさ：\(size) バイト\(c?.sizeComparison == "smaller" ? "より小さい" : "より大きい")") }
        return parts.isEmpty ? "すべてのメール" : parts.joined(separator: "、")
    }
    public func effect(_ labels: [MailLabel]) -> String {
        let add = action?.addLabelIds ?? [], remove = action?.removeLabelIds ?? []
        var parts: [String] = []
        for id in add {
            let fixed = ["STARRED": "スターを付ける", "TRASH": "ゴミ箱に入れる", "IMPORTANT": "重要にする", "SPAM": "迷惑メールにする"][id]
            parts.append(fixed ?? "ラベル「\(labels.first { $0.id == id }?.name ?? Folder.system(id).name)」を付ける")
        }
        for id in remove {
            parts.append(["INBOX": "受信トレイに入れない", "UNREAD": "既読にする", "SPAM": "迷惑メールにしない", "IMPORTANT": "重要にしない"][id] ?? "「\(id)」を外す")
        }
        if let to = action?.forward { parts.append("\(to) に転送") }
        return parts.joined(separator: "、")
    }
}

/// 不在のときの自動返信。
public struct AutoReply: Equatable {
    public var on = false
    public var subject = ""
    public var body = ""
    public var start: Date?
    /// 終わる時刻。画面では、その前日までと見せる。
    public var end: Date?
    public var contactsOnly = false
    /// 画面では変えられない設定。保存のときに、そのまま返す。
    var domainOnly = false
    public init() {}
}

extension GmailAPI {
    public struct Sender: Equatable {
        public var name: String
        public var signature: String
        public init(name: String, signature: String) { self.name = name; self.signature = signature }
    }

    public func sender() async throws -> Sender {
        struct Reply: Decodable {
            struct Item: Decodable { var displayName: String?; var signature: String?; var isPrimary: Bool? }
            var sendAs: [Item]?
        }
        let me = try await session.json(Reply.self, url("settings/sendAs")).sendAs?.first { $0.isPrimary == true }
        return Sender(name: me?.displayName ?? "", signature: me?.signature ?? "")
    }

    // MARK: ラベルを作る・直す

    /// 作ったラベルの番号を返す。
    @discardableResult
    public func createLabel(_ name: String) async throws -> String {
        struct Reply: Decodable { var id: String }
        let data = try await session.request("POST", url("labels"), body: try JSONSerialization.data(withJSONObject: ["name": name, "labelListVisibility": "labelShow", "messageListVisibility": "show"]), retry: false)
        guard let made = try? JSONDecoder().decode(Reply.self, from: data) else { throw GoogleError("ラベルを作れませんでした。") }
        return made.id
    }
    public func renameLabel(_ id: String, to name: String) async throws {
        try await session.request("PATCH", url("labels/\(Form.escape(id))"), body: try JSONSerialization.data(withJSONObject: ["name": name]))
    }

    // MARK: 振り分けと自動返信

    public func filters() async throws -> [MailFilter] {
        struct Reply: Decodable { var filter: [MailFilter]? }
        return try await session.json(Reply.self, url("settings/filters")).filter ?? []
    }
    public func createFilter(_ f: MailFilter) async throws {
        struct Body: Encodable { var criteria: MailFilter.Criteria?; var action: MailFilter.Action? }
        try await session.request("POST", url("settings/filters"), body: try JSONEncoder().encode(Body(criteria: f.criteria, action: f.action)), retry: false)
    }
    public func deleteFilter(_ id: String) async throws { try await session.request("DELETE", url("settings/filters/\(Form.escape(id))")) }

    public func autoReply() async throws -> AutoReply {
        struct Reply: Decodable {
            var enableAutoReply: Bool?; var responseSubject: String?; var responseBodyPlainText: String?; var responseBodyHtml: String?
            var restrictToContacts: Bool?; var restrictToDomain: Bool?; var startTime: String?; var endTime: String?
        }
        let r = try await session.json(Reply.self, url("settings/vacation"))
        var a = AutoReply()
        a.on = r.enableAutoReply ?? false
        a.subject = r.responseSubject ?? ""
        a.body = r.responseBodyPlainText.flatMap { $0.isEmpty ? nil : $0 } ?? r.responseBodyHtml.map(HTMLText.plain) ?? ""
        a.contactsOnly = r.restrictToContacts ?? false
        a.domainOnly = r.restrictToDomain ?? false
        let date = { (ms: String?) in ms.flatMap(Double.init).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0 / 1000) : nil } }
        a.start = date(r.startTime)
        a.end = date(r.endTime)
        return a
    }
    public func setAutoReply(_ a: AutoReply) async throws {
        var body: [String: Any] = ["enableAutoReply": a.on, "responseSubject": a.subject, "responseBodyPlainText": a.body,
                                   "restrictToContacts": a.contactsOnly, "restrictToDomain": a.domainOnly]
        if let d = a.start { body["startTime"] = String(Int64(d.timeIntervalSince1970 * 1000)) }
        if let d = a.end { body["endTime"] = String(Int64(d.timeIntervalSince1970 * 1000)) }
        try await session.request("PUT", url("settings/vacation"), body: try JSONSerialization.data(withJSONObject: body))
    }

    // MARK: 新着と相手

    /// 受信トレイの未読のうち、`known` と版が違うもの。
    public func unread(known: [String: String]) async throws -> (now: [String: String], new: [MailThread]) {
        struct Reply: Decodable { struct Item: Decodable { var id: String; var historyId: String? }; var threads: [Item]? }
        let items = try await session.json(Reply.self, url("threads", [("maxResults", "20"), ("labelIds", "INBOX"), ("labelIds", "UNREAD")])).threads ?? []
        let changed = items.filter { known[$0.id] != ($0.historyId ?? "") }
        let new = try await inOrder(changed) { item -> MailThread? in
            do { return try await summary(item.id) } catch let e as GoogleError where e.kind == .notFound { return nil }
        }
        return (Dictionary(items.map { ($0.id, $0.historyId ?? "") }) { $1 }, new.compactMap { $0 })
    }

    /// 送信済みのうち、まだ読んでいないものの宛先。
    public func sentRecipients(skipping known: Set<String>) async throws -> [(id: String, to: String, date: Date)] {
        struct Reply: Decodable { struct Item: Decodable { var id: String }; var messages: [Item]? }
        let ids = try await session.json(Reply.self, url("messages", [("maxResults", "100"), ("labelIds", "SENT")])).messages?.map(\.id) ?? []
        var found: [(id: String, to: String, date: Date)] = []
        // 利用上限（1 分あたり）を一覧の読み込みと取り合わないよう、少しずつ読む。
        for id in ids where !known.contains("\(account)/\(id)") {
            let headers = ["To", "Cc", "Bcc"].map { ("metadataHeaders", $0) }
            guard let m = try? await session.json(ThreadDTO.Message.self, url("messages/\(id)", [("format", "metadata")] + headers)).mail else { continue }
            found.append((id, [m.to, m.cc, m.bcc].filter { !$0.isEmpty }.joined(separator: ", "), m.date))
        }
        return found
    }
}
