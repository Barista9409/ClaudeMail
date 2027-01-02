import Foundation

public struct MailAttachment: Identifiable, Equatable, Codable {
    public var id: String { "\(messageID)/\(partID)" }
    public var messageID: String
    public var partID: String
    public var attachmentID: String
    public var name: String
    public var type: String
    public var size: Int
}

/// 本文の中に置かれた画像。
public struct InlineImage: Equatable, Codable {
    public var contentID: String
    public var attachmentID: String
    public var type: String
}

public struct MailMessage: Identifiable, Equatable, Codable {
    public var id: String
    public var from: MailAddress
    public var to: String
    public var cc: String
    public var bcc: String
    public var replyTo: String
    public var subject: String
    public var date: Date
    public var labels: Set<String>
    /// `Message-ID` と `References`。返信をつなげるのに使う。
    public var messageID: String
    public var references: String
    public var text: String
    public var html: String?
    public var attachments: [MailAttachment]
    public var inlineImages: [InlineImage]
    public var invite: Invite?
    /// 招待が別に取り寄せる形で付いているとき。
    public var inviteFile: MailAttachment?
    public var unsubscribe: Unsubscribe?
    /// 大勢に送る形のメール。
    public var bulk = false
    /// 仕組みが自動で送ったメール。
    public var automatic = false

    public var isDraft: Bool { labels.contains("DRAFT") }
}

extension [MailMessage] {
    /// 1 行にまとめる、読み終えた前のメール。最新のメールとその後の下書き、`unread` は残す。途中の古い下書きはまとめる。3 通より少なければ、まとめない。
    public func earlier(unread: Set<String>) -> [MailMessage] {
        guard let latest = lastIndex(where: { !$0.isDraft }) else { return [] }
        let read = self[..<latest].filter { !unread.contains($0.id) }
        return read.count >= 3 ? read : []
    }
}

public struct ThreadKey: Hashable, Codable, Sendable {
    public var account: String
    public var id: String
    public init(account: String, id: String) { self.account = account; self.id = id }
}

public struct MailThread: Identifiable, Equatable, Codable {
    public var id: ThreadKey { ThreadKey(account: account, id: threadID) }
    public var account: String
    public var threadID: String
    public var historyID: String
    public var snippet: String
    public var messages: [MailMessage]

    public init(account: String, threadID: String, historyID: String, snippet: String, messages: [MailMessage]) {
        self.account = account
        self.threadID = threadID
        self.historyID = historyID
        self.snippet = snippet
        self.messages = messages
    }

    /// ゴミ箱に入れたものを除いたメール。全部がゴミ箱なら、そのまま。Gmail はゴミ箱のメールもやり取りに入れて渡すので、表示や返信ではこちらを使う。
    public var live: [MailMessage] {
        let kept = messages.filter { !$0.labels.contains("TRASH") }
        return kept.isEmpty ? messages : kept
    }

    public var subject: String {
        let s = live.first?.subject.trimmingCharacters(in: .whitespaces) ?? ""
        return s.isEmpty ? "（件名なし）" : s
    }
    public var date: Date { messages.last?.date ?? .distantPast }
    public var labels: Set<String> { live.reduce(into: []) { $0.formUnion($1.labels) } }
    public var unread: Bool { labels.contains("UNREAD") }
    public var starred: Bool { labels.contains("STARRED") }
    public var hasAttachment: Bool { live.contains { !$0.attachments.isEmpty } }
    /// 返信の相手にする、いちばん新しい（下書きではない）メール。
    public var latest: MailMessage? { live.last { !$0.isDraft } }

    /// 一覧に出す名前。送信済みと下書きでは宛先を出す。
    public func people(outgoing: Bool) -> String {
        if outgoing, let last = live.last {
            let to = MailAddress.parse(last.to).map(\.display).joined(separator: "、")
            return "宛先：" + (to.isEmpty ? "（なし）" : to)
        }
        var names: [String] = []
        for m in live where !m.isDraft {
            let name = m.from.email.lowercased() == account.lowercased() ? "自分" : m.from.display
            if !names.contains(name) { names.append(name) }
        }
        return names.isEmpty ? "下書き" : names.joined(separator: "、") + (live.count > 1 ? "（\(live.count)）" : "")
    }

    public mutating func setLabels(add: Set<String> = [], remove: Set<String> = []) {
        for i in messages.indices { messages[i].labels = messages[i].labels.union(add).subtracting(remove) }
    }
}

/// 左側に並ぶ場所。
public enum Folder: Hashable, Codable {
    case system(String)
    case all
    /// 受信トレイにない、受け取ったメール。Gmail に「アーカイブ」というラベルはない。
    case archive
    case label(account: String, id: String, name: String)

    public static let main: [Folder] = [.system("INBOX"), .system("STARRED"), .system("IMPORTANT"), .system("DRAFT"), .system("SENT"), .archive, .all, .system("SPAM"), .system("TRASH")]
    public static let categories: [Folder] = ["CATEGORY_SOCIAL", "CATEGORY_PROMOTIONS", "CATEGORY_UPDATES", "CATEGORY_FORUMS"].map(Folder.system)

    public var labelID: String? {
        switch self {
        case .system(let id): id
        case .label(_, let id, _): id
        case .all, .archive: nil
        }
    }
    /// 未読の数をしまう名前。Gmail にラベルがない場所は、自分で数えて、この名前で覚える。
    public var countID: String { labelID ?? (self == .archive ? "#archive" : "#all") }
    public var name: String {
        switch self {
        case .all: return "すべてのメール"
        case .archive: return "アーカイブ"
        case .label(_, _, let name): return name
        case .system(let id):
            return ["INBOX": "受信トレイ", "STARRED": "スター付き", "IMPORTANT": "重要", "SENT": "送信済み", "DRAFT": "下書き", "SPAM": "迷惑メール",
                    "TRASH": "ゴミ箱", "CATEGORY_SOCIAL": "ソーシャル", "CATEGORY_PROMOTIONS": "プロモーション",
                    "CATEGORY_UPDATES": "新着", "CATEGORY_FORUMS": "フォーラム"][id] ?? id
        }
    }
    public var isOutgoing: Bool { self == .system("SENT") || self == .system("DRAFT") }
}

public struct MailLabel: Equatable, Identifiable, Codable {
    public var id: String
    public var name: String
    public var isUser: Bool
    public var unread: Int
    public var total: Int
    /// 数えきれず、`unread` より多い。
    public var over: Bool?
}

/// 複数アカウントの一覧を、新しい順に 1 本にまとめる。
public enum ThreadMerge {
    /// まだ続きがあるアカウントの、読み込み済みより古い分は隠す（順番が後から入れ替わるのを防ぐ）。
    public static func merge(_ lists: [(threads: [MailThread], hasMore: Bool)]) -> [MailThread] {
        let floor = lists.filter(\.hasMore).compactMap { $0.threads.map(\.date).min() }.max() ?? .distantPast
        return lists.flatMap(\.threads).filter { $0.date >= floor }.sorted { $0.date > $1.date }
    }
}
