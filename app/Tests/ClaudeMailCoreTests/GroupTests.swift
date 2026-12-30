import XCTest
@testable import ClaudeMailCore

final class GroupTests: XCTestCase {
    private let me = "me@example.com"

    private func mail(_ from: String, _ subject: String, _ text: String = "", id: String = "1", cc: Bool = false, labels: Set<String> = ["INBOX"], list: Bool = false) -> MailMessage {
        MailMessage(id: id, from: MailAddress.parse(from)[0], to: cc ? "x@example.com" : me, cc: cc ? me : "", bcc: "", replyTo: "", subject: subject, date: Date(), labels: labels,
                    messageID: "", references: "", text: text, html: nil, attachments: [], inlineImages: [], bulk: list)
    }
    private func thread(_ m: MailMessage...) -> MailThread { MailThread(account: me, threadID: "t", historyID: "", snippet: "", messages: m) }
    private func group(_ m: MailMessage..., known: Bool = false) -> MailGroup {
        GroupBook().group(MailThread(account: me, threadID: "t", historyID: "", snippet: "", messages: m), known: { _ in known })
    }

    func testKinds() {
        XCTAssertEqual(group(mail("田中 <tanaka@example.org>", "打ち合わせ", "来週は空いていますか。")), .reply)
        XCTAssertEqual(group(mail("田中 <tanaka@example.org>", "Re: 打ち合わせ", "了解です。よろしくお願いします。")), .check)
        XCTAssertEqual(group(mail("店 <order@shop.example>", "ご注文の確認", "ご確認ください。"), known: false), .notice)
        XCTAssertEqual(group(mail("店 <hello@shop.example>", "ご注文ありがとうございます：ご注文番号 12", list: true)), .notice)
        XCTAssertEqual(group(mail("店 <hello@shop.example>", "冬のセール", list: true)), .broadcast)
        XCTAssertEqual(group(mail("Repo <notifications@code.example>", "[app] Run failed", labels: ["INBOX", "CATEGORY_UPDATES"], list: true)), .notice)
        XCTAssertEqual(group(mail("店 <notifications@shop.example>", "冬のセール", labels: ["INBOX", "CATEGORY_PROMOTIONS"], list: true)), .broadcast)
        XCTAssertEqual(group(mail("友だち <a@sns.example>", "新しいコメント", labels: ["INBOX", "CATEGORY_SOCIAL"], list: true)), .notice)
        XCTAssertEqual(group(mail("PTA <pta@example.org>", "次の集まり", "出られますか？", list: true), known: true), .reply)
        XCTAssertEqual(group(mail("田中 <tanaka@example.org>", "招待: 会議 @ 1月8日")), .reply)
        XCTAssertEqual(group(mail("田中 <tanaka@example.org>", "相談", "どうしますか？", cc: true)), .check, "Cc だけなら返事は求められていない")
    }

    func testRepliedAndNextMail() {
        let ask = mail("田中 <tanaka@example.org>", "相談", "どうしますか？"), mine = mail(me, "Re: 相談", "どうでしょう？", id: "2")
        XCTAssertEqual(group(ask, mine), .check)
        XCTAssertEqual(group(ask, mine, mail("田中 <tanaka@example.org>", "Re: 相談", "時間を教えて", id: "3")), .reply)
    }

    func testAsks() {
        for text in ["ご都合はいかがですか", "1月8日までに、ご希望の日をお知らせください。", "写真を送ってもらえる？", "Could you check this?", "資料をお願いできますか"] { XCTAssertTrue(GroupBook.asks(text), text) }
        for text in ["了解です", "どうぞよろしくお願いいたします。", "寒いのでご自愛ください。", "ご不明な点がございましたら、お問い合わせください。", "https://example.com/?a=1", "承知しました。\n\n2026年12月1日(火) 田中:\n> いつがいいですか？",
                     "届きました。\n--\n田中\nご意見をお聞かせください"] { XCTAssertFalse(GroupBook.asks(text), text) }
    }

    func testTeach() throws {
        var book = GroupBook()
        let no: (String) -> Bool = { _ in false }
        let first = thread(mail("田中 <tanaka@example.org>", "相談", "どうしますか？")), next = thread(mail("田中 <tanaka@example.org>", "別件", "どうしますか？", id: "9"))
        book.teach(first, .check)
        XCTAssertEqual(book.group(first, known: no), .check)
        XCTAssertEqual(book.group(next, known: no), .reply, "要返信と要確認は、そのメールだけに効く")
        book.teach(first, .broadcast)
        XCTAssertEqual(book.group(next, known: no), .broadcast, "お知らせと配信は、差出人を覚える")
        book.teach(first, .reply)
        XCTAssertEqual(book.group(first, known: no), .reply)
        XCTAssertEqual(book.group(next, known: no), .reply, "人からのメールに戻る")
        XCTAssertEqual(try JSONDecoder().decode(GroupBook.self, from: JSONEncoder().encode(book)), book)
        XCTAssertTrue(book.wantsBody(next, known: no))
        book.read(next, invite: false)
        XCTAssertFalse(book.wantsBody(next, known: no))
        XCTAssertEqual(book.group(next, known: no), .check)
    }
}
