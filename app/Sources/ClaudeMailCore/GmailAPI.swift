import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct GmailAPI: Sendable {
    public let session: GoogleSession
    public let account: String

    public init(session: GoogleSession, account: String) { self.session = session; self.account = account }

    func url(_ path: String, _ query: [(String, String)] = [], upload: Bool = false) -> URL {
        Self.url(session.endpoints, path, query, upload: upload)
    }
    private static func url(_ e: GoogleEndpoints, _ path: String, _ query: [(String, String)] = [], upload: Bool = false) -> URL {
        Form.url(URL(string: e.gmail.absoluteString + (upload ? "/upload" : "") + "/gmail/v1/users/me/" + path)!, query)
    }

    public static func address(of session: GoogleSession) async throws -> String {
        struct Profile: Decodable { var emailAddress: String }
        return try await session.json(Profile.self, url(session.endpoints, "profile")).emailAddress
    }

    // MARK: ラベル

    private struct LabelDTO: Decodable {
        var id: String; var name: String; var type: String?; var threadsUnread: Int?; var threadsTotal: Int?; var labelListVisibility: String?
        var label: MailLabel { MailLabel(id: id, name: name, isUser: type == "user", unread: threadsUnread ?? 0, total: threadsTotal ?? 0) }
    }

    /// `old` を渡すと、数が変わったかもしれない `changed` だけを数え直す。
    public func labels(_ old: [MailLabel] = [], changed: Set<String> = []) async throws -> [MailLabel] {
        struct Reply: Decodable { var labels: [LabelDTO]? }
        let all = try await session.json(Reply.self, url("labels")).labels ?? []
        let wanted = all.filter { $0.type == "user" || Self.counted.contains($0.id) }
        let real = try await inOrder(wanted) { (item: LabelDTO) -> MailLabel in
            if var same = old.first(where: { $0.id == item.id }), !changed.contains(item.id) { same.name = item.name; return same }
            return try await session.json(LabelDTO.self, url("labels/\(item.id)")).label
        }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        // アーカイブとすべてのメールにはラベルがないので、未読のメールを並べて数える。
        let rest = try await inOrder([Folder.archive, .all]) { (folder: Folder) -> MailLabel in
            if let same = old.first(where: { $0.id == folder.countID }), !changed.contains("UNREAD") { return same }
            let (found, next) = try await unread(folder, page: nil)
            return MailLabel(id: folder.countID, name: folder.name, isUser: false, unread: Set(found.map(\.thread)).count, total: 0, over: next != nil)
        }
        return real + rest
    }

    private static let counted = Set(Folder.main.compactMap(\.labelID) + Folder.categories.compactMap(\.labelID))

    /// 未読のメールの番号を、500 通ずつ。
    public func unread(_ folder: Folder, page: String?) async throws -> (found: [(id: String, thread: String)], next: String?) {
        try await messages(folder, labels: ["UNREAD"], page: page)
    }
    /// その場所にあるメールの番号を、500 通ずつ。`labels` を渡すと、それも付いたものだけ。
    public func messages(_ folder: Folder, labels: [String] = [], page: String?) async throws -> (found: [(id: String, thread: String)], next: String?) {
        struct Reply: Decodable {
            struct Item: Decodable { var id: String; var threadId: String }
            var messages: [Item]?
            var nextPageToken: String?
        }
        var q = [("maxResults", "500")] + labels.map { ("labelIds", $0) } + Self.place(folder, query: "")
        if let page { q.append(("pageToken", page)) }
        let reply = try await session.json(Reply.self, url("messages", q))
        return ((reply.messages ?? []).map { ($0.id, $0.threadId) }, reply.nextPageToken)
    }

    /// 既読にする・未読に戻す。
    public func setUnread(_ messages: [String], _ unread: Bool) async throws {
        for start in stride(from: 0, to: messages.count, by: 1000) {
            let body = ["ids": Array(messages[start..<min(start + 1000, messages.count)]), unread ? "addLabelIds" : "removeLabelIds": ["UNREAD"]]
            _ = try await session.request("POST", url("messages/batchModify"), body: try JSONSerialization.data(withJSONObject: body))
        }
    }

    /// Gmail に「この場所の中」と伝える書き方。
    private static func place(_ folder: Folder, query: String) -> [(String, String)] {
        var q: [(String, String)] = []
        if let id = folder.labelID { q.append(("labelIds", id)) }
        if ["SPAM", "TRASH"].contains(folder.labelID) { q.append(("includeSpamTrash", "true")) }
        let search = [folder == .archive ? "-in:inbox -in:sent -in:drafts -in:chats" : "", query].filter { !$0.isEmpty }.joined(separator: " ")
        if !search.isEmpty { q.append(("q", search)) }
        return q
    }

    // MARK: 同期

    /// いまのメールボックスの版。ここから先の変化を `changes` で受け取る。
    public func version() async throws -> String {
        struct Reply: Decodable { var historyId: String }
        return try await session.json(Reply.self, url("profile")).historyId
    }

    /// `start` より後の変化。古すぎると `.notFound` になるので、読み直す。
    public func changes(since start: String) async throws -> MailChanges {
        struct Message: Decodable { var id: String; var threadId: String }
        struct One: Decodable { var message: Message }
        struct Labels: Decodable { var message: Message; var labelIds: [String]? }
        struct Record: Decodable { var id: String; var messagesAdded: [One]?; var messagesDeleted: [One]?; var labelsAdded: [Labels]?; var labelsRemoved: [Labels]? }
        struct Reply: Decodable { var history: [Record]?; var historyId: String?; var nextPageToken: String? }
        var found = MailChanges(latest: start), page: String?
        repeat {
            let reply = try await session.json(Reply.self, url("history", [("startHistoryId", start), ("maxResults", "500")] + (page.map { [("pageToken", $0)] } ?? [])))
            for r in reply.history ?? [] {
                found.steps += (r.messagesAdded ?? []).map { (r.id, .arrived(thread: $0.message.threadId, message: $0.message.id)) }
                found.steps += (r.labelsAdded ?? []).map { (r.id, .labels(thread: $0.message.threadId, message: $0.message.id, add: Set($0.labelIds ?? []), remove: [])) }
                found.steps += (r.labelsRemoved ?? []).map { (r.id, .labels(thread: $0.message.threadId, message: $0.message.id, add: [], remove: Set($0.labelIds ?? []))) }
                found.steps += (r.messagesDeleted ?? []).map { (r.id, .deleted(thread: $0.message.threadId, message: $0.message.id)) }
            }
            if let latest = reply.historyId { found.latest = latest }
            page = reply.nextPageToken
        } while page != nil
        return found
    }

    // MARK: 一覧と本文

    public struct Page {
        public var threads: [MailThread]
        public var next: String?
        public init(threads: [MailThread], next: String?) { (self.threads, self.next) = (threads, next) }
    }

    /// 前に読んだものと同じ版（historyId）なら、読み直さない。
    public func list(_ folder: Folder, query: String, page: String?, known: [String: MailThread] = [:], max: Int? = nil) async throws -> Page {
        struct Reply: Decodable {
            struct Item: Decodable { var id: String; var historyId: String?; var snippet: String? }
            var threads: [Item]?
            var nextPageToken: String?
        }
        var q = [("maxResults", String(max ?? (folder == .system("INBOX") ? 40 : 25)))] + Self.place(folder, query: query)
        if let page { q.append(("pageToken", page)) }
        let reply = try await session.json(Reply.self, url("threads", q))
        let threads = try await inOrder(reply.threads ?? []) { item -> MailThread? in
            if let old = known[item.id], old.historyID == item.historyId { return old }
            return try await summary(item.id, version: item.historyId)
        }
        // 検索はメール 1 通ごとに当たるので、やり取りの一部が受信トレイにあるものはここで外す。
        return Page(threads: threads.compactMap { $0 }.filter { folder != .archive || folder.holds($0) }, next: reply.nextPageToken)
    }

    /// いまこの場所に並ぶやり取りの番号だけ。500 件ずつ。
    public func index(_ folder: Folder, page: String?) async throws -> (ids: [String], next: String?) {
        struct Reply: Decodable { struct Item: Decodable { var id: String }; var threads: [Item]?; var nextPageToken: String? }
        var q = [("maxResults", "500")] + Self.place(folder, query: "")
        if let page { q.append(("pageToken", page)) }
        let reply = try await session.json(Reply.self, url("threads", q))
        return ((reply.threads ?? []).map(\.id), reply.nextPageToken)
    }

    /// 一覧の 1 行分。見つからなければ nil。
    public func summary(_ id: String, version: String?) async throws -> MailThread? {
        if let known = await session.summary(id, version: version) { return known }
        do {
            let new = try await summary(id)
            await session.remember(new, version: version)
            return new
        } catch let e as GoogleError where e.kind == .notFound { return nil }
    }

    func summary(_ id: String) async throws -> MailThread {
        let headers = ["From", "To", "Cc", "Subject", "Date", "List-Unsubscribe", "List-Unsubscribe-Post", "List-Id", "Precedence", "Auto-Submitted"].map { ("metadataHeaders", $0) }
        return try await session.json(ThreadDTO.self, url("threads/\(id)", [("format", "metadata")] + headers)).thread(account)
    }

    public func thread(_ id: String) async throws -> MailThread {
        try await session.json(ThreadDTO.self, url("threads/\(id)", [("format", "full")])).thread(account)
    }

    public func attachment(message: String, id: String) async throws -> Data {
        struct Reply: Decodable { var data: String }
        let reply = try await session.json(Reply.self, url("messages/\(message)/attachments/\(id)"))
        guard let data = Data(base64URL: reply.data) else { throw GoogleError("添付を読めませんでした。") }
        return data
    }

    // MARK: 整理

    public func modify(_ thread: String, add: Set<String> = [], remove: Set<String> = []) async throws {
        _ = try await session.json(Empty.self, "POST", url("threads/\(thread)/modify"), body: ["addLabelIds": add.sorted(), "removeLabelIds": remove.sorted()])
    }
    public func trash(_ thread: String) async throws { try await session.request("POST", url("threads/\(thread)/trash")) }
    public func untrash(_ thread: String) async throws { try await session.request("POST", url("threads/\(thread)/untrash")) }

    public func trash(message: String) async throws { try await session.request("POST", url("messages/\(message)/trash")) }
    public func untrash(message: String) async throws { try await session.request("POST", url("messages/\(message)/untrash")) }

    // MARK: 下書きと送信

    /// 下書きの中のメールの番号。もうなければ nil。
    public func draftMessage(_ id: String) async throws -> String? { try await draftPlace(id)?.id }
    /// 下書きの、今のメールの番号とやり取りの番号。保存し直すたびに、メールの番号は変わる。
    public func draftPlace(_ id: String) async throws -> (id: String, threadId: String)? {
        struct Reply: Decodable { struct Message: Decodable { var id: String; var threadId: String? }; var message: Message }
        do {
            let m = try await session.json(Reply.self, url("drafts/\(id)", [("format", "minimal")])).message
            return (m.id, m.threadId ?? "")
        } catch let e as GoogleError where e.kind == .notFound { return nil }
    }
    public func draftID(message: String) async throws -> String? {
        struct Reply: Decodable {
            struct Item: Decodable { struct Message: Decodable { var id: String }; var id: String; var message: Message }
            var drafts: [Item]?
            var nextPageToken: String?
        }
        var page: String?
        repeat {
            let reply = try await session.json(Reply.self, url("drafts", [("maxResults", "500")] + (page.map { [("pageToken", $0)] } ?? [])))
            if let hit = reply.drafts?.first(where: { $0.message.id == message }) { return hit.id }
            page = reply.nextPageToken
        } while page != nil
        return nil
    }

    /// 下書きを保存し、下書きの番号を返す。
    public func saveDraft(_ mime: Data, thread: String?, id: String?) async throws -> String {
        try await storeDraft(mime, thread: thread, id: id).id
    }
    /// 保存して、下書きの番号と、その中のメールの番号を返す。
    public func storeDraft(_ mime: Data, thread: String?, id: String?) async throws -> (id: String, message: String?) {
        struct Reply: Decodable { struct Message: Decodable { var id: String }; var id: String; var message: Message? }
        let data = try await upload(id == nil ? "POST" : "PUT", "drafts" + (id.map { "/\($0)" } ?? ""), mime, thread: thread, wrap: true)
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw GoogleError("下書きを保存できませんでした。") }
        return (reply.id, reply.message?.id)
    }
    public func deleteDraft(_ id: String) async throws { try await session.request("DELETE", url("drafts/\(id)")) }
    public func send(_ mime: Data, thread: String?) async throws { _ = try await upload("POST", "messages/send", mime, thread: thread, wrap: false) }
    public func sendDraft(_ id: String) async throws {
        try await session.request("POST", url("drafts/send"), body: try JSONSerialization.data(withJSONObject: ["id": id]), retry: false)
    }

    private func upload(_ method: String, _ path: String, _ mime: Data, thread: String?, wrap: Bool) async throws -> Data {
        var message: [String: Any] = [:]
        if let thread { message["threadId"] = thread }
        if mime.count < 3_000_000 {
            message["raw"] = mime.base64URL
            let object: [String: Any] = wrap ? ["message": message] : message
            let body = try JSONSerialization.data(withJSONObject: object)
            return try await session.request(method, url(path), body: body, retry: false)
        }
        let mark = "cm-\(UUID().uuidString)"
        let end = Data("\r\n--\(mark)--\r\n".utf8)
        var body = Data("--\(mark)\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".utf8)
        let object: [String: Any] = wrap ? ["message": message] : message
        body.append(try JSONSerialization.data(withJSONObject: object))
        body.append(Data("\r\n--\(mark)\r\nContent-Type: message/rfc822\r\n\r\n".utf8))
        body.append(mime)
        body.append(end)
        return try await session.request(method, url(path, [("uploadType", "multipart")], upload: true), body: body,
                                         contentType: "multipart/related; boundary=\"\(mark)\"", retry: false)
    }

    private struct Empty: Decodable {}
}

/// 同時に 8 件までで処理し、元の順番で返す。
public func inOrder<T, R>(_ items: [T], _ work: @escaping (T) async throws -> R) async throws -> [R] {
    var results = [R?](repeating: nil, count: items.count)
    try await withThrowingTaskGroup(of: (Int, R).self) { group in
        var next = 0
        func add() {
            guard next < items.count else { return }
            let i = next
            next += 1
            group.addTask { (i, try await work(items[i])) }
        }
        for _ in 0..<8 { add() }
        while let (i, r) = try await group.next() { results[i] = r; add() }
    }
    return results.map { $0! }
}

// MARK: Gmail の形から読み取る

struct ThreadDTO: Decodable {
    struct Header: Decodable { var name: String; var value: String }
    struct Body: Decodable { var attachmentId: String?; var size: Int?; var data: String? }
    struct Part: Decodable { var partId: String?; var mimeType: String?; var filename: String?; var headers: [Header]?; var body: Body?; var parts: [Part]? }
    struct Message: Decodable { var id: String; var labelIds: [String]?; var snippet: String?; var internalDate: String?; var payload: Part? }
    var id: String
    var historyId: String?
    var messages: [Message]?

    func thread(_ account: String) -> MailThread {
        let messages = messages ?? []
        return MailThread(account: account, threadID: id, historyID: historyId ?? "",
                          snippet: HTMLText.decodeEntities((messages.last { $0.labelIds?.contains("TRASH") != true } ?? messages.last)?.snippet ?? ""), messages: messages.map(\.mail))
    }
}

private extension ThreadDTO.Part {
    func header(_ name: String) -> String { headers?.first { $0.name.lowercased() == name.lowercased() }?.value ?? "" }
}

extension ThreadDTO.Message {
    var mail: MailMessage {
        var text: String?, html: String?, files: [MailAttachment] = [], images: [InlineImage] = [], ics: String?, icsFile: MailAttachment?
        func walk(_ part: ThreadDTO.Part) {
            let type = (part.mimeType ?? "").lowercased()
            let name = part.filename ?? ""
            if type == "text/calendar", let data = part.body?.data.flatMap({ Data(base64URL: $0) }) { ics = Self.decode(data) }
            if let attachment = part.body?.attachmentId {
                if ["text/calendar", "application/ics"].contains(type) {
                    icsFile = MailAttachment(messageID: id, partID: part.partId ?? "", attachmentID: attachment, name: name, type: type, size: part.body?.size ?? 0)
                }
                let cid = part.header("Content-ID").trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
                if !cid.isEmpty, type.hasPrefix("image/") { images.append(InlineImage(contentID: cid, attachmentID: attachment, type: type)) }
                if cid.isEmpty || !type.hasPrefix("image/") || part.header("Content-Disposition").lowercased().hasPrefix("attachment") {
                    files.append(MailAttachment(messageID: id, partID: part.partId ?? "", attachmentID: attachment,
                                                name: name.isEmpty ? "名前のない添付" : name, type: type, size: part.body?.size ?? 0))
                }
            } else if name.isEmpty, let data = part.body?.data.flatMap({ Data(base64URL: $0) }) {
                if type == "text/plain" { text = [text, Self.decode(data)].compactMap { $0 }.joined(separator: "\n") }
                if type == "text/html" { html = (html ?? "") + Self.decode(data) }
            }
            part.parts?.forEach(walk)
        }
        if let payload { walk(payload) }
        let header = { (name: String) in payload?.header(name) ?? "" }
        return MailMessage(
            id: id, from: MailAddress.parse(header("From")).first ?? MailAddress(email: "（差出人なし）"),
            to: header("To"), cc: header("Cc"), bcc: header("Bcc"), replyTo: header("Reply-To"), subject: header("Subject"),
            date: Date(timeIntervalSince1970: (Double(internalDate ?? "") ?? 0) / 1000), labels: Set(labelIds ?? []),
            messageID: header("Message-ID"), references: header("References"),
            text: (text ?? html.map(HTMLText.plain) ?? "").replacingOccurrences(of: "\r\n", with: "\n"),
            html: html, attachments: files, inlineImages: images,
            invite: ics.flatMap(Invite.init(ics:)), inviteFile: ics == nil ? icsFile : nil,
            unsubscribe: Unsubscribe(header: header("List-Unsubscribe"), post: header("List-Unsubscribe-Post")),
            bulk: !header("List-Id").isEmpty || ["bulk", "list"].contains(header("Precedence").lowercased()),
            automatic: !["", "no"].contains(header("Auto-Submitted").lowercased()))
    }

    private static func decode(_ data: Data) -> String {
        String(data: data, encoding: .utf8) ?? String(data: data, encoding: .iso2022JP) ?? String(data: data, encoding: .shiftJIS) ?? String(decoding: data, as: UTF8.self)
    }
}
