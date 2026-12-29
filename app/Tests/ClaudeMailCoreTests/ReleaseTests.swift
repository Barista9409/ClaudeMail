import XCTest
@testable import ClaudeMailCore

final class ReleaseTests: XCTestCase {
    func testVersions() {
        XCTAssertTrue(Release.isNewer("0.10.0", than: "0.9.9"))
        XCTAssertTrue(Release.isNewer("1.0", than: "0.9.9"))
        for (a, b) in [("0.3.0", "0.3.0"), ("0.3", "0.3.0"), ("0.2.9", "0.3.0"), ("x", "0.1.0"), ("", "0.1.0")] {
            XCTAssertFalse(Release.isNewer(a, than: b), "\(a) \(b)")
        }
    }

    func testFeed() throws {
        func json(_ url: String, _ digest: String) -> Data {
            Data(#"{"tag_name":"v0.4.0","body":"- 直した\n","assets":[{"name":"ClaudeMail.zip","browser_download_url":"\#(url)","digest":\#(digest)}]}"#.utf8)
        }
        let good = "https://github.com/Barista9409/ClaudeMail/releases/download/v0.4.0/ClaudeMail.zip"
        let hash = "\"sha256:\(String(repeating: "a", count: 64))\""
        let r = try Release(json: json(good, hash))
        XCTAssertEqual(r.version, "0.4.0")
        XCTAssertEqual(r.notes, "- 直した")
        XCTAssertThrowsError(try Release(json: json("https://example.com/ClaudeMail.zip", hash)))
        XCTAssertThrowsError(try Release(json: json(good, "null")))
    }
}
