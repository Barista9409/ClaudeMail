import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import ClaudeMailCore

/// 手元の偽 Google（test/fake-google.mjs）を相手に、ログインから送信までを通す。
final class GoogleTests: XCTestCase {
    private var server: Process!
    private var base: URL!
    private let client = OAuthClient(id: "test-id", secret: "test-secret")

    override func setUpWithError() throws {
        server = Process()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        server.arguments = ["node", URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../test/fake-google.mjs").standardized.path]
        let out = Pipe()
        server.standardOutput = out
        try server.run()
        let port = String(decoding: out.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        base = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)"))
    }
    override func tearDown() { server.terminate() }

    private func signIn(settings: Bool = false, hint: String? = nil) async throws -> GoogleSession {
        let endpoints = GoogleEndpoints(testServer: base)
        let listener = try LoopbackListener()
        let flow = OAuthSignIn(client: client, endpoints: endpoints, port: listener.port, settings: settings, hint: hint)
        async let path = listener.wait(seconds: 10)
        _ = try await URLSession.shared.data(from: flow.url)
        let tokens = try await flow.finish(callback: try await path)
        return GoogleSession(client: client, refreshToken: tokens.refresh!, tokens: tokens, endpoints: endpoints)
    }

    private func debug() async throws -> [[String: Any]] {
        let (data, _) = try await URLSession.shared.data(from: base.appendingPathComponent("debug"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
    }

    func testMail() async throws {
        let session = try await signIn()
        let address = try await GmailAPI.address(of: session)
        XCTAssertEqual(address, "hana@example.com")
        let gmail = GmailAPI(session: session, account: address)
        let name = try await gmail.sender().name
        XCTAssertEqual(name, "はな")
        let labels = try await gmail.labels()
        XCTAssertEqual(labels.first { $0.id == "INBOX" }?.unread, 1)
        XCTAssertEqual(labels.filter(\.isUser).count, 3)

        let inbox = try await gmail.list(.system("INBOX"), query: "", page: nil)
        XCTAssertEqual(inbox.threads.map(\.threadID), ["wallpaper", "news", "trip"])
        XCTAssertEqual(inbox.threads[1].people(outgoing: false), "市立図書館, 本館")
        let found = try await gmail.list(.all, query: "図書館", page: nil)
        XCTAssertEqual(found.threads.map(\.threadID), ["news"])
        let archive = try await gmail.list(.archive, query: "", page: nil)
        XCTAssertEqual(archive.threads.map(\.subject), ["保険の更新のお知らせ"])
        let spam = try await gmail.list(.system("SPAM"), query: "", page: nil)
        XCTAssertEqual(spam.threads.count, 1)

        let news = try await gmail.thread("news")
        XCTAssertTrue(news.messages[0].text.contains("受け取り期限は1月6日（水）です。"))
        XCTAssertFalse(news.messages[0].text.contains("だめ"))
        let wall = try await gmail.thread("wallpaper")
        let file = try XCTUnwrap(wall.messages[0].attachments.first)
        XCTAssertEqual(file.name, "見積書.pdf")
        let bytes = try await gmail.attachment(message: file.messageID, id: file.attachmentID)
        XCTAssertEqual(bytes.count, 70)

        try await gmail.modify("wallpaper", add: ["STARRED"], remove: ["UNREAD", "INBOX"])
        let after = try await gmail.thread("wallpaper")
        XCTAssertTrue(after.starred && !after.unread)
        try await gmail.trash("trip")
        let left = try await gmail.list(.system("INBOX"), query: "", page: nil)
        XCTAssertEqual(left.threads.map(\.threadID), ["news"])

        // 下書きを保存し、直し、送る。大きな添付は別の送り方になる。
        var mail = Outgoing(.reply, to: wall.messages[0], in: wall)
        mail.draft = Draft(text: "22日でお願いします。")
        let id = try await gmail.saveDraft(mail.mime(senderName: name, final: false), thread: mail.threadID, id: nil)
        mail.files = [OutgoingFile(name: "図.bin", type: "application/octet-stream", data: Data(count: 4_000_000))]
        let same = try await gmail.saveDraft(mail.mime(senderName: name, final: true), thread: mail.threadID, id: id)
        XCTAssertEqual(id, same)
        let withDraft = try await gmail.thread("wallpaper")
        let draftMessage = try XCTUnwrap(withDraft.messages.first(where: \.isDraft))
        let foundID = try await gmail.draftID(message: draftMessage.id)
        XCTAssertEqual(foundID, id)
        XCTAssertEqual(draftMessage.to, "みどり内装 高橋 <midori@example.net>")
        try await gmail.sendDraft(id)
        let user = try await debug()[0]
        XCTAssertEqual((user["sent"] as? [Any])?.count, 1)
        XCTAssertEqual((user["drafts"] as? [Any])?.count, 0)
        let sent = try await gmail.thread("wallpaper")
        XCTAssertTrue(sent.messages.last!.text.contains("> いつもお世話に"))
    }

    /// 飾りと画像の付いた文を保存し、読み戻しても崩れない。
    func testRichDraftRoundTrip() async throws {
        let gmail = GmailAPI(session: try await signIn(), account: "hana@example.com")
        let sender = try await gmail.sender()
        XCTAssertTrue(sender.signature.contains("電話は夕方に"))
        var mail = Outgoing(account: "hana@example.com")
        mail.to = "b@example.com"
        mail.signature = sender.signature
        let text = "太字と赤\n<b> & リンク\n\u{FFFC}", styles = [
            DraftStyle(range: NSRange(location: 0, length: 2), bold: true), DraftStyle(range: NSRange(location: 3, length: 1), italic: true, underline: true, color: "#B3261E"),
            DraftStyle(range: NSRange(location: 11, length: 3), link: "https://example.com/?a=1&b=2"), DraftStyle(range: NSRange(location: 15, length: 1), image: "pic@cm")]
        mail.draft = Draft(text: text, styles: styles, images: ["pic@cm": DraftImage(type: "image/png", data: Data([1, 2, 3]))])
        _ = try await gmail.saveDraft(mail.mime(senderName: "", final: false), thread: nil, id: nil)
        let key = try await gmail.list(.system("DRAFT"), query: "", page: nil).threads[0].threadID
        let thread = try await gmail.thread(key)
        let back = Outgoing(resuming: thread.messages[0], in: thread)
        XCTAssertEqual(back.draft.text, text)
        XCTAssertEqual(back.draft.styles, styles)
        XCTAssertEqual(thread.messages[0].inlineImages.map(\.contentID), ["pic@cm"])
        XCTAssertFalse(thread.messages[0].html!.contains("夕方"), "署名は送るときに付ける")
        let final = String(decoding: mail.mime(senderName: "", final: true), as: UTF8.self)
        XCTAssertTrue(final.contains("multipart/related") && final.contains("multipart/alternative"))
    }

    func testLabelsContactsAndNews() async throws {
        let gmail = GmailAPI(session: try await signIn(), account: "hana@example.com")
        try await gmail.createLabel("家計")
        let made = try await gmail.labels().first { $0.name == "家計" }
        try await gmail.renameLabel(try XCTUnwrap(made?.id), to: "お金")
        let names = try await gmail.labels().map(\.name)
        XCTAssertTrue(names.contains("お金") && !names.contains("家計"))

        var book = ContactBook()
        for s in try await gmail.sentRecipients(skipping: book.scanned) { book.addSent(id: s.id, recipients: s.to, date: s.date, account: gmail.account) }
        XCTAssertEqual(book.suggest("club@example.or").count, 0, "打ち終えた宛先は替えない")
        XCTAssertEqual(book.suggest("a@b.jp, 写真").map(\.completion), ["a@b.jp, 写真クラブ <club@example.org>, "])
        let again = try await gmail.sentRecipients(skipping: book.scanned)
        XCTAssertTrue(again.isEmpty)

        let (now, new) = try await gmail.unread(known: [:])
        XCTAssertEqual(new.map(\.threadID), ["wallpaper"])
        let next = try await gmail.unread(known: now)
        XCTAssertTrue(next.new.isEmpty)
        let news = try await gmail.thread("news")
        XCTAssertEqual(news.messages[0].unsubscribe, .mail(to: "stop@example.org", subject: "stop"))
    }

    /// 振り分けと自動返信は、追加の許可があるときだけ変えられる。
    func testMailSettings() async throws {
        let plain = GmailAPI(session: try await signIn(), account: "hana@example.com")
        let old = try await plain.filters()
        XCTAssertEqual(old[0].condition, "差出人：library@example.org")
        XCTAssertEqual(old[0].effect([]), "スターを付ける、迷惑メールにしない")
        do { try await plain.deleteFilter("f1"); XCTFail() } catch let e as GoogleError { XCTAssertEqual(e.kind, .needsPermission) }
        let gmail = GmailAPI(session: try await signIn(settings: true, hint: "hana@example.com"), account: "hana@example.com")
        try await gmail.createFilter(MailFilter(criteria: .init(subject: "請求"), action: .init(add: ["Label_1"], remove: ["INBOX"])))
        try await gmail.deleteFilter("f1")
        let left = try await gmail.filters()
        XCTAssertEqual(left.map(\.condition), ["件名：請求"])
        var a = try await gmail.autoReply()
        XCTAssertFalse(a.on)
        (a.on, a.subject, a.body, a.start) = (true, "不在です", "戻ったら返事をします。", Date(timeIntervalSince1970: 1_800_000_000))
        try await gmail.setAutoReply(a)
        let saved = try await gmail.autoReply()
        XCTAssertEqual(saved, a)
    }

    func testInvite() async throws {
        let session = try await signIn(hint: "hana@work.example")
        let thread = try await GmailAPI(session: session, account: "hana@work.example").thread("invite")
        let invite = try XCTUnwrap(thread.messages[0].invite)
        XCTAssertEqual([invite.title, invite.place, invite.organizer], ["新年の顔合わせ", "会議室A, 3階", "営業部 小林"])
        XCTAssertEqual(invite.end.timeIntervalSince(invite.start), 3600)
        let api = CalendarAPI(session: session, account: "hana@work.example")
        let before = try await api.answer(to: invite.uid)
        XCTAssertNil(before)
        try await api.answer(.accepted, to: invite.uid)
        let after = try await api.answer(to: invite.uid)
        XCTAssertEqual(after, .accepted)
        let events = try await debug()[1]["events"] as? [String: [[String: Any]]]
        XCTAssertEqual((events?["hana@work.example"]?[0]["attendees"] as? [[String: Any]])?.count, 2, "ほかの参加者は消えない")
    }

    func testCalendar() async throws {
        let session = try await signIn()
        let api = CalendarAPI(session: session, account: "hana@example.com")
        let calendars = try await api.calendars()
        XCTAssertEqual(calendars.map(\.canEdit), [true, true, false])
        let c = Calendar.current
        let today = c.startOfDay(for: Date())
        let from = c.date(byAdding: .day, value: -7, to: today)!, to = c.date(byAdding: .day, value: 14, to: today)!

        var trip = try await api.list(calendars[1], from: from, to: to).first { $0.title == "帰省" }!
        XCTAssertTrue(trip.allDay)
        XCTAssertEqual(c.dateComponents([.day], from: trip.start, to: trip.end).day, 3)
        let old = trip
        trip.allDay = false
        trip.start = c.date(byAdding: .hour, value: 9, to: old.start)!
        trip.end = trip.start.addingTimeInterval(3600)
        try await api.update(old, to: trip, series: false, notify: false, in: calendars[1])
        let changed = try await api.list(calendars[1], from: from, to: to).first { $0.title == "帰省" }!
        XCTAssertEqual(changed, trip)

        // 繰り返し：1 回だけ変えても、ほかは変わらない。すべての変更では日付を動かさない。
        let lessons = try await api.list(calendars[1], from: from, to: to).filter { $0.title == "ピアノ" }
        XCTAssertGreaterThanOrEqual(lessons.count, 2)
        var one = lessons[0]
        one.title = "ピアノ（振替）"
        try await api.update(lessons[0], to: one, series: false, notify: false, in: calendars[1])
        var all = lessons[1]
        all.start = all.start.addingTimeInterval(3600)
        all.end = all.end.addingTimeInterval(5400)
        try await api.update(lessons[1], to: all, series: true, notify: false, in: calendars[1])
        let result = try await api.list(calendars[1], from: from, to: to)
        XCTAssertEqual(result.filter { $0.title == "ピアノ（振替）" }.count, 1)
        XCTAssertEqual(result.first { $0.eventID == lessons[1].eventID }?.start, all.start)
        XCTAssertEqual(result.first { $0.eventID == lessons[1].eventID }?.end, all.end)

        let new = CalendarEvent(calendar: calendars[0].id, eventID: "", title: "散歩", start: today, end: c.date(byAdding: .day, value: 1, to: today)!, allDay: true)
        try await api.create(new, repeats: .none, in: calendars[0])
        let made = try await api.list(calendars[0], from: from, to: to).first { $0.title == "散歩" }!
        XCTAssertEqual(made.start, today)
        try await api.delete(made, series: false, notify: false, in: calendars[0])
        let gone = try await api.list(calendars[0], from: from, to: to).contains { $0.title == "散歩" }
        XCTAssertFalse(gone)
    }

    func testExpiredSignIn() async throws {
        let session = GoogleSession(client: client, refreshToken: "revoked", endpoints: GoogleEndpoints(testServer: base))
        do { _ = try await GmailAPI.address(of: session); XCTFail() } catch { XCTAssertEqual((error as? GoogleError)?.kind, .signInAgain) }
    }

    func testClientFile() throws {
        XCTAssertEqual(try OAuthClient(json: Data(#"{"installed":{"client_id":"a","client_secret":"b"}}"#.utf8)), OAuthClient(id: "a", secret: "b"))
        XCTAssertThrowsError(try OAuthClient(json: Data(#"{"web":{"client_id":"a","client_secret":"b"}}"#.utf8)))
    }
}
