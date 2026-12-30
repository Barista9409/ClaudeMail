import Foundation

/// 受信トレイの中の分け方。見せ方だけで、Gmail のメールは動かさない。
public enum MailGroup: String, Codable, CaseIterable, Sendable {
    case reply, check, notice, broadcast

    public var name: String {
        switch self {
        case .reply: "要返信"
        case .check: "要確認"
        case .notice: "お知らせ"
        case .broadcast: "配信"
        }
    }
    public var detail: String {
        switch self {
        case .reply: "人から届いた、返事が要りそうなメール"
        case .check: "人から届いた、読めばよいメール"
        case .notice: "お店や会社、サービスから自分に届いたメール"
        case .broadcast: "メルマガや宣伝など、大勢に送られたメール"
        }
    }
}

/// 分けるために覚えておくこと。この Mac の中だけに置く。
public struct GroupBook: Codable, Equatable {
    /// 人が直した差出人。人からのメールは `.check` で表す。
    private var senders: [String: MailGroup] = [:]
    /// 人が直したメール。次のメールが届いたら、また自動で分ける。
    private var pins: [String: MailGroup] = [:]
    /// 本文まで読んで決めた、返事が要りそうかどうか。
    private var asks: [String: Bool] = [:]

    public init() {}

    private static func key(_ thread: MailThread, _ message: MailMessage) -> String { "\(thread.account)/\(message.id)" }
    private static func other(_ thread: MailThread) -> MailMessage? {
        thread.messages.last { !$0.isDraft && $0.from.email.lowercased() != thread.account.lowercased() }
    }

    /// `known` は、こちらから送ったことのある相手か。
    public func group(_ thread: MailThread, known: (String) -> Bool) -> MailGroup {
        if let latest = thread.latest, let pin = pins[Self.key(thread, latest)] { return pin }
        let kind = kind(thread, known)
        guard kind == .check, let latest = thread.latest, latest.id == Self.other(thread)?.id else { return kind }
        // Cc に入っているだけなら、返事を求められているのは別の人。
        let mine = thread.account.lowercased()
        if !latest.to.lowercased().contains(mine), latest.cc.lowercased().contains(mine) { return .check }
        return asks[Self.key(thread, latest)] ?? (Self.isInvite(latest.subject) || Self.asks(latest.subject + "\n" + (latest.text.isEmpty ? thread.snippet : latest.text))) ? .reply : .check
    }

    /// 人からのメール（`.check`）か、お知らせか、配信か。
    private func kind(_ thread: MailThread, _ known: (String) -> Bool) -> MailGroup {
        guard let m = Self.other(thread) else { return .check }
        let email = m.from.email.lowercased()
        if let taught = senders[email] { return taught }
        if Self.isInvite(m.subject) { return .check }
        let robot = Self.isRobot(email)
        if m.labels.contains("CATEGORY_PROMOTIONS") { return .broadcast }
        if known(email), !robot { return .check }
        if m.labels.contains("CATEGORY_SOCIAL") || Self.matches(Self.receipts, m.subject) { return .notice }
        // GitHub などの通知は、自分のことを知らせるものでも、配信用の印が付いている。
        if Self.matches("^(notifications?|notify|alerts?|security)([.+_-].*|\\d*)@", email) { return .notice }
        if m.unsubscribe != nil || m.bulk || m.labels.contains("CATEGORY_FORUMS") { return .broadcast }
        return robot || m.automatic || m.labels.contains("CATEGORY_UPDATES") ? .notice : .check
    }

    /// 一覧の書き出しだけでは決められず、本文を読みたいメール。
    public func wantsBody(_ thread: MailThread, known: (String) -> Bool) -> Bool {
        guard let latest = thread.latest, latest.id == Self.other(thread)?.id, asks[Self.key(thread, latest)] == nil else { return false }
        return pins[Self.key(thread, latest)] == nil && kind(thread, known) == .check
    }
    /// 本文を読んだ結果を覚える。`invite` は、返事をしていない招待か（招待でなければ nil）。
    public mutating func read(_ thread: MailThread, invite: Bool?) {
        guard let latest = thread.latest else { return }
        if asks.count > 3000 { asks = [:] }
        asks[Self.key(thread, latest)] = invite ?? Self.asks(latest.subject + "\n" + latest.text)
    }

    /// 別のグループへ移す。お知らせと配信は、差出人ごと覚える。要返信と要確認は、そのメールだけに効く。
    public mutating func teach(_ thread: MailThread, _ group: MailGroup) {
        guard let latest = thread.latest else { return }
        let sender = Self.other(thread)?.from.email.lowercased()
        pins[Self.key(thread, latest)] = nil
        switch group {
        case .notice, .broadcast:
            if let sender { senders[sender] = group } else { pins[Self.key(thread, latest)] = group }
        case .reply, .check:
            if let sender, kind(thread, { _ in false }) != .check { senders[sender] = .check }
            pins[Self.key(thread, latest)] = group
        }
    }
    public mutating func remove(account: String) {
        pins = pins.filter { !$0.key.hasPrefix(account + "/") }
        asks = asks.filter { !$0.key.hasPrefix(account + "/") }
    }

    // MARK: 見分け方

    private static let robots = "^(no-?_?reply|do-?_?not-?_?reply|info|information|notifications?|notify|news|newsletter|magazine|mailmag|mail|order|orders|billing|payments?|accounts?|service|services|support|alerts?|admin|system|auto|shop|store|mailer-daemon|postmaster|security|updates?|receipts?|invoice|reserve|reservation|customer|cs)([.+_-].*|\\d*)@|no-?reply|donotreply"
    private static let receipts = "ご?注文(を|の|が|確認|内容|番号|完了|受付)|ご?予約(内容|確認|完了|番号|を(承|受)|の(確認|完了|お知らせ)|資料)|発送|配送|お届け|お支払い?|ご利用明細|領収|請求(書|額|金額)|認証コード|確認コード|パスワード|ログイン|口座|振込|receipt|invoice|order (confirm|#)|shipped|delivery|verification code|payment"
    private static let invites = "^\\s*(更新された招待|最新の招待状|招待|invitation|updated invitation)\\s*[:：]"
    /// 決まり文句。「ください」などが入っていても、返事を求めてはいない。
    private static let greetings = "https?://\\S+|[^。\\n]*(ご?自愛|お気をつけ|ご安心|ご容赦|ご了承|ご査収)[^。\\n]*|[^。\\n]*(ご?不明な?点|ご質問|お気軽に|何かあれば|何かございましたら)[^。\\n]*|(どうぞ)?(今後とも)?(何卒)?よろしく(お願い|おねがい)[^。\\n]*|please (find|see) attached[^.\\n]*|(if|should) you have any questions[^.\\n]*|feel free to[^.\\n]*"
    private static let requests = "[?？]|(でしょう|ます|ません|です|ました)か([。．！!\\s]|$)|いかが|ご都合|教えて|(お|ご)返(事|信|答)|ご回答|お?聞かせ|お知らせ(ください|下さい|願)|ご?連絡(ください|下さい|をお願い|願)|ください|下さい|くれる|もらえる|いただけ(ます|れば|ない|る)|お願い(でき|します|いたします|致します|したい)|どうする|\\b(can|could|would|will) you\\b|\\bplease\\b|let me know|\\brsvp\\b"

    private static func matches(_ pattern: String, _ text: String) -> Bool { text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
    static func isRobot(_ email: String) -> Bool { matches(robots, email) }
    static func isInvite(_ subject: String) -> Bool { matches(invites, subject) }

    /// 返事を求めていそうか。引用した前のメールと、決まり文句は見ない。
    static func asks(_ text: String) -> Bool {
        var lines: [String] = []
        for line in text.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix(">") { continue }
            // ここから下は、引用か署名。
            if matches("^(-{2,}\\s*$|-{3,}.*(original|元の|転送)|on .+ wrote:$|\\d{4}年.*[:：]$|\\d{4}/.*<.+@.+>.*[:：]$|(from|差出人)\\s*[:：].+@)", t) { break }
            lines.append(t)
        }
        let body = lines.joined(separator: "\n").replacingOccurrences(of: greetings, with: "", options: [.regularExpression, .caseInsensitive])
        return matches(requests, body)
    }
}
