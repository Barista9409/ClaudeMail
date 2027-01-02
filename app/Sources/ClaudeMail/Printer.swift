import AppKit
import ClaudeMailCore
import WebKit

/// メール 1 通を印刷する。
@MainActor
final class Printer: NSObject, WKNavigationDelegate {
    private static var now: Printer?
    private let web: WKWebView
    private let window: NSWindow
    private let file: URL?

    /// `file` を渡すと、印刷の画面を出さずに PDF で保存する。
    static func print(_ message: MailMessage, images: [String: String], remote: Bool, in window: NSWindow, to file: URL? = nil) {
        now = Printer(HTMLView.page(head(message) + (message.html ?? "<div style=\"white-space:pre-wrap\">\(RichText.escape(message.text))</div>"), images: images, allowRemote: remote), window, file)
    }

    private static func head(_ m: MailMessage) -> String {
        let rows = [("差出人", m.from.full), ("宛先", m.to), ("Cc", m.cc), ("日時", Dates.long(m.date)), ("添付", m.attachments.map(\.name).joined(separator: "、"))]
            .filter { !$0.1.isEmpty }.map { "<div>\($0.0)：\(RichText.escape($0.1))</div>" }.joined()
        return "<div style=\"font-size:20px;font-weight:bold\">\(RichText.escape(m.subject))</div><div style=\"font-size:12px;color:#53606C;border-bottom:1px solid #DCE2E7;padding:6px 0 10px;margin-bottom:14px\">\(rows)</div>"
    }

    private init(_ html: String, _ window: NSWindow, _ file: URL?) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 595, height: 842), configuration: config)
        self.window = window
        self.file = file
        super.init()
        web.navigationDelegate = self
        web.loadHTMLString(html, baseURL: nil)
    }

    /// 紙に出すのは、渡した中身だけ。メールの中の仕掛けで、ほかの場所へ移らない。
    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.navigationType == .other && action.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
    }
    func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        (info.topMargin, info.bottomMargin, info.leftMargin, info.rightMargin) = (40, 40, 40, 40)
        info.horizontalPagination = .fit
        info.isVerticallyCentered = false
        if let file {
            info.jobDisposition = .save
            info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL.rawValue] = file as NSURL
        }
        let job = view.printOperation(with: info)
        job.showsPrintPanel = file == nil
        job.showsProgressPanel = file == nil
        // 大きさを決めておかないと、白紙になる。
        job.view?.frame = view.bounds
        job.runModal(for: window, delegate: self, didRun: #selector(done), contextInfo: nil)
    }
    @objc private func done(_ job: NSPrintOperation, _ ok: Bool, _ info: UnsafeMutableRawPointer?) { Self.now = nil }
}
