import Foundation

/// 返信欄の文。Claude が書いたまま、人がまだ直していない範囲を覚えておく。
public struct Draft: Equatable {
    public private(set) var text: String
    /// UTF-16 の位置。重ならず、前から順に並ぶ。
    public private(set) var claudeRanges: [NSRange]
    public private(set) var styles: [DraftStyle]
    public private(set) var images: [String: DraftImage]
    private struct Before: Equatable { var text: String; var ranges: [NSRange]; var styles: [DraftStyle]; var images: [String: DraftImage] }
    private var before: Before?

    public init(text: String = "", styles: [DraftStyle] = [], images: [String: DraftImage] = [:]) {
        self.text = text
        self.styles = styles
        self.images = images
        claudeRanges = []
    }

    /// 飾りの付かない所で使う文。
    public var plain: String { text.replacingOccurrences(of: RichText.imageMark, with: "［画像］") }

    /// 編集欄の飾りを写す。本文から消えた画像は手放す。
    public mutating func decorate(_ styles: [DraftStyle], images: [String: DraftImage]) {
        self.styles = styles
        let used = Set(styles.compactMap(\.image))
        self.images = images.filter { used.contains($0.key) }
    }

    public var canRestore: Bool { before != nil }

    /// 人が書いた（または直した）文字があるか。空白と改行だけなら、ないとみなす。
    public var hasHumanText: Bool {
        let rest = NSMutableString(string: text)
        for range in claudeRanges.reversed() { rest.deleteCharacters(in: range) }
        return !(rest as String).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public mutating func insertFromClaude(_ body: String) {
        before = Before(text: text, ranges: claudeRanges, styles: styles, images: images)
        let kept = styles.compactMap(\.image)
        text = body
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let length = (text as NSString).length
        claudeRanges = length > 0 ? [NSRange(location: 0, length: length)] : []
        // 置いてあった画像はなくさず、最後に付ける。
        styles = []
        for id in kept {
            text += "\n" + RichText.imageMark
            styles.append(DraftStyle(range: NSRange(location: text.utf16.count - 1, length: 1), image: id))
        }
    }

    /// Claude の下書きが入る前に戻す。
    public mutating func restore() {
        guard let before else { return }
        (text, claudeRanges, styles, images) = (before.text, before.ranges, before.styles, before.images)
        self.before = nil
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
