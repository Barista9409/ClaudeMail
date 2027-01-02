@testable import ClaudeMailCore
import XCTest

final class OrderTests: XCTestCase {
    private let me = "hana@example.com"
    private func thread(_ id: String, _ day: Double, _ subject: String, _ from: [String], to: String = "") -> MailThread {
        MailThread(account: me, threadID: id, historyID: "", snippet: "", messages: from.enumerated().map { i, f in
            MailMessage(id: "\(id)\(i)", from: MailAddress.parse(f)[0], to: to, cc: "", bcc: "", replyTo: "", subject: subject, date: Date(timeIntervalSince1970: day * 86400), labels: [], messageID: "", references: "", text: "", attachments: [], inlineImages: [])
        })
    }
    private func ids(_ o: ThreadOrder, _ t: [MailThread], outgoing: Bool = false) -> String { o.sort(t, outgoing: outgoing).map(\.threadID).joined() }

    func testOrders() {
        let list = [
            thread("a", 5, "Re: Banana", ["Carol <carol@example.net>", "Hana <hana@example.com>"]),
            thread("b", 4, "cherry", ["Bob <bob@example.net>"]),
            thread("c", 3, "Apple", ["Carol <carol@example.net>"]),
            thread("d", 2, "Fwd: RE: apple", ["Bob <bob@example.org>"]),
            thread("e", 1, "date", ["bob <bob@example.net>"]),
        ]
        XCTAssertEqual(ids(.newest, list), "abcde")
        XCTAssertEqual(ids(.oldest, list), "edcba")
        XCTAssertEqual(ids(.subject, list), "cdabe")
        // 自分が返信した a も、相手の Carol で並ぶ。
        XCTAssertTrue(ids(.sender, list).hasSuffix("ac"))
    }
    func testOutgoingUsesRecipient() {
        let list = [thread("a", 3, "x", ["hana@example.com"]), thread("b", 2, "x", ["hana@example.com"], to: "Zoe <zoe@example.net>"), thread("c", 1, "x", ["hana@example.com"], to: "Amy <amy@example.net>")]
        XCTAssertEqual(ids(.sender, list, outgoing: true), "cba")
    }
}
