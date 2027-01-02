import ClaudeMailCore
import SwiftUI
import WebKit

/// HTML のメールを、高さを中身に合わせて表示する。プログラムは動かさず、外の画像は許したときだけ読む。
struct HTMLView: View {
    var html: String
    var images: [String: String]
    var allowRemote: Bool
    @State private var height: CGFloat = 60

    var body: some View { WebView(html: page, height: $height).frame(height: height) }

    private var page: String { Self.page(html, images: images, allowRemote: allowRemote) }

    static func page(_ html: String, images: [String: String], allowRemote: Bool) -> String {
        // 画像を止めていても外へつながる仕掛け（先読みや移動の指示）を、先に外す。
        var body = HTMLText.cut(html, tags: ["meta", "base", "link"])
        for (id, data) in images { body = body.replacingOccurrences(of: "cid:\(id)", with: data) }
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:\(allowRemote ? " https: http:" : "")">
        <style>html,body{margin:0;padding:0;background:#fff}#cm{font:15px/1.7 -apple-system,sans-serif;color:#16202B;overflow-wrap:anywhere;overflow-x:auto}
        img{max-width:100%;height:auto}pre{white-space:pre-wrap}</style></head><body><div id="cm">\(body)</div></body></html>
        """
    }
}

private struct WebView: NSViewRepresentable {
    var html: String
    @Binding var height: CGFloat

    /// 縦のスクロールは、外側の画面に任せる。
    final class PassingWebView: WKWebView {
        var resized: () -> Void = {}
        override func scrollWheel(with event: NSEvent) {
            if abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) { nextResponder?.scrollWheel(with: event) } else { super.scrollWheel(with: event) }
        }
        override func setFrameSize(_ size: NSSize) {
            let changed = size.width != frame.width
            super.setFrameSize(size)
            if changed { resized() }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(height: $height) }

    func makeNSView(context: Context) -> PassingWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = PassingWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.resized = { [weak view, weak coordinator = context.coordinator] in
            guard let view else { return }
            coordinator?.measure(view)
        }
        return view
    }

    func updateNSView(_ view: PassingWebView, context: Context) {
        context.coordinator.height = $height
        guard context.coordinator.shown != html else { return }
        context.coordinator.shown = html
        view.loadHTMLString(html, baseURL: nil)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        var height: Binding<CGFloat>
        var shown = ""
        init(height: Binding<CGFloat>) { self.height = height }

        func measure(_ view: WKWebView) {
            view.evaluateJavaScript("Math.ceil(document.getElementById('cm').getBoundingClientRect().height)") { value, _ in
                guard let n = value as? Double, n > 0 else { return }
                let new = min(CGFloat(n) + 4, 30_000)
                if abs(new - self.height.wrappedValue) > 1 { self.height.wrappedValue = new }
            }
        }

        func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
            measure(view)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak view] in if let view { self.measure(view) } }
        }

        /// リンクはブラウザーで開く。画面の中では、どこにも移動しない。
        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated, let url = action.request.url, ["http", "https", "mailto"].contains(url.scheme?.lowercased()) {
                NSWorkspace.shared.open(url)
            }
            decisionHandler(action.navigationType == .other && action.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
        }
    }
}
