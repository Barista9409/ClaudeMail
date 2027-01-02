import XCTest
@testable import ClaudeMailCore

final class HTMLCutTests: XCTestCase {
    private let tags: Set = ["meta", "base", "link"]
    func testRemoves() {
        XCTAssertEqual(HTMLText.cut("a<LINK rel=preconnect href=x>b<meta charset=x/>c<basefont>", tags: tags), "abc<basefont>")
        XCTAssertEqual(HTMLText.cut("a<!-- <b> -->c<!-->d<STYLE x>p{}</Style >e", blocks: ["style"]), "acde")
        XCTAssertEqual(HTMLText.cut("<!DOCTYPE html><html><body>日本語</body></html>", tags: ["!doctype", "html", "body"]), "日本語")
        XCTAssertEqual(HTMLText.cut("1 < 2 <b>x</b> <", tags: tags), "1 < 2 <b>x</b> <")
    }
    /// 取り除いた跡で、新しいタグができない。
    func testDoesNotReform() {
        XCTAssertEqual(HTMLText.cut("<<link>link rel=x>", tags: tags), "&lt;link rel=x>")
        XCTAssertEqual(HTMLText.cut("<<!-- -->meta x>", tags: tags), "&lt;meta x>")
    }
    func testStaysFast() {
        let start = Date()
        for bad in ["<!--", "<style>", "<link ", "<", "<li ", "<!-- <style> <"] {
            let html = String(repeating: bad, count: 200_000)
            _ = HTMLText.plain(html)
            _ = HTMLText.cut(html, blocks: ["script", "title"], tags: tags)
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 30)
    }
}
