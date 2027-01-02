import XCTest
@testable import ClaudeMailCore

/// 「すること」での分け方と、差出人の決まり。
final class TaskTests: XCTestCase {
    private let me = "me@example.com"
    private let no: (String) -> Bool = { _ in false }

    private func thread(_ from: String, _ subject: String, _ text: String = "", id: String = "1", cc: Bool = false, labels: Set<String> = ["INBOX"], list: Bool = false) -> MailThread {
        let m = MailMessage(id: id, from: MailAddress.parse(from)[0], to: cc ? "x@example.com" : me, cc: cc ? me : "", bcc: "", replyTo: "", subject: subject, date: Date(), labels: labels,
                            messageID: "", references: "", text: text, html: nil, attachments: [], inlineImages: [], bulk: list)
        return MailThread(account: me, threadID: "t\(id)", historyID: "", snippet: "", messages: [m])
    }

    func testTasks() {
        let cases: [(MailGroup, String, String)] = [
            (.attend, "新年会", "新年会の出欠を、10日までにご返信ください。"),
            (.attend, "新年会", "新年会の出欠をとります。金曜までにご回答をお願いします。"),
            (.attend, "打ち合わせ", "来週の火曜は空いていますか。"),
            (.attend, "打ち合わせ", "ご都合はいかがでしょうか"),
            (.attend, "打ち合わせ", "候補日を\nお知らせ下さい。"),
            (.attend, "忘年会の出欠", "お世話になっております。\n田中です。\n10日までにご返信ください。"),
            (.attend, "食事会", "参加できますか？ 参加費の申込書もご提出ください。"),
            (.attend, "食事会", "欠席の場合のみご連絡ください。出席なら返信は不要です。"),
            (.attend, "Lunch", "Are you available on Friday?"),
            (.submit, "書類", "申込書を5日までにご提出ください。"),
            (.submit, "書類", "ご提出のほど、よろしくお願いいたします。"),
            (.submit, "アンケート", "アンケートにご回答いただけますと幸いです。"),
            (.submit, "写真", "この前の写真を送ってもらえる？"),
            (.submit, "資料", "資料をお送りいただけますか。"),
            (.submit, "精算", "締め切りは5日です。"),
            (.submit, "精算", "5日までにお願いします。"),
            (.submit, "契約書", "ご確認の上、ご署名をお願いいたします。"),
            (.reply, "相談", "この案でどう思いますか？"),
            (.reply, "相談", "ご意見をお聞かせください。"),
            (.reply, "相談", "ご返信をお待ちしております。"),
            (.reply, "資料", "資料をお送りしますので、ご意見をください。"),
            (.check, "日程のお知らせ", "日程は下のとおりです。1月20日、会議室で行います。"),
            (.check, "出欠", "出欠の回答ありがとうございました。"),
            (.check, "資料", "資料をお送りします。ご覧ください。"),
            (.check, "工事", "足元にご注意ください。しばらくお待ちくださいますようお願いいたします。"),
            (.check, "工事", "明日、提出します。よろしくお願いいたします。"),
            (.check, "受付", "申込は締め切りました。"),
            (.check, "連絡", "返信は不要です。"),
            (.check, "Re: 出欠をご返信ください", "了解です。"),
            (.check, "[club 12] Re: 申込書をご提出ください", "ありがとうございます。"),
            (.check, "資料", "届きました。\n\n2026年12月1日(火) 田中:\n> 出欠をご返信ください"),
        ]
        let style = TaskStyle()
        for (want, subject, text) in cases { XCTAssertEqual(style.task(subject, text), want, "\(subject)／\(text)") }
    }

    func testOnAndOff() {
        var book = GroupBook()
        let party = thread("田中 <tanaka@example.org>", "新年会", "出欠をご返信ください。"), form = thread("佐藤 <sato@example.org>", "書類", "申込書をご提出ください。", id: "2")
        let sale = thread("店 <hello@shop.example>", "冬のセール", "参加できますか？", id: "3", list: true)
        XCTAssertEqual([party, form, sale].map { book.group($0, known: no) }, [.reply, .reply, .broadcast])
        XCTAssertEqual(book.order.map(book.name), ["要返信", "要確認", "お知らせ", "配信"])
        book.read(party, invite: nil)
        book.byTask = true
        XCTAssertEqual([party, form, sale].map { book.group($0, known: no) }, [.attend, .submit, .broadcast])
        XCTAssertEqual(book.order.map(book.name), ["出欠・日程を答える", "出す・送る", "返事を書く", "読むだけ", "お知らせ", "配信"])
        XCTAssertEqual(book.group(thread("田中 <tanaka@example.org>", "新年会", "出欠をご返信ください。", cc: true), known: no), .check, "Cc だけなら、読むだけ")
        XCTAssertEqual(book.group(thread("田中 <tanaka@example.org>", "招待: 会議 @ 1月8日", id: "4"), known: no), .attend)
        // 直したのは、そのメールだけ。
        book.teach(party, .submit)
        XCTAssertEqual(book.group(party, known: no), .submit)
        XCTAssertEqual(book.group(thread("田中 <tanaka@example.org>", "会食", "出欠をご返信ください。", id: "5"), known: no), .attend)
        XCTAssertTrue(book.rules.isEmpty)
        book.byTask = false
        XCTAssertEqual(book.group(party, known: no), .reply, "切れば、今までの 4 つに戻る")
    }

    /// オンにした後と、言葉を変えた後は、本文を読み直す。
    func testReadsAgain() throws {
        // 前の版で読んだ結果には、返事が要るかどうかしかない。
        let old = #"{"senders":{"news@shop.example":"broadcast"},"pins":{"me@example.com/7":"reply"},"asks":{"me@example.com/1":true}}"#
        var book = try JSONDecoder().decode(GroupBook.self, from: Data(old.utf8))
        XCTAssertEqual(book.rules, [.init(id: "news@shop.example", place: .broadcast)], "覚えた差出人が消えた")
        XCTAssertFalse(book.byTask || book.rulesOn || book.flagsOn)
        let t = thread("田中 <tanaka@example.org>", "相談", "集まれる？")
        XCTAssertFalse(book.wantsBody(t, known: no))
        book.byTask = true
        XCTAssertTrue(book.wantsBody(t, known: no))
        book.read(t, invite: nil)
        XCTAssertFalse(book.wantsBody(t, known: no))
        XCTAssertEqual(book.group(t, known: no), .reply)
        var style = book.style
        style.names["attend"] = "予定"
        style.step(.attend, 1)
        book.setStyle(style)
        XCTAssertFalse(book.wantsBody(t, known: no), "名前と順番だけなら、読み直さない")
        XCTAssertEqual(book.order.prefix(2).map(book.name), ["出す・送る", "予定"])
        style.words.topics.append("集まれ")
        book.setStyle(style)
        XCTAssertTrue(book.wantsBody(t, known: no))
        XCTAssertEqual(book.group(t, known: no), .attend)
        book.setRule("@example.org", .notice)
        book.flagLabels = ["me@example.com": ["todo": "L1"]]
        XCTAssertEqual(try JSONDecoder().decode(GroupBook.self, from: JSONEncoder().encode(book)), book)
        // 知らない名前が混ざっていても、ほかは残す。
        let odd = #"{"senders":{"a@x.example":"future","b@x.example":"notice"},"style":{"order":["check","future"]}}"#
        let read = try JSONDecoder().decode(GroupBook.self, from: Data(odd.utf8))
        XCTAssertEqual(read.rules.map(\.id), ["b@x.example"])
        XCTAssertEqual(read.style.order, [.check, .attend, .submit, .reply, .notice, .broadcast])
        style.words.topics = []
        XCTAssertEqual(style.task("新年会", "出欠をご返信ください。"), .reply, "言葉を空にしても動く")
    }

    func testRules() {
        var book = GroupBook()
        let all = thread("学務 <info@cs.example.ac.jp>", "休講", "明日は休講です。", labels: ["INBOX", "CATEGORY_FORUMS"], list: true)
        XCTAssertEqual(book.group(all, known: no), .broadcast)
        book.setRule("@example.ac.jp", .check)
        XCTAssertEqual(book.group(all, known: no), .broadcast, "切ってあれば効かない")
        book.rulesOn = true
        XCTAssertEqual(book.group(all, known: no), .check, "一斉メールも、人からのメールとして分ける")
        XCTAssertEqual(book.group(thread("x <x@badexample.ac.jp>", "号外", list: true), known: no), .broadcast, "後ろの文字が同じだけの、別の所")
        // 細かい方、差出人、そのメールの順に強い。
        book.setRule("@cs.example.ac.jp", .notice)
        XCTAssertEqual(book.group(all, known: no), .notice)
        book.setRule("info@cs.example.ac.jp", .broadcast)
        XCTAssertEqual(book.group(all, known: no), .broadcast)
        let before = book
        book.teach(all, .reply)
        XCTAssertEqual(book.group(all, known: no), .reply)
        book.setRule("@other.example", .notice)
        book.undo([all], to: before)
        XCTAssertEqual(book.group(all, known: no), .broadcast)
        XCTAssertEqual(book.rule("@other.example"), .notice, "その間に足した決まりは残す")
        book.setRule("info@cs.example.ac.jp", nil)
        XCTAssertEqual(book.group(all, known: no), .notice)
        XCTAssertEqual(["@Example.ac.jp", " example.ac.jp", "*.example.ac.jp", "＠example.ac.jp", "Taro <Taro@Example.org>", "example", "@", "a b.example", "@x..example", ""].map(GroupBook.ruleID),
                       ["@example.ac.jp", "@example.ac.jp", "@example.ac.jp", "@example.ac.jp", "taro@example.org", nil, nil, nil, nil, nil])
    }

    func testFlagWatch() {
        let ids: [MailFlag: String] = [.todo: "L1", .waiting: "L2"]
        typealias Step = MailChanges.Step
        func lowered(_ steps: [Step], _ messages: [(String, String, Set<String>)]) -> Set<String> {
            let changes = MailChanges(steps: steps.map { ("1", $0) }, latest: "2"), watch = FlagWatch(changes, account: me, ids: ids)
            let t = MailThread(account: me, threadID: "t", historyID: "", snippet: "", messages: messages.map { id, from, labels in
                var m = thread(from, "件名", id: id, labels: labels).messages[0]
                m.id = id
                return m
            })
            return watch.threads.contains("t") && watch.knows(t) ? watch.lowered(t) : []
        }
        let out = Step.labels(thread: "t", message: "1", add: [], remove: ["INBOX"]), back = Step.labels(thread: "t", message: "1", add: ["INBOX"], remove: [])
        let raise = Step.labels(thread: "t", message: "1", add: ["L2"], remove: []), new = Step.arrived(thread: "t", message: "2"), you = "a@example.org"
        XCTAssertEqual(lowered([out], [("1", you, ["L1", "L2"])]), ["L1", "L2"])
        XCTAssertEqual(lowered([out], [("1", you, ["L1"])]), ["L1"], "付いていない旗は外さない")
        XCTAssertEqual(lowered([raise], [("1", me, ["SENT", "L2"])]), [], "送信済みだけのメールに付けた旗は残す")
        XCTAssertEqual(lowered([out, back], [("1", you, ["INBOX", "L1"])]), [], "元に戻したもの")
        XCTAssertEqual(lowered([out, raise], [("1", you, ["L1", "L2"])]), ["L1"], "片づけた後で付けた旗は残す")
        XCTAssertEqual(lowered([out], [("1", you, ["L1"]), ("2", you, ["INBOX"])]), [], "まだ受信トレイにある")
        XCTAssertEqual(lowered([new], [("1", me, ["SENT", "L1", "L2"]), ("2", you, ["INBOX"])]), ["L2"], "返事が来たら、返事待ちだけ外す")
        XCTAssertEqual(lowered([new], [("1", me, ["SENT", "L2"]), ("2", me, ["SENT"])]), [], "自分が送ったもの")
        XCTAssertEqual(lowered([new], [("1", me, ["SENT", "L2"]), ("2", you, ["SPAM"])]), [], "迷惑メール")
        XCTAssertEqual(lowered([new, raise], [("1", you, ["INBOX", "L2"]), ("2", you, ["INBOX", "L2"])]), [], "届いた後で付けた")
    }
}
