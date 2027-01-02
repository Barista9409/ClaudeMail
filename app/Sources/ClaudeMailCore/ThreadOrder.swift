import Foundation

/// 一覧の並べ方。
public enum ThreadOrder: String, CaseIterable, Sendable {
    case newest, oldest, sender, subject

    public func name(outgoing: Bool) -> String {
        switch self {
        case .newest: "新しい順"
        case .oldest: "古い順"
        case .sender: outgoing ? "宛先順" : "差出人順"
        case .subject: "件名順"
        }
    }

    /// 新しい順に並んだ一覧を並べ替える。同じ差出人や同じ件名の中は、新しい順のまま。
    public func sort(_ threads: [MailThread], outgoing: Bool) -> [MailThread] {
        switch self {
        case .newest: threads
        case .oldest: threads.reversed()
        case .sender: Self.sort(threads) { Self.person($0, outgoing) }
        case .subject: Self.sort(threads) { (Self.bare($0.subject), "") }
        }
    }

    private static func sort(_ threads: [MailThread], by key: (MailThread) -> (String, String)) -> [MailThread] {
        threads.enumerated().map { item in
            let key = key(item.element)
            return (index: item.offset, key: (key.0.lowercased(), key.1), thread: item.element)
        }.sorted { a, b in
            // 名前のないものは最後へ。
            if a.key.0.isEmpty != b.key.0.isEmpty { return b.key.0.isEmpty }
            let by = a.key.0.localizedStandardCompare(b.key.0)
            if by != .orderedSame { return by == .orderedAscending }
            return a.key.1 == b.key.1 ? a.index < b.index : a.key.1 < b.key.1
        }.map(\.thread)
    }

    /// 並べるのに使う相手の名前とアドレス。自分が返信したやり取りも、相手の名前で並べる。
    private static func person(_ t: MailThread, _ outgoing: Bool) -> (String, String) {
        if outgoing {
            let to = t.messages.last.flatMap { MailAddress.parse($0.to).first }
            return (to?.display ?? "", to?.email.lowercased() ?? "")
        }
        let received = t.messages.filter { !$0.isDraft }
        let from = (received.last { $0.from.email.lowercased() != t.account.lowercased() } ?? received.last)?.from
        return (from?.display ?? "", from?.email.lowercased() ?? "")
    }

    /// 「Re:」や「Fwd:」を除いた件名。
    static func bare(_ subject: String) -> String {
        subject.replacingOccurrences(of: "^(\\s*(re|fwd?|返信|転送)\\s*[:：])+\\s*", with: "", options: [.regularExpression, .caseInsensitive])
    }
}
