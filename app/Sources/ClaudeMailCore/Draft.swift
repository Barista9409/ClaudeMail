import Foundation

/// 返信欄の文。Claude が書いたまま、人がまだ直していない範囲を覚えておく。
public struct Draft: Equatable {
    public private(set) var text: String
    /// UTF-16 の位置。重ならず、前から順に並ぶ。
    public private(set) var claudeRanges: [NSRange]
    private var previousText: String?
    private var previousRanges: [NSRange] = []

    public init(text: String = "") {
        self.text = text
        claudeRanges = []
    }

    public var canRestore: Bool { previousText != nil }

    /// 人が書いた（または直した）文字があるか。空白と改行だけなら、ないとみなす。
    public var hasHumanText: Bool {
        let rest = NSMutableString(string: text)
        for range in claudeRanges.reversed() { rest.deleteCharacters(in: range) }
        return !(rest as String).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public mutating func insertFromClaude(_ body: String) {
        previousText = text
        previousRanges = claudeRanges
        text = body
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let length = (text as NSString).length
        claudeRanges = length > 0 ? [NSRange(location: 0, length: length)] : []
    }

    /// Claude の下書きが入る前に戻す。
    public mutating func restore() {
        guard let previousText else { return }
        text = previousText
        claudeRanges = previousRanges
        self.previousText = nil
        previousRanges = []
    }

    /// 人の編集を反映する。`edited` は編集後の位置、`delta` は長さの増減。
    /// 直した段落は、Claude が書いた範囲から外す。
    public mutating func edit(newText: String, edited: NSRange, delta: Int) {
        let new = newText as NSString
        let oldEnd = edited.location + edited.length - delta
        var ranges: [NSRange] = []
        for range in claudeRanges {
            let head = min(range.upperBound, edited.location)
            if head > range.location { ranges.append(NSRange(location: range.location, length: head - range.location)) }
            let tail = max(range.location, oldEnd)
            if range.upperBound > tail { ranges.append(NSRange(location: tail + delta, length: range.upperBound - tail)) }
        }
        text = newText
        let inserted = new.substring(with: edited)
        let onlyAddedSpace = edited.length == delta
            && inserted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if !onlyAddedSpace {
            ranges = Self.subtract(new.paragraphRange(for: edited), from: ranges)
        }
        claudeRanges = ranges
    }

    private static func subtract(_ hole: NSRange, from ranges: [NSRange]) -> [NSRange] {
        ranges.flatMap { range -> [NSRange] in
            var parts: [NSRange] = []
            let head = min(range.upperBound, hole.location)
            if head > range.location { parts.append(NSRange(location: range.location, length: head - range.location)) }
            let tail = max(range.location, hole.upperBound)
            if range.upperBound > tail { parts.append(NSRange(location: tail, length: range.upperBound - tail)) }
            return parts
        }
    }
}
