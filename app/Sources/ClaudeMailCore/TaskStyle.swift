import Foundation

/// 要返信と要確認を「すること」で分けるときの、名前・並び順・見分ける言葉。設定で変えられる。
public struct TaskStyle: Codable, Equatable, Sendable {
    /// 見分ける言葉。書いたとおりの文字を探す（「下さい」と「ください」は同じとみなす）。
    public struct Words: Codable, Equatable, Sendable {
        /// 返事を求める言葉が近くにあれば、「出欠・日程を答える」。
        public var topics = ["出欠", "出席", "欠席", "参加", "日程", "日時", "候補日", "希望日", "希望の日", "都合", "空いて", "調整", "出られ", "来られ", "いつが", "いつなら", "available", "attend", "schedule"]
        /// 「ください」「お願い」などが続けば、「出す・送る」。
        public var deeds = ["提出", "入力", "記入", "回答", "返却", "返送", "申込", "申し込み", "申込み", "署名", "お送り", "送付", "送って"]
        /// これだけで、「出す・送る」。
        public var deadlines = ["締切", "締め切り", "〆切", "しめきり", "提出期限", "回答期限", "申込期限", "返却期限", "deadline"]
        /// 「ください」が付いていても、頼みごととはみなさない。
        public var ignores = ["ご覧ください", "ご注意ください", "お待ちください"]
        public init() {}
        public init(from decoder: Decoder) throws {
            self.init()
            let c = try decoder.container(keyedBy: CodingKeys.self)
            topics = try c.decodeIfPresent([String].self, forKey: .topics) ?? topics
            deeds = try c.decodeIfPresent([String].self, forKey: .deeds) ?? deeds
            deadlines = try c.decodeIfPresent([String].self, forKey: .deadlines) ?? deadlines
            ignores = try c.decodeIfPresent([String].self, forKey: .ignores) ?? ignores
        }
    }
    public var names: [String: String] = [:]
    public private(set) var order = MailGroup.allCases
    public var words = Words()

    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        names = try c.decodeIfPresent([String: String].self, forKey: .names) ?? [:]
        words = try c.decodeIfPresent(Words.self, forKey: .words) ?? Words()
        // 知らない名前は捨て、足りないものは後ろに足す。
        let saved = (try c.decodeIfPresent([String].self, forKey: .order) ?? []).compactMap(MailGroup.init)
        order = (saved + MailGroup.allCases).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    public static func usual(_ group: MailGroup) -> String {
        switch group {
        case .reply: "返事を書く"
        case .check: "読むだけ"
        default: group.name
        }
    }
    public func name(_ group: MailGroup) -> String {
        let own = names[group.rawValue]?.trimmingCharacters(in: .whitespaces) ?? ""
        return own.isEmpty ? Self.usual(group) : own
    }
    public mutating func step(_ group: MailGroup, _ by: Int) {
        guard let i = order.firstIndex(of: group), order.indices.contains(i + by) else { return }
        order.swapAt(i, i + by)
    }

    // MARK: 見分け方

    private static let please = "(?:ください(?!まし)|くださ(?:れば|る)|いただけ(?!まし)|頂け(?!まし)|(?:いただき|頂き)(?:た[いく]|ます(?:よう|と))|お願い(?!して(?!お)|した(?!い|く))|おねがい|願い(?:ます|たい)|くれ(?:る|ます|ませ|ない)|もらえ|ほしい|欲しい|お待ちして)"
    /// 「提出」と「ください」の間に入ってよい言葉。「提出は 1 月 5 日までにお願いします」も続いているとみなす。
    private static let joint = "[をのにはもてしで\\s、]*(?:ほど|程)?[、\\s]*(?:[^。\\n]{0,20}まで(?:に)?[、\\s]*)?(?:どうぞ|何卒|よろしく|宜しく)*[、\\s]*"
    /// 「提出します」のように、相手がすること。
    private static let theirs = "(?!(?:いた|致)?しま)"
    private static let answer = "(?:(?:返信|返事|回答)\(theirs)\(joint)\(please)|要(?:返信|回答)|(?:返信|回答)[^。\\n]{0,12}(?:まで|締切|締め切り|期限))"
    private static let asking = "(?:\(answer)|(?:連絡|お知らせ|聞かせ|入力|記入|登録|選択)\(theirs)\(joint)\(please)|教えて|いかが|(?:です|ます|ません|でしょう|ました)か(?=[。．！!\\s?？、）)]|$)|[?？]|くれる|もらえる|let me know|\\breply\\b|\\brespond\\b)"
    private static let notNeeded = "(?:返信|返事|回答|ご?連絡|提出|手続き?)[^。、,\\n]{0,8}(?:不要|必要は?(?:ありません|ございません|ない)|いりません|要りません)"
    private static let replied = "^\\s*(?:(?:\\[[^\\]]*\\]|【[^】]*】)\\s*)*(?:re|返信)(?:\\[\\d+\\])?\\s*[:：]"

    private static func any(_ words: [String]) -> String? {
        let all = words.map { same($0.trimmingCharacters(in: .whitespaces)) }.filter { !$0.isEmpty }.map(NSRegularExpression.escapedPattern(for:))
        return all.isEmpty ? nil : "(?:" + all.joined(separator: "|") + ")"
    }
    private static func same(_ text: String) -> String { text.replacingOccurrences(of: "下さ", with: "くださ") }
    private static func cut(_ pattern: String, _ text: String, _ new: String = "") -> String {
        text.replacingOccurrences(of: pattern, with: new, options: [.regularExpression, .caseInsensitive])
    }

    /// 人から届いたメールが求めていること。迷ったら、出欠・日程、出す・送る、返事を書く、読むだけ、の順に選ぶ。
    func task(_ subject: String, _ text: String) -> MailGroup {
        // 返信の件名は、前のメールのもの。
        let title = GroupBook.matches(Self.replied, subject) ? "" : Self.same(subject)
        func clean(_ s: String) -> String {
            var s = Self.cut("https?://\\S+", Self.same(s))
            if let ignore = Self.any(words.ignores) { s = Self.cut(ignore + "(?:ませ|ますよう[^。\\n]*)?", s) }
            return Self.cut(Self.notNeeded + "|" + GroupBook.courtesies, s)
        }
        let body = clean(GroupBook.own(text)), all = clean(title) + "\n\n" + body
        let has = { (pattern: String) in GroupBook.matches(pattern, all) }

        if let topic = Self.any(words.topics) {
            let run = "[^。！!？?]", spoken = Self.cut("\\n\\s*\\n", all, "。")
            let near = ["\(topic)\(run){0,40}?\(Self.asking)", "\(topic)\(run){0,40}[。！!\\s]+\(run){0,25}?\(Self.answer)", "\(Self.answer)\(run){0,20}?\(topic)"]
            if near.contains(where: { GroupBook.matches($0, spoken) }) { return .attend }
            // 件名が出欠や日程のことなら、本文の初めの方で返事を求めていればよい。
            if GroupBook.matches(topic, title), GroupBook.matches(Self.answer, String(body.prefix(120))) { return .attend }
        }
        if let deed = Self.any(words.deeds), has(deed + Self.theirs + Self.joint + Self.please) { return .submit }
        if let deadline = Self.any(words.deadlines), has(deadline + "(?!まし|ます)") { return .submit }
        if has("までに?[、\\s]*(?:どうぞ|何卒)?(?:よろしく|宜しく)?[、\\s]*お願い|\\bplease (?:submit|send|sign|return|fill|complete)\\b") { return .submit }
        return has(Self.answer) || GroupBook.matches(GroupBook.requests, Self.cut(GroupBook.greetings, all)) ? .reply : .check
    }
}
