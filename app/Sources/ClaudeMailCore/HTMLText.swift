import Foundation

/// HTML のメールから、Claude に渡す文章を取り出す。
public enum HTMLText {
    public static func plain(_ html: String) -> String {
        var s = html
        func replace(_ pattern: String, _ with: String) {
            s = s.replacingOccurrences(of: pattern, with: with, options: [.regularExpression, .caseInsensitive])
        }
        replace("<!--[\\s\\S]*?-->", "")
        replace("<(style|script|head|title)\\b[^>]*>[\\s\\S]*?</\\1\\s*>", "")
        replace("\\s+", " ")
        replace("<br\\s*/?>", "\n")
        replace("<li\\b[^>]*>", "\n・")
        replace("</(p|div|h[1-6]|ul|ol|table|blockquote)\\s*>", "\n")
        replace("</tr\\s*>", "\n")
        replace("</t[dh]\\s*>", " ")
        replace("<[^>]*>", "")
        s = decodeEntities(s)
        let lines = s.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        var out: [String] = []
        for line in lines where !(line.isEmpty && (out.last?.isEmpty ?? true)) { out.append(line) }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "yen": "¥", "copy": "©", "hellip": "…", "ndash": "–", "mdash": "—", "zwnj": "", "zwj": "", "shy": ""]
        var out = "", rest = Substring(text)
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            let after = rest[rest.index(after: amp)...]
            if let end = after.prefix(12).firstIndex(of: ";") {
                let name = after[..<end]
                var value = named[name.lowercased()]
                if name.hasPrefix("#") {
                    let digits = name.dropFirst()
                    let code = digits.lowercased().hasPrefix("x") ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
                    value = code.flatMap(Unicode.Scalar.init).map { String($0) }
                }
                if let value { out += value; rest = after[after.index(after: end)...]; continue }
            }
            out += "&"
            rest = after
        }
        return out + rest
    }
}
