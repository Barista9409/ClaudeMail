import Foundation

/// HTML のメールから、Claude に渡す文章を取り出す。
public enum HTMLText {
    public static func plain(_ html: String) -> String {
        var s = cut(html, blocks: ["style", "script", "head", "title"])
        // 閉じていない「<」が並ぶと、そのつど最後まで探して固まる。最後の「>」より後は、タグとして扱わない。
        var rest = ""
        if let end = s.lastIndex(of: ">") { rest = String(s[s.index(after: end)...]); s = String(s[...end]) } else { (s, rest) = ("", s) }
        func replace(_ pattern: String, _ with: String) {
            s = s.replacingOccurrences(of: pattern, with: with, options: [.regularExpression, .caseInsensitive])
        }
        replace("\\s+", " ")
        replace("<br\\s*/?>", "\n")
        replace("<li\\b[^>]*>", "\n・")
        replace("</(p|div|h[1-6]|ul|ol|table|blockquote)\\s*>", "\n")
        replace("</tr\\s*>", "\n")
        replace("</t[dh]\\s*>", " ")
        replace("<[^>]*>", "")
        s = decodeEntities(s + rest.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression))
        let lines = s.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        var out: [String] = []
        for line in lines where !(line.isEmpty && (out.last?.isEmpty ?? true)) { out.append(line) }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 注釈と、`blocks` の中身ごと、`tags` の印だけを取り除く。先頭から 1 回だけ読むので、仕掛けのある長いメールでも固まらない。
    /// 取り除いた跡がつながって、新しいタグができることもない。
    public static func cut(_ html: String, blocks: Set<String> = [], tags: Set<String> = []) -> String {
        let s = Array(html.utf8)
        func lower(_ b: UInt8) -> UInt8 { b >= 65 && b <= 90 ? b + 32 : b }
        func find(_ word: [UInt8], from: Int) -> Int? {
            guard from >= 0, s.count >= word.count else { return nil }
            var i = from
            while i <= s.count - word.count {
                if s[i] == word[0] || lower(s[i]) == word[0] {
                    var k = 1
                    while k < word.count, lower(s[i + k]) == word[k] { k += 1 }
                    if k == word.count { return i }
                }
                i += 1
            }
            return nil
        }
        // 一度なかったものは、その先にもない。何度も探さない。
        var missing: Set<[UInt8]> = []
        func end(_ word: [UInt8], from: Int) -> Int? {
            if missing.contains(word) { return nil }
            guard let at = find(word, from: from) else { missing.insert(word); return nil }
            return at + word.count
        }
        let open = UInt8(ascii: "<"), close = [UInt8(ascii: ">")], dashes = Array("-->".utf8)
        var out: [UInt8] = []
        out.reserveCapacity(s.count)
        func removed() { if out.last == open { out.removeLast(); out += Array("&lt;".utf8) } }
        var i = 0
        while i < s.count {
            guard s[i] == open else { out.append(s[i]); i += 1; continue }
            if s[i...].starts(with: Array("<!--".utf8)), let to = end(dashes, from: i + 2) { removed(); i = to; continue }
            var j = i + 1
            let closing = j < s.count && s[j] == UInt8(ascii: "/")
            if closing { j += 1 }
            let start = j
            while j < s.count, j - start < 12, (s[j] | 32 >= 97 && s[j] | 32 <= 122) || (j > start && s[j] >= 48 && s[j] <= 57) || (j == start && s[j] == UInt8(ascii: "!")) { j += 1 }
            let name = String(decoding: s[start..<j].map(lower), as: UTF8.self)
            if !closing, blocks.contains(name), let body = end(Array("</\(name)".utf8), from: j), let to = end(close, from: body) { removed(); i = to; continue }
            if tags.contains(name), let to = end(close, from: j) { removed(); i = to; continue }
            out.append(open)
            i += 1
        }
        return String(decoding: out, as: UTF8.self)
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
