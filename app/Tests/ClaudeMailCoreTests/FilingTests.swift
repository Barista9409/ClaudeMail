import XCTest
@testable import ClaudeMailCore

final class FilingTests: XCTestCase {
    private let home = Place.label(account: "a", id: "L1", name: "住まい")

    func testMoves() {
        let inbox = Folder.system("INBOX")
        XCTAssertEqual(LabelChange(to: home, from: inbox, labels: ["INBOX", "UNREAD"]), LabelChange(add: ["L1"], remove: ["INBOX"]))
        XCTAssertEqual(LabelChange(to: home, from: .label(account: "a", id: "L2", name: ""), labels: ["L2", "L3"]), LabelChange(add: ["L1"], remove: ["L2"]))
        XCTAssertEqual(LabelChange(to: .inbox, from: .system("TRASH"), labels: ["TRASH"]), LabelChange(add: ["INBOX"], remove: ["TRASH"]))
        XCTAssertEqual(LabelChange(to: .archive, from: inbox, labels: ["INBOX", "L1"]), LabelChange(remove: ["INBOX"]))
        XCTAssertTrue(LabelChange(to: home, from: .all, labels: ["L1"]).isEmpty)
        XCTAssertNil(Place(.all))
    }

    func testHolds() {
        XCTAssertTrue(Folder.archive.holds(["L1"]))
        XCTAssertFalse(Folder.archive.holds(["INBOX", "L1"]))
        XCTAssertFalse(Folder.archive.holds(["TRASH"]))
        XCTAssertTrue(Folder.system("TRASH").holds(["TRASH", "L1"]))
        XCTAssertFalse(Folder.label(account: "a", id: "L1", name: "").holds(["L1", "SPAM"]))
    }
}
