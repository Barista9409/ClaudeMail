import XCTest
@testable import ClaudeMailCore

/// しばらく開かなかった後でも、一覧の途中が抜けない。
final class GapTests: XCTestCase {
    private let inbox = Folder.system("INBOX")
    private func thread(_ i: Int) -> MailThread {
        ThreadDTO(id: "\(i)", historyId: "1", messages: [.init(id: "m\(i)", labelIds: ["INBOX"], snippet: "", internalDate: String(1_700_000_000_000 + i * 60_000), payload: nil)]).thread("a@example.com")
    }
    func testLongAbsence() {
        var s = MailStore()
        s.setTop(inbox, .init(threads: (61...100).map(thread), next: "p"))
        for i in 101...105 { s.put(thread(i)) }
        // 控えが当てになる間は、古い側を残す。
        s.setTop(inbox, .init(threads: (66...105).map(thread), next: "p"))
        XCTAssertEqual(s.list(inbox)?.threads.count, 45)
        s.distrust()
        s.setTop(inbox, .init(threads: (266...305).map(thread), next: "q"))
        XCTAssertEqual(s.list(inbox)?.threads.count, 40)
        XCTAssertEqual(s.token(inbox), "q")
    }
}
