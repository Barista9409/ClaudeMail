import Foundation

/// 本文の一部に付いた飾り。`range` は UTF-16 の位置で、重ならず前から順に並ぶ。
public struct DraftStyle: Equatable {
    public var range: NSRange
    public var bold = false
    public var italic = false
    public var underline = false
    /// `#RRGGBB`
    public var color: String?
    public var link: String?
    /// 本文に置いた画像の番号。`range` は U+FFFC の 1 文字。
    public var image: String?
    public init(range: NSRange, bold: Bool = false, italic: Bool = false, underline: Bool = false, color: String? = nil, link: String? = nil, image: String? = nil) {
        self.range = range; self.bold = bold; self.italic = italic; self.underline = underline; self.color = color; self.link = link; self.image = image
    }
    public var isPlain: Bool { !bold && !italic && !underline && color == nil && link == nil && image == nil }
}

/// 本文に置いた画像。中身は変わらないので、同じ物かどうかだけで比べる。
public final class DraftImage: Equatable, Sendable {
    public let type: String
    public let data: Data
    public init(type: String, data: Data) { self.type = type; self.data = data }
    public static func == (a: DraftImage, b: DraftImage) -> Bool { a === b }
}

public enum RichText {
    public static let imageMark = "\u{FFFC}"

    public static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
    public static func isLink(_ s: String) -> Bool { ["http", "https", "mailto"].contains(URL(string: s)?.scheme?.lowercased() ?? "") }

    public static func html(_ text: String, _ styles: [DraftStyle] = []) -> String {
        let s = text as NSString
        func piece(_ r: NSRange) -> String { escape(s.substring(with: r)).replacingOccurrences(of: "\n", with: "<br>\r\n").replacingOccurrences(of: "  ", with: " &nbsp;") }
        var out = "", at = 0
        for st in styles where st.range.location >= at && st.range.upperBound <= s.length {
            out += piece(NSRange(location: at, length: st.range.location - at))
            at = st.range.upperBound
            if let id = st.image { out += "<img src=\"cid:\(escape(id))\" style=\"max-width:100%\">"; continue }
            var body = piece(st.range)
            if st.bold { body = "<b>\(body)</b>" }
            if st.italic { body = "<i>\(body)</i>" }
            if st.underline { body = "<u>\(body)</u>" }
            if let c = st.color, c.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) != nil { body = "<span style=\"color:\(c)\">\(body)</span>" }
            if let link = st.link, isLink(link) { body = "<a href=\"\(escape(link))\">\(body)</a>" }
            out += body
        }
        return out + piece(NSRange(location: at, length: s.length - at))
    }

    /// 保存した下書きの HTML から、文と飾りを読み戻す。扱えない飾りは落とす。
    public static func parse(_ html: String) -> (text: String, styles: [DraftStyle]) {
        var text = "", styles: [DraftStyle] = [], stack: [(tag: String, style: DraftStyle)] = []
        var now = DraftStyle(range: NSRange()), hidden = 0, broken = false
        func put(_ s: String) {
            guard !s.isEmpty, hidden == 0 else { return }
            if broken, !text.isEmpty, !text.hasSuffix("\n") { text += "\n" }
            broken = false
            let start = text.utf16.count
            text += s
            var st = now
            st.range = NSRange(location: start, length: s.utf16.count)
            guard !st.isPlain else { return }
            if var last = styles.last, last.range.upperBound == start, last.image == nil, st.image == nil {
                let whole = NSRange(location: last.range.location, length: last.range.length + st.range.length)
                last.range = st.range
                if last == st { st.range = whole; styles.removeLast() }
            }
            styles.append(st)
        }
        var rest = Substring(html)
        while !rest.isEmpty {
            guard rest.first == "<" else {
                let end = rest.firstIndex(of: "<") ?? rest.endIndex
                var s = String(rest[..<end]).replacingOccurrences(of: "[ \\t\\r\\n]+", with: " ", options: .regularExpression)
                if s.hasPrefix(" "), broken || text.isEmpty || text.hasSuffix("\n") { s.removeFirst() }
                put(HTMLText.decodeEntities(s))
                rest = rest[end...]
                continue
            }
            if rest.hasPrefix("<!--") { rest = rest.range(of: "-->").map { rest[$0.upperBound...] } ?? ""; continue }
            guard let end = rest.firstIndex(of: ">") else { break }
            let tag = String(rest[rest.index(after: rest.startIndex)..<end])
            rest = rest[rest.index(after: end)...]
            let closing = tag.hasPrefix("/")
            let name = String(tag.drop { $0 == "/" }.prefix { $0.isLetter || $0.isNumber }).lowercased()
            if ["style", "script", "head", "title"].contains(name) { hidden = max(0, hidden + (closing ? -1 : 1)); continue }
            if name == "br" { put("\n"); continue }
            if name == "img" {
                if let src = attribute("src", tag), src.lowercased().hasPrefix("cid:") { let old = now; now.image = String(src.dropFirst(4)); put(imageMark); now = old }
                continue
            }
            if ["div", "p", "li", "tr", "ul", "ol", "table", "blockquote", "h1", "h2", "h3"].contains(name) { broken = true }
            if closing {
                if let i = stack.lastIndex(where: { $0.tag == name }) { now = stack[i].style; stack.removeSubrange(i...) }
                continue
            }
            guard ["b", "strong", "i", "em", "u", "span", "font", "a"].contains(name) else { continue }
            stack.append((name, now))
            let css = (attribute("style", tag) ?? "").lowercased()
            if ["b", "strong"].contains(name) || css.contains("font-weight:bold") || css.contains("font-weight:700") { now.bold = true }
            if ["i", "em"].contains(name) || css.contains("font-style:italic") { now.italic = true }
            if name == "u" { now.underline = true }
            if let r = css.range(of: "(^|;)\\s*color:\\s*#[0-9a-f]{6}", options: .regularExpression) { now.color = "#" + css[r].suffix(6).uppercased() }
            if name == "a", let href = attribute("href", tag), isLink(href) { now.link = href }
        }
        return (text, styles)
    }

    private static func attribute(_ name: String, _ tag: String) -> String? {
        guard let r = tag.range(of: "\\b\(name)\\s*=\\s*(\"[^\"]*\"|'[^']*')", options: [.regularExpression, .caseInsensitive]) else { return nil }
        let pair = tag[r], q = pair.firstIndex { $0 == "\"" || $0 == "'" }!
        return HTMLText.decodeEntities(String(pair[pair.index(after: q)...].dropLast()))
    }
}
