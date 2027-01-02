@testable import ClaudeMailCore
import XCTest

final class SideOrderTests: XCTestCase {
    func testMoveHideAndNewItems() throws {
        let all = ["INBOX", "STARRED", "SENT", "#all", "TRASH"]
        var s = SideOrder()
        XCTAssertEqual(s.shown(all), all)
        s.move("SENT", to: "STARRED", in: all)
        XCTAssertEqual(s.arranged(all), ["INBOX", "SENT", "STARRED", "#all", "TRASH"])
        s.move("INBOX", to: "STARRED", in: all)
        XCTAssertEqual(s.arranged(all), ["SENT", "STARRED", "INBOX", "#all", "TRASH"])
        s.setHidden("#all", true)
        s.setHidden("INBOX", true)
        XCTAssertEqual(s.shown(all), ["SENT", "STARRED", "INBOX", "TRASH"])
        // ラベルを並べても、ほかの並びは変わらない。後から増えたものは、元の順番の位置に入る。
        s.move("b", to: "a", in: ["a", "b"])
        XCTAssertEqual(s.arranged(["a", "b", "c"]), ["b", "c", "a"])
        XCTAssertEqual(s.shown(all), ["SENT", "STARRED", "INBOX", "TRASH"])
        XCTAssertEqual(try JSONDecoder().decode(SideOrder.self, from: JSONEncoder().encode(s)), s)
        s.setHidden("#all", false)
        XCTAssertEqual(s.shown(all), ["SENT", "STARRED", "INBOX", "#all", "TRASH"])
    }
}
