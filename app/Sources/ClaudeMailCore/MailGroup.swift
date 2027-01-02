import Foundation

/// 受信トレイの中の分け方。見せ方だけで、Gmail のメールは動かさない。
/// `attend` と `submit` は、「すること」で分けるときだけ使う（TaskStyle.swift）。
public enum MailGroup: String, Codable, CaseIterable, Sendable {
    case attend, submit, reply, check, notice, broadcast

    /// ふだんの 4 つ。
    public static let basic: [MailGroup] = [.reply, .check, .notice, .broadcast]
    /// 差出人の決まりで選べる場所。`.check` は「人からのメール」を表す。
    public static let places: [MailGroup] = [.check, .notice, .broadcast]
    public var placeName: String { self == .check ? "人からのメール" : name }

    public var name: String {
        switch self {
        case .attend: "出欠・日程を答える"
        case .submit: "出す・送る"
        case .reply: "要返信"
        case .check: "要確認"
        case .notice: "お知らせ"
        case .broadcast: "配信"
        }
    }
    public var detail: String {
        switch self {
        case .attend: "出欠や都合を尋ねているメール"
        case .submit: "提出・入力・申込など、出すものがあるメール"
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
    /// 本文まで読んで決めた、「すること」。
    private var tasks: [String: MailGroup] = [:]
    /// @ から後ろが同じ差出人の決まり。`@` は付けずに覚える。
    private var domains: [String: MailGroup] = [:]
    /// 要返信と要確認を、「すること」で分けるか。
    public var byTask = false
    /// 差出人の決まりを使うか。切っても、ドラッグで覚えた差出人は今までどおり効く。
    public var rulesOn = false
    /// 旗を使うか。
    public var flagsOn = false
    /// アカウントごとの、旗のラベルの番号。
    public var flagLabels: [String: [String: String]] = [:]
    public private(set) var style = TaskStyle()

    public init() {}

    private enum CodingKeys: String, CodingKey { case senders, pins, asks, tasks, domains, byTask, rulesOn, flagsOn, flagLabels, style }
    /// 前の版のファイルにない項目や、知らない名前のグループがあっても、覚えた差出人を失わない。
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func groups(_ key: CodingKeys) -> [String: MailGroup] { ((try? c.decodeIfPresent([String: String].self, forKey: key)) ?? [:]).compactMapValues(MailGroup.init) }
        (senders, pins, tasks, domains) = (groups(.senders), groups(.pins), groups(.tasks), groups(.domains))
        asks = (try? c.decodeIfPresent([String: Bool].self, forKey: .asks)) ?? [:]
        func on(_ key: CodingKeys) -> Bool { (try? c.decodeIfPresent(Bool.self, forKey: key)) ?? false }
        (byTask, rulesOn, flagsOn) = (on(.byTask), on(.rulesOn), on(.flagsOn))
        flagLabels = (try? c.decodeIfPresent([String: [String: String]].self, forKey: .flagLabels)) ?? [:]
        style = (try? c.decodeIfPresent(TaskStyle.self, forKey: .style)) ?? TaskStyle()
    }

    /// 今の分け方での、グループの並び。
    public var order: [MailGroup] { byTask ? style.order : MailGroup.basic }
    public func name(_ group: MailGroup) -> String { byTask ? style.name(group) : group.name }

    public mutating func setStyle(_ new: TaskStyle) {
        // 言葉が変わったら、本文を読み直して決める。
        if new.words != style.words { tasks = [:] }
        style = new
    }

    private static func key(_ thread: MailThread, _ message: MailMessage) -> String { "\(thread.account)/\(message.id)" }
    private static func other(_ thread: MailThread) -> MailMessage? {
        thread.live.last { !$0.isDraft && $0.from.email.lowercased() != thread.account.lowercased() }
    }

    /// `known` は、こちらから送ったことのある相手か。
    public func group(_ thread: MailThread, known: (String) -> Bool) -> MailGroup {
        let group = judge(thread, known)
        // 「すること」で分けていた間に直したメール。今の分け方では、どちらも要返信。
        return byTask || MailGroup.basic.contains(group) ? group : .reply
    }
    private func judge(_ thread: MailThread, _ known: (String) -> Bool) -> MailGroup {
        if let latest = thread.latest, let pin = pins[Self.key(thread, latest)] { return pin }
        let kind = kind(thread, known)
        guard kind == .check, let latest = thread.latest, latest.id == Self.other(thread)?.id else { return kind }
        // Cc に入っているだけなら、返事を求められているのは別の人。
        let mine = thread.account.lowercased()
        if !latest.to.lowercased().contains(mine), latest.cc.lowercased().contains(mine) { return .check }
        let text = latest.text.isEmpty ? thread.snippet : latest.text
        if byTask { return tasks[Self.key(thread, latest)] ?? (Self.isInvite(latest.subject) ? .attend : style.task(latest.subject, text)) }
        return asks[Self.key(thread, latest)] ?? (Self.isInvite(latest.subject) || Self.asks(latest.subject + "\n" + text)) ? .reply : .check
    }

    /// 人からのメール（`.check`）か、お知らせか、配信か。
    private func kind(_ thread: MailThread, _ known: (String) -> Bool) -> MailGroup {
        guard let m = Self.other(thread) else { return .check }
        let email = m.from.email.lowercased()
        if let taught = senders[email] ?? (rulesOn ? domain(of: email) : nil) { return MailGroup.places.contains(taught) ? taught : .check }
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
        guard let latest = thread.latest, latest.id == Self.other(thread)?.id, (byTask ? tasks[Self.key(thread, latest)] == nil : asks[Self.key(thread, latest)] == nil) else { return false }
        return pins[Self.key(thread, latest)] == nil && kind(thread, known) == .check
    }
    /// 本文を読んだ結果を覚える。`invite` は、返事をしていない招待か（招待でなければ nil）。
    public mutating func read(_ thread: MailThread, invite: Bool?) {
        guard let latest = thread.latest else { return }
        if asks.count > 3000 { asks = [:] }
        if tasks.count > 3000 { tasks = [:] }
        asks[Self.key(thread, latest)] = invite ?? Self.asks(latest.subject + "\n" + latest.text)
        tasks[Self.key(thread, latest)] = invite.map { $0 ? .attend : .check } ?? style.task(latest.subject, latest.text)
    }

    /// 別のグループへ移す。お知らせと配信は、差出人ごと覚える。要返信と要確認は、そのメールだけに効く。
    public mutating func teach(_ thread: MailThread, _ group: MailGroup) {
        guard let latest = thread.latest else { return }
        let sender = Self.other(thread)?.from.email.lowercased()
        pins[Self.key(thread, latest)] = nil
        switch group {
        case .notice, .broadcast:
            if let sender { senders[sender] = group } else { pins[Self.key(thread, latest)] = group }
        case .attend, .submit, .reply, .check:
            if let sender, kind(thread, { _ in false }) != .check { senders[sender] = .check }
            pins[Self.key(thread, latest)] = group
        }
    }
    /// `threads` を移す前に戻す。その間に変えた設定や、ほかの決まりは残す。
    public mutating func undo(_ threads: [MailThread], to old: GroupBook) {
        for t in threads {
            if let latest = t.latest { pins[Self.key(t, latest)] = old.pins[Self.key(t, latest)] }
            if let sender = Self.sender(t) { senders[sender] = old.senders[sender] }
        }
    }

    // MARK: 差出人の決まり

    /// 決まりの相手になる、やり取りの中のいちばん新しい差出人。
    public static func sender(_ thread: MailThread) -> String? { other(thread)?.from.email.lowercased() }

    /// いちばん細かく当てはまるもの。`cs.example.ac.jp` は `example.ac.jp` の決まりにも入る。
    private func domain(of email: String) -> MailGroup? {
        var rest = email.split(separator: "@").last.map(String.init) ?? ""
        while !rest.isEmpty {
            if let hit = domains[rest] { return hit }
            guard let dot = rest.firstIndex(of: ".") else { return nil }
            rest = String(rest[rest.index(after: dot)...])
        }
        return nil
    }

    public struct Rule: Identifiable, Equatable {
        /// アドレスか、`@` から始まる後ろの部分。
        public var id: String
        public var place: MailGroup
    }
    /// ドラッグで覚えた差出人も含む。まとめた決まりが先。
    public var rules: [Rule] {
        domains.map { Rule(id: "@" + $0.key, place: $0.value) }.sorted { $0.id < $1.id } + senders.map { Rule(id: $0.key, place: $0.value) }.sorted { $0.id < $1.id }
    }
    /// 打った文字を、決まりの名前に直す。`example.ac.jp` や `*.example.ac.jp` も受け付ける。読めなければ nil。
    public static func ruleID(_ text: String) -> String? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: "＠", with: "@")
        if let one = MailAddress.parse(t).first, one.isValid { return one.email }
        if t.hasPrefix("@") { t.removeFirst() }
        if t.hasPrefix("*") { t.removeFirst() }
        if t.hasPrefix(".") { t.removeFirst() }
        return MailAddress(email: "a@" + t).isValid && !t.contains("*") && !t.contains("..") ? "@" + t : nil
    }
    /// `place` が nil なら消す。
    public mutating func setRule(_ id: String, _ place: MailGroup?) {
        if id.hasPrefix("@") { domains[String(id.dropFirst())] = place } else { senders[id] = place }
    }
    public func rule(_ id: String) -> MailGroup? { id.hasPrefix("@") ? domains[String(id.dropFirst())] : senders[id] }

    public mutating func remove(account: String) {
        tasks = tasks.filter { !$0.key.hasPrefix(account + "/") }
        flagLabels[account] = nil
        pins = pins.filter { !$0.key.hasPrefix(account + "/") }
        asks = asks.filter { !$0.key.hasPrefix(account + "/") }
    }

    // MARK: 見分け方

    private static let robots = "^(no-?_?reply|do-?_?not-?_?reply|info|information|notifications?|notify|news|newsletter|magazine|mailmag|mail|order|orders|billing|payments?|accounts?|service|services|support|alerts?|admin|system|auto|shop|store|mailer-daemon|postmaster|security|updates?|receipts?|invoice|reserve|reservation|customer|cs)([.+_-].*|\\d*)@|no-?reply|donotreply"
    private static let receipts = "ご?注文(を|の|が|確認|内容|番号|完了|受付)|ご?予約(内容|確認|完了|番号|を(承|受)|の(確認|完了|お知らせ)|資料)|発送|配送|お届け|お支払い?|ご利用明細|領収|請求(書|額|金額)|認証コード|確認コード|パスワード|ログイン|口座|振込|receipt|invoice|order (confirm|#)|shipped|delivery|verification code|payment"
    private static let invites = "^\\s*(更新された招待|最新の招待状|招待|invitation|updated invitation)\\s*[:：]"
    /// 決まり文句。「ください」などが入っていても、返事を求めてはいない。
    static let courtesies = "https?://\\S+|[^。\\n]*(ご?自愛|お気をつけ|ご安心|ご容赦|ご了承|ご査収)[^。\\n]*|[^。\\n]*(ご?不明な?点|ご質問|お気軽に|何かあれば|何かございましたら)[^。\\n]*|please (find|see) attached[^.\\n]*|(if|should) you have any questions[^.\\n]*|feel free to[^.\\n]*"
    static let greetings = courtesies + "|(どうぞ)?(今後とも)?(何卒)?よろしく(お願い|おねがい)[^。\\n]*"
    static let requests = "[?？]|(でしょう|ます|ません|です|ました)か([。．！!\\s]|$)|いかが|ご都合|教えて|(お|ご)返(事|信|答)|ご回答|お?聞かせ|お知らせ(ください|下さい|願)|ご?連絡(ください|下さい|をお願い|願)|ください|下さい|くれる|もらえる|いただけ(ます|れば|ない|る)|お願い(でき|します|いたします|致します|したい)|どうする|\\b(can|could|would|will) you\\b|\\bplease\\b|let me know|\\brsvp\\b"

    static func matches(_ pattern: String, _ text: String) -> Bool { text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
    static func isRobot(_ email: String) -> Bool { matches(robots, email) }
    static func isInvite(_ subject: String) -> Bool { matches(invites, subject) }

    /// 返事を求めていそうか。引用した前のメールと、決まり文句は見ない。
    static func asks(_ text: String) -> Bool {
        let body = own(text).replacingOccurrences(of: greetings, with: "", options: [.regularExpression, .caseInsensitive])
        return matches(requests, body)
    }
    /// 引用した前のメールと署名を除いた、自分で書いた所。
    static func own(_ text: String) -> String {
        var lines: [String] = []
        for line in text.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix(">") { continue }
            // ここから下は、引用か署名。
            if matches("^(-{2,}\\s*$|-{3,}.*(original|元の|転送)|on .+ wrote:$|\\d{4}年.*[:：]$|\\d{4}/.*<.+@.+>.*[:：]$|(from|差出人)\\s*[:：].+@)", t) { break }
            lines.append(t)
        }
        return lines.joined(separator: "\n")
    }
}
