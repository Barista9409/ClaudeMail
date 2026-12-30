// 一時的な調べもの：WKWebView で https の画像が出ない理由。
import AppKit
import WebKit
let urls = ["https://m.media-amazon.com/images/G/01/outbound/etc/steptracker-checkmark._CB552848383_.png",
            "https://raw.githubusercontent.com/Barista9409/ClaudeMail/HEAD/app/icon/icon.png",
            "https://www.apple.com/favicon.ico", "http://127.0.0.1:8765/picture.png"]
func page(_ remote: Bool, _ list: [String]) -> String {
    "<!doctype html><html><head><meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; img-src data:\(remote ? " https: http:" : "")\"></head><body>" + list.map { "<img src='\($0)'>" }.joined() + "</body></html>"
}
@MainActor final class D: NSObject, WKNavigationDelegate {
    var strict = true
    func webView(_ v: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        let ok = a.navigationType == .other && a.request.url?.absoluteString == "about:blank"
        if !ok { print("   policy", a.navigationType.rawValue, a.request.url?.absoluteString ?? "") }
        decisionHandler(ok || !strict ? .allow : .cancel)
    }
}
@MainActor func test(_ name: String, _ steps: [Bool], store: WKWebsiteDataStore, base: URL? = nil, list: [String] = urls) async {
    let c = WKWebViewConfiguration(); c.websiteDataStore = store
    c.defaultWebpagePreferences.allowsContentJavaScript = false
    let v = WKWebView(frame: NSRect(x: 0, y: 0, width: 600, height: 400), configuration: c), d = D()
    d.strict = base == nil
    v.navigationDelegate = d
    let w = NSWindow(contentRect: v.frame, styleMask: [.titled], backing: .buffered, defer: false); w.contentView = v; w.orderFront(nil)
    for s in steps { v.loadHTMLString(page(s, list), baseURL: base); try? await Task.sleep(for: .seconds(4)) }
    let r = try? await v.evaluateJavaScript("[...document.images].map(i => i.naturalWidth + (i.complete ? '' : '…')).join()")
    print(name, r ?? "nil"); w.orderOut(nil)
}
let app = NSApplication.shared; app.setActivationPolicy(.accessory)
Task { @MainActor in
    for u in urls { do { let (d, r) = try await URLSession.shared.data(from: URL(string: u)!); print("  URLSession", (r as! HTTPURLResponse).statusCode, d.count) } catch { print("  URLSession", error.localizedDescription) } }
    await test("fresh", [true], store: .nonPersistent())
    await test("block->allow", [false, true], store: .nonPersistent())
    await test("default store", [true], store: .default())
    await test("https base", [true], store: .nonPersistent(), base: URL(string: "https://mail.invalid/"))
    await test("no local", [true], store: .nonPersistent(), list: Array(urls.prefix(3)))
    exit(0)
}
app.run()
