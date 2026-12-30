import XCTest
@testable import ClaudeMailCore

final class MailFormatTests: XCTestCase {
    func testAddresses() {
        let list = MailAddress.parse(#""市立図書館, 本館" <l@example.org>, b@example.com; はな <h@example.com>"#)
        XCTAssertEqual(list, [MailAddress(name: "市立図書館, 本館", email: "l@example.org"), MailAddress(email: "b@example.com"), MailAddress(name: "はな", email: "h@example.com")])
        XCTAssertEqual(MailAddress.parse(list.map(\.full).joined(separator: ", ")), list)
        XCTAssertTrue(list.allSatisfy(\.isValid))
        for bad in ["a", "a@b", "a b@example.com", "@example.com"] { XCTAssertFalse(MailAddress(email: bad).isValid, bad) }
    }

    func testHTMLToText() {
        let html = "<style>p{}</style><p>1行目<br>2行目 &amp; &#12316;</p><script>x</script><ul><li>項目</li></ul>"
        XCTAssertEqual(HTMLText.plain(html), "1行目\n2行目 & 〜\n\n・項目")
        XCTAssertEqual(HTMLText.decodeEntities("a & b &unknown; &lt;"), "a & b &unknown; <")
    }

    func testReplyAndForward() {
        let t = sample("一\n\n二")
        let all = Outgoing(.replyAll, to: t.messages[0], in: t)
        XCTAssertEqual(all.to, "A <a@example.com>")
        XCTAssertEqual(all.cc, "\"田中, 花\" <b@example.com>")
        XCTAssertEqual(all.subject, "Re: 件名")
        XCTAssertTrue(all.quote.hasSuffix("> 一\n>\n> 二"))
        XCTAssertEqual(all.references, "<x@example.com>")
        let f = Outgoing(.forward, to: t.messages[0], in: t)
        XCTAssertNil(f.threadID)
        XCTAssertNotNil(f.problem)
    }

    func testUnsubscribeAndAllDayInvite() {
        XCTAssertEqual(Unsubscribe(header: "<https://a.example/u?x=1>, <mailto:u@a.example>", post: "List-Unsubscribe=One-Click"), .oneClick(URL(string: "https://a.example/u?x=1")!))
        XCTAssertEqual(Unsubscribe(header: "<https://a.example/u>", post: ""), .page(URL(string: "https://a.example/u")!))
        XCTAssertNil(Unsubscribe(header: "<http://a.example/u>, <javascript:x>", post: "List-Unsubscribe=One-Click"))
        let ics = "BEGIN:VCALENDAR\r\nMETHOD:REQUEST\r\nBEGIN:VTIMEZONE\r\nBEGIN:STANDARD\r\nDTSTART:19700101T000000\r\nEND:STANDARD\r\nEND:VTIMEZONE\r\nBEGIN:VEVENT\r\nUID:u\r\nDTSTART;VALUE=DATE:20270105\r\nSUMMARY:長い\r\n 題名\r\nBEGIN:VALARM\r\nSUMMARY:x\r\nEND:VALARM\r\nEND:VEVENT\r\nEND:VCALENDAR"
        let i = Invite(ics: ics)
        XCTAssertEqual(i?.title, "長い題名")
        XCTAssertEqual(i?.allDay, true)
        XCTAssertNil(Invite(ics: ics.replacingOccurrences(of: "REQUEST", with: "REPLY")))
    }

    func testClaudeKeepsImages() {
        var d = Draft(text: "前\n\u{FFFC}", styles: [DraftStyle(range: NSRange(location: 2, length: 1), image: "a")], images: ["a": DraftImage(type: "image/png", data: Data())])
        d.insertFromClaude("新しい文")
        XCTAssertEqual(d.plain, "新しい文\n［画像］")
        XCTAssertEqual(d.styles, [DraftStyle(range: NSRange(location: 5, length: 1), image: "a")])
        d.restore()
        XCTAssertEqual(d.text, "前\n\u{FFFC}")
    }

    /// 別の実装（Python の email）で読み、文字と添付が崩れないことを確かめる。
    func testMIMEReadByPython() throws {
        var o = Outgoing(account: "me@example.com")
        o.to = "\"田中, 花\" <b@example.com>, Bob <c@example.com>"
        o.subject = "年明けの打ち合わせについて、日程と場所と議題のご相談です（長い件名😀）\r\nBcc: evil@example.com"
        o.draft = Draft(text: "本文です。\n二行目😀")
        o.quote = "> 引用"
        o.references = "<1@example.com> <2@example.com>"
        o.files = [OutgoingFile(name: "見積書 (1).pdf", type: "application/pdf", data: Data((0..<300).map { UInt8($0 % 256) }))]
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("cm-\(UUID().uuidString).eml")
        try o.mime(senderName: "はな", final: true).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let script = """
        import sys, email, email.policy
        m = email.message_from_bytes(open(sys.argv[1],'rb').read(), policy=email.policy.default)
        assert [(a.display_name, a.addr_spec) for a in m['To'].addresses] == [('田中, 花','b@example.com'),('Bob','c@example.com')], m['To']
        assert m['From'].addresses[0].display_name == 'はな'
        assert m['Subject'] == '年明けの打ち合わせについて、日程と場所と議題のご相談です（長い件名😀） Bcc: evil@example.com', m['Subject']
        assert m['Bcc'] is None
        assert m.get_body().get_content().replace('\\r\\n','\\n').strip() == '本文です。\\n二行目😀\\n\\n> 引用', m.get_body().get_content()
        a = list(m.iter_attachments())
        assert len(a) == 1 and a[0].get_filename() == '見積書 (1).pdf', a[0].get_filename()
        assert a[0].get_content() == bytes(i % 256 for i in range(300))
        assert max(len(l) for l in open(sys.argv[1],'rb').read().split(b'\\r\\n')) < 200
        """
        // 引数で渡すと、Mac が濁点を分けてしまい比べられない。ファイルで渡す。
        let check = file.appendingPathExtension("py")
        try Data(script.utf8).write(to: check)
        defer { try? FileManager.default.removeItem(at: check) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["python3", check.path, file.path]
        try p.run()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0)
    }

    func testMergeHidesUnsettledTail() {
        func t(_ id: String, _ s: Double) -> MailThread { var x = sample(id: id); x.messages[0].date = Date(timeIntervalSince1970: s); return x }
        let ids = { (l: [MailThread]) in l.map(\.threadID) }
        XCTAssertEqual(ids(ThreadMerge.merge([([t("a", 9), t("b", 5)], true), ([t("c", 7), t("d", 1)], false)])), ["a", "c", "b"])
        XCTAssertEqual(ids(ThreadMerge.merge([([t("a", 9)], false), ([t("d", 1)], false)])), ["a", "d"])
    }

    func testOverlappingEvents() {
        func e(_ id: String, _ a: Double, _ b: Double) -> CalendarEvent {
            CalendarEvent(calendar: "c", eventID: id, title: id, start: Date(timeIntervalSince1970: a * 3600), end: Date(timeIntervalSince1970: b * 3600), allDay: false)
        }
        let slots = DayLayout.place([e("a", 10, 11), e("b", 10.5, 12), e("c", 11, 12), e("d", 13, 14)])
        XCTAssertEqual(slots.map { "\($0.event.eventID)\($0.column)/\($0.columns)" }, ["a0/2", "b1/2", "c0/2", "d0/1"])
    }
}
