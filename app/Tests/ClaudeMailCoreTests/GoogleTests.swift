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

    private func signIn() async throws -> GoogleSession {
        let endpoints = GoogleEndpoints(testServer: base)
        let listener = try LoopbackListener()
        let flow = OAuthSignIn(client: client, endpoints: endpoints, port: listener.port)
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
        let name = try await gmail.senderName()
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
