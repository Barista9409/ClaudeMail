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

        let news = try await gmail.thread("news")
        XCTAssertEqual(news.messages[0].unsubscribe, .mail(to: "stop@example.org", subject: "stop"))
    }

    /// 振り分けと自動返信は、追加の許可があるときだけ変えられる。
    /// 控えがずれて受信トレイに残ったメールを、Gmail と照らし合わせて外す。
    func testStrays() async throws {
        let gmail = GmailAPI(session: try await signIn(), account: "hana@example.com"), inbox = Folder.system("INBOX")
        var store = MailStore()
        store.setTop(inbox, try await gmail.list(inbox, query: "", page: nil))
        var listed = Set(try await gmail.index(inbox, page: nil).ids)
        XCTAssertEqual(store.strays(inbox, listed: listed), [])
        try await gmail.modify("trip", remove: ["INBOX"])
        listed = Set(try await gmail.index(inbox, page: nil).ids)
        XCTAssertEqual(store.strays(inbox, listed: listed), ["trip"])
        let fresh = try await gmail.summary("trip", version: nil)
        store.put(try XCTUnwrap(fresh))
        XCTAssertEqual(store.list(inbox)?.threads.map(\.threadID), ["wallpaper", "news"])
    }

    func testUnreadAndReadAll() async throws {
        let gmail = GmailAPI(session: try await signIn(), account: "hana@example.com")
        func counts() async throws -> [String: Int] { Dictionary(uniqueKeysWithValues: try await gmail.labels().map { ($0.id, $0.unread) }) }
        let before = try await counts()
        XCTAssertEqual(before["INBOX"], 1)
        XCTAssertEqual(before["SPAM"], 1)
        // 迷惑メールの未読は、すべてのメールに数えない。
        XCTAssertEqual(before["#all"], 1)
        XCTAssertEqual(before["#archive"], 0)

        let junk = try await gmail.messages(.system("SPAM"), page: nil)
        XCTAssertEqual(junk.found.map(\.thread), ["spam"])
        XCTAssertNil(junk.next)
        let inbox = try await gmail.unread(.system("INBOX"), page: nil)
        XCTAssertEqual(inbox.found.map(\.thread), ["wallpaper"])
        XCTAssertNil(inbox.next)
        var store = MailStore()
        store.setTop(.system("INBOX"), try await gmail.list(.system("INBOX"), query: "", page: nil))
        try await gmail.setUnread(inbox.found.map(\.id), false)
        store.setUnread(Set(inbox.found.map(\.id)), false)
        XCTAssertFalse(store.threads.values.contains(where: \.unread))
        let after = try await counts()
        XCTAssertEqual(after["INBOX"], 0)
        XCTAssertEqual(after["#all"], 0)
        XCTAssertEqual(after["SPAM"], 1)
        // 元に戻す。
        try await gmail.setUnread(inbox.found.map(\.id), true)
        store.setUnread(Set(inbox.found.map(\.id)), true)
        let back = try await counts()
        XCTAssertEqual(back, before)
        XCTAssertEqual(store.threads["wallpaper"]?.unread, true)
    }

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
        try await api.update(old, to: trip, scope: .one, notify: false, in: calendars[1])
        let changed = try await api.list(calendars[1], from: from, to: to).first { $0.title == "帰省" }!
        XCTAssertEqual(changed, trip)

        // 繰り返し：1 回だけ変えても、ほかは変わらない。すべての変更では日付を動かさない。
        let lessons = try await api.list(calendars[1], from: from, to: to).filter { $0.title == "ピアノ" }
        XCTAssertGreaterThanOrEqual(lessons.count, 2)
        var one = lessons[0]
        one.title = "ピアノ（振替）"
        try await api.update(lessons[0], to: one, scope: .one, notify: false, in: calendars[1])
        var all = lessons[1]
        all.start = all.start.addingTimeInterval(3600)
        all.end = all.end.addingTimeInterval(5400)
        try await api.update(lessons[1], to: all, scope: .all, notify: false, in: calendars[1])
        let result = try await api.list(calendars[1], from: from, to: to)
        XCTAssertEqual(result.filter { $0.title == "ピアノ（振替）" }.count, 1)
        XCTAssertEqual(result.first { $0.eventID == lessons[1].eventID }?.start, all.start)
        XCTAssertEqual(result.first { $0.eventID == lessons[1].eventID }?.end, all.end)

        let new = CalendarEvent(calendar: calendars[0].id, eventID: "", title: "散歩", start: today, end: c.date(byAdding: .day, value: 1, to: today)!, allDay: true)
        try await api.create(new, rule: nil, in: calendars[0])
        let made = try await api.list(calendars[0], from: from, to: to).first { $0.title == "散歩" }!
        XCTAssertEqual(made.start, today)
        try await api.delete(made, scope: .one, notify: false, in: calendars[0])
        let gone = try await api.list(calendars[0], from: from, to: to).contains { $0.title == "散歩" }
        XCTAssertFalse(gone)
    }

    func testRepeatingEvents() async throws {
        let api = CalendarAPI(session: try await signIn(), account: "hana@example.com")
        let calendars = try await api.calendars()
        let (mine, family) = (calendars[0], calendars[1])
        let c = Calendar.current
        let today = c.startOfDay(for: Date())
        let to = c.date(byAdding: .day, value: 70, to: today)!
        func list(_ title: String, _ calendar: CalendarInfo? = nil) async throws -> [CalendarEvent] {
            try await api.list(calendar ?? mine, from: today, to: to).filter { $0.title == title }
        }
        func days(_ list: [CalendarEvent]) -> [Int] { list.map { c.dateComponents([.day], from: today, to: $0.start).day! } }
        func shift(_ e: CalendarEvent, _ days: Int) -> CalendarEvent {
            var e = e
            e.start = c.date(byAdding: .day, value: days, to: e.start)!
            e.end = c.date(byAdding: .day, value: days, to: e.end)!
            return e
        }
        let weekday = c.component(.weekday, from: today)
        let start = c.date(byAdding: .hour, value: 10, to: today)!
        let base = CalendarEvent(calendar: mine.id, eventID: "", title: "体操", start: start, end: start.addingTimeInterval(3600), allDay: false)
        try await api.create(base, rule: Recurrence(.weekly([weekday]), end: .count(6)), in: mine)
        var all = try await list("体操")
        XCTAssertEqual(days(all), [0, 7, 14, 21, 28, 35])
        let read = try await api.rule(of: all[2], in: mine)
        XCTAssertEqual(read, Recurrence(.weekly([weekday]), end: .count(6)))

        // これ以降を 1 日後ろへ。残りの回数と曜日も合わせる。
        try await api.update(all[2], to: shift(all[2], 1), scope: .following, notify: false, in: mine)
        all = try await list("体操")
        XCTAssertEqual(days(all), [0, 7, 15, 22, 29, 36])
        // すべてを 1 日後ろへ。分かれた後の分だけが動く。
        try await api.update(all[3], to: shift(all[3], 1), scope: .all, notify: false, in: mine)
        all = try await list("体操")
        XCTAssertEqual(days(all), [0, 7, 16, 23, 30, 37])
        // 決まりを変える。
        try await api.update(all[2], to: all[2], scope: .all, rule: .set(Recurrence(.daily, end: .count(3))), notify: false, in: mine)
        all = try await list("体操")
        XCTAssertEqual(days(all), [0, 7, 16, 17, 18])
        // これ以降を消す。1 回目から消すと、すべて消える。
        try await api.delete(all[3], scope: .following, notify: false, in: mine)
        try await api.delete(all[0], scope: .following, notify: false, in: mine)
        all = try await list("体操")
        XCTAssertEqual(days(all), [16])

        // 途中から消した繰り返しを、後で「これ以降」で直しても、消した回は戻らない。
        var walk = base
        walk.title = "散歩"
        try await api.create(walk, rule: Recurrence(.weekly([weekday])), in: mine)
        var walks = try await list("散歩")
        try await api.delete(walks[4], scope: .following, notify: false, in: mine)
        var placed = walks[2]
        placed.place = "公園"
        try await api.update(walks[2], to: placed, scope: .following, notify: false, in: mine)
        walks = try await list("散歩")
        XCTAssertEqual(days(walks), [0, 7, 14, 21])

        // 曜日が 2 つの繰り返しで片方を動かしても、1 回目は消えない。
        var swim = base
        swim.title = "水泳"
        try await api.create(swim, rule: Recurrence(.weekly([weekday, (weekday + 1) % 7 + 1])), in: mine)
        var swims = try await list("水泳")
        XCTAssertEqual(days(swims).prefix(4), [0, 2, 7, 9])
        try await api.update(swims[1], to: shift(swims[1], 1), scope: .all, notify: false, in: mine)
        swims = try await list("水泳")
        XCTAssertEqual(days(swims).prefix(4), [0, 3, 7, 10])

        // 1 回だけの予定を繰り返しにし、終日にして、別のカレンダーへ移す。
        try await api.create(base, rule: nil, in: family)
        let one = try await list("体操", family)[0]
        try await api.update(one, to: one, scope: .one, rule: .set(Recurrence(.weekly([weekday]))), notify: false, in: family)
        let many = try await list("体操", family)
        XCTAssertEqual(days(many).prefix(3), [0, 7, 14])
        var allDay = many[1]
        (allDay.allDay, allDay.start) = (true, c.startOfDay(for: many[1].start))
        allDay.end = c.date(byAdding: .day, value: 1, to: allDay.start)!
        try await api.update(many[1], to: allDay, scope: .all, notify: false, in: family)
        let whole = try await list("体操", family)
        XCTAssertTrue(whole.allSatisfy(\.allDay))
        XCTAssertEqual(days(whole).prefix(3), [0, 7, 14])
        try await api.move(whole[0], from: family, to: mine, notify: false)
        let moved = try await list("体操")
        XCTAssertGreaterThan(moved.count, 5)
    }

    func testEventFiles() async throws {
        let session = try await signIn()
        let api = CalendarAPI(session: session, account: "hana@example.com")
        let family = try await api.calendars()[1]
        let c = Calendar.current
        let today = c.startOfDay(for: Date())
        let e = try await api.list(family, from: today, to: c.date(byAdding: .day, value: 7, to: today)!).first { $0.title == "面談" }!
        XCTAssertEqual(e.color, "#D50000")
        XCTAssertEqual(e.allFiles.map(\.title), ["地図.png", "IMG_20261117_182626213_HDR.jpg", "2026-12-25_おたよりのとても長い名前の写真_IMG_20261128_101923804_HDR.jpg"])
        XCTAssertEqual(e.allFiles[1].driveID, "1aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")
        XCTAssertNil(EventFile.driveID(in: "https://drive.google.com/drive/folders/abc"))
        do {
            _ = try await DriveAPI(session: session).info("drive-map-1")
            XCTFail()
        } catch { XCTAssertEqual((error as? GoogleError)?.kind, .needsPermission) }
    }

    /// 同じ版のやり取りは読み直さず、1 分あたりの上限を超える前に待つ。
    private func calls() async throws -> [String] {
        let (data, _) = try await URLSession.shared.data(from: base.appendingPathComponent("debug/calls"))
        return try JSONDecoder().decode([String].self, from: data)
    }

    /// 控えを持ち、変わった分だけをやり取りする。
    func testSync() async throws {
        let gmail = GmailAPI(session: try await signIn(), account: "hana@example.com")
        let inbox = Folder.system("INBOX"), star = Folder.system("STARRED")
        var store = MailStore()
        XCTAssertTrue(store.needsList(inbox))
        store.history = try await gmail.version()
        store.setTop(inbox, try await gmail.list(inbox, query: "", page: nil))
        store.setTop(star, try await gmail.list(star, query: "", page: nil))
        store.setTop(.archive, try await gmail.list(.archive, query: "", page: nil))
        store.labels = try await gmail.labels()
        XCTAssertEqual(store.list(inbox)?.threads.map(\.threadID), ["wallpaper", "news", "trip"])

        func sync() async throws -> [String] {
            let changes = try await gmail.changes(since: store.history!)
            let wanted = store.apply(changes)
            for id in wanted { if let t = try await gmail.summary(id, version: nil) { store.put(t) } else { store.drop(id) } }
            store.history = changes.latest
            return wanted
        }
        _ = try await calls()
        let quiet = try await sync()
        XCTAssertEqual(quiet, [])
        let once = try await calls()
        XCTAssertEqual(once, ["GET history"], "変わっていなければ 1 回だけ尋ねる")

        // ほかの画面で片づけ、スターを付け、新着が届く。
        try await gmail.modify("wallpaper", add: ["STARRED"], remove: ["UNREAD"])
        try await gmail.modify("trip", remove: ["INBOX"])
        _ = try await URLSession.shared.data(from: base.appendingPathComponent("debug/arrive"))
        _ = try await calls()
        let wanted = try await sync()
        XCTAssertEqual(wanted, ["arrived"], "読むのは、新しく届いたものだけ")
        let used = try await calls()
        XCTAssertEqual(used.filter { $0.hasPrefix("GET threads") }, ["GET threads/arrived"])
        XCTAssertEqual(store.list(inbox)?.threads.map(\.threadID), ["arrived", "wallpaper", "news"])
        XCTAssertEqual(store.list(star)?.threads.map(\.threadID), ["wallpaper", "news"])
        XCTAssertEqual(store.list(.archive)?.threads.map(\.threadID), ["trip", "insurance"])
        XCTAssertFalse(store.threads["wallpaper"]!.unread)

        // 数え直すのは、変わったラベルだけ。
        _ = try await gmail.labels(store.labels, changed: ["INBOX"])
        let counted = try await calls()
        XCTAssertEqual(counted.sorted(), ["GET labels", "GET labels/INBOX"])

        // しまって、開き直す。
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = MailCache(folder)
        cache.save(store, "hana@example.com")
        let back = try XCTUnwrap(cache.mail("Hana@example.com"))
        XCTAssertEqual(back.list(inbox)?.threads, store.list(inbox)?.threads)
        XCTAssertEqual(back.history, store.history)
        let body = try await gmail.thread("news")
        cache.save(body: body)
        let read = try XCTUnwrap(cache.body(body.id))
        XCTAssertEqual(read, body)
        XCTAssertEqual(read.refreshed(by: store.threads["news"]!)?.messages[0].html, body.messages[0].html)
        XCTAssertNil(read.refreshed(by: store.threads["wallpaper"]!))
        cache.tidy("hana@example.com", keep: 0)
        XCTAssertNil(cache.body(body.id))
        cache.remove("hana@example.com")
        XCTAssertNil(cache.mail("hana@example.com"))

        do { _ = try await gmail.changes(since: "1"); XCTFail() } catch { XCTAssertEqual((error as? GoogleError)?.kind, .notFound) }
    }

    /// 旗のラベルを作り、ほかの画面での変化から、外す旗を決める。
    func testFlags() async throws {
        let gmail = GmailAPI(session: try await signIn(), account: "hana@example.com")
        let ids: [MailFlag: String] = [.todo: try await gmail.createLabel(MailFlag.todo.label), .waiting: try await gmail.createLabel(MailFlag.waiting.label)]
        var start = try await gmail.version()
        func lowered(_ id: String) async throws -> Set<String> {
            let changes = try await gmail.changes(since: start)
            start = changes.latest
            let watch = FlagWatch(changes, account: "hana@example.com", ids: ids), thread = try await gmail.thread(id)
            return watch.threads.contains(id) ? watch.lowered(thread) : []
        }
        try await gmail.modify("old", add: [ids[.waiting]!])
        try await gmail.modify("wallpaper", add: [ids[.todo]!])
        let none = try await lowered("old")
        XCTAssertEqual(none, [])
        try await gmail.modify("wallpaper", remove: ["INBOX"])
        let gone = try await lowered("wallpaper")
        XCTAssertEqual(gone, [ids[.todo]!])
        _ = try await URLSession.shared.data(from: base.appendingPathComponent("debug/reply"))
        let answered = try await lowered("old")
        XCTAssertEqual(answered, [ids[.waiting]!])
    }

    /// 通信なしで決まる、控えの細かい決まり。
    func testStoreRules() throws {
        func thread(_ id: String, _ day: Int, _ labels: [Set<String>], version: String = "1") -> MailThread {
            let messages = labels.enumerated().map { i, l in
                ThreadDTO.Message(id: "\(id)\(i)", labelIds: Array(l), snippet: nil, internalDate: String(day * 86_400_000), payload: nil).mail
            }
            return MailThread(account: "a", threadID: id, historyID: version, snippet: "", messages: messages)
        }
        let inbox = Folder.system("INBOX")
        var s = MailStore()
        s.setTop(inbox, .init(threads: [thread("a", 9, [["INBOX"]]), thread("b", 8, [["INBOX"]])], next: "p2"))
        s.append(inbox, .init(threads: [thread("c", 5, [["INBOX"]])], next: "p3"))
        // 読んである範囲より古いものは、間を飛ばして出さない。
        s.put(thread("old", 1, [["INBOX"]]))
        XCTAssertEqual(s.list(inbox)?.threads.map(\.threadID), ["a", "b", "c"])
        // 1 通だけゴミ箱に入れても、やり取りは残る。
        s.put(thread("d", 10, [["INBOX"], ["TRASH"]]))
        XCTAssertEqual(s.list(inbox)?.threads.first?.threadID, "d")
        // 先頭を読み直しても、続きは残り、消えたものは消える。
        s.setTop(inbox, .init(threads: [thread("d", 10, [["INBOX"]]), thread("b", 8, [["INBOX"]])], next: "x"))
        XCTAssertEqual(s.list(inbox)?.threads.map(\.threadID), ["d", "b", "c"])
        XCTAssertEqual(s.token(inbox), "p3")
        // 片づけて、元に戻す。
        s.setLabels("b", add: [], remove: ["INBOX"])
        XCTAssertEqual(s.list(inbox)?.threads.map(\.threadID), ["d", "c"])
        s.setLabels("b", add: ["INBOX"], remove: [])
        XCTAssertEqual(s.list(inbox)?.threads.map(\.threadID), ["d", "b", "c"])
        XCTAssertFalse(s.needsList(inbox))
        s.distrust()
        XCTAssertTrue(s.needsList(inbox))
        XCTAssertEqual(s.threads["b"]?.historyID, "")
        XCTAssertEqual(s.list(inbox)?.threads.count, 3, "読み直すまでは出しておく")
    }

    func testCalendarChanged() async throws {
        let api = CalendarAPI(session: try await signIn(), account: "hana@example.com")
        let mine = try await api.calendars()[0]
        let start = Date()
        let before = try await api.changed(mine, since: start.addingTimeInterval(-1))
        XCTAssertFalse(before)
        try await api.create(CalendarEvent(calendar: mine.id, eventID: "", title: "散歩", start: start, end: start.addingTimeInterval(3600), allDay: false), rule: nil, in: mine)
        let after = try await api.changed(mine, since: start.addingTimeInterval(-1))
        XCTAssertTrue(after)
    }

    func testQuota() async throws {
        final class Log: @unchecked Sendable {
            private let lock = NSLock()
            private var items: [(Date, Int)] = []
            func add(_ n: Int) { lock.withLock { items.append((Date(), n)) } }
            var all: [(Date, Int)] { lock.withLock { items } }
        }
        let log = Log()
        let tokens = OAuthTokens(access: "a", expires: Date().addingTimeInterval(3600), refresh: "r")
        let session = GoogleSession(client: client, refreshToken: "r", tokens: tokens, window: 2) { request in
            let url = request.url!
            log.add(GoogleSession.units("GET", url))
            let body = url.lastPathComponent == "threads"
                ? #"{"threads":[\#((1...200).map { "{\"id\":\"t\($0)\",\"historyId\":\"1\"}" }.joined(separator: ","))]}"#
                : #"{"id":"\#(url.lastPathComponent)","historyId":"1","messages":[{"id":"m","labelIds":["INBOX"],"internalDate":"0"}]}"#
            return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let gmail = GmailAPI(session: session, account: "hana@example.com")
        let first = try await gmail.list(.system("INBOX"), query: "", page: nil)
        XCTAssertEqual(first.threads.count, 200)
        XCTAssertEqual(log.all.count, 201)
        for (start, _) in log.all {
            let used = log.all.filter { $0.0 >= start && $0.0 < start.addingTimeInterval(1.8) }.reduce(0) { $0 + $1.1 }
            XCTAssertLessThanOrEqual(used, 6000)
        }
        _ = try await gmail.list(.system("STARRED"), query: "", page: nil)
        XCTAssertEqual(log.all.count, 202, "ほかのフォルダーでも読み直さない")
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
