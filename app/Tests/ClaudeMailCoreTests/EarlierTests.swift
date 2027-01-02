import XCTest
@testable import ClaudeMailCore

final class EarlierTests: XCTestCase {
    /// d で始まる名前は下書き。
    private func mails(_ ids: String...) -> [MailMessage] {
        ids.map { MailMessage(id: $0, from: MailAddress(name: "", email: "a@example.com"), to: "", cc: "", bcc: "", replyTo: "", subject: "", date: Date(), labels: $0.hasPrefix("d") ? ["DRAFT"] : [], messageID: "", references: "", text: "", attachments: [], inlineImages: []) }
    }
    func testFoldsAllButLatest() {
        XCTAssertEqual(mails("1", "2", "d1", "3", "d2", "4", "5").earlier(unread: []).map(\.id), ["1", "2", "d1", "3", "d2", "4"])
        XCTAssertEqual(mails("1", "2", "3", "4", "5").earlier(unread: ["3"]).map(\.id), ["1", "2", "4"])
        XCTAssertEqual(mails("1", "2", "3", "4", "d1").earlier(unread: []).map(\.id), ["1", "2", "3"])
    }
    func testKeepsShortOnes() {
        XCTAssertEqual(mails("1", "2", "3").earlier(unread: []), [])
        XCTAssertEqual(mails("d1", "d2", "d3", "d4").earlier(unread: []), [])
        XCTAssertEqual(mails().earlier(unread: []), [])
    }
}
