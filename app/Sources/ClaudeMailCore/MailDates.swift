import Foundation

/// メールの文から、最初に出てくる日時を読み取る。
public enum MailDates {
    public struct Found: Equatable { public var date: Date; public var hasTime: Bool }

    /// 年がなければ、メールの日付から見て、いちばん近いこれからの日とみなす。
    public static func first(in text: String, sent: Date, calendar: Calendar = .current) -> Found? {
        var text = text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text
        // 返信の引用に書かれた日時は使わない。
        text = text.components(separatedBy: "\n").filter { !$0.hasPrefix(">") }.joined(separator: "\n")
        let pattern = #"(?:(\d{4})\s*[年/-]\s*)?(?<!\d)(\d{1,2})\s*(?:月\s*(\d{1,2})\s*日|/(\d{1,2})(?![\d/]))(?:\s*[(（][^)）\n]{1,6}[)）])?(?:の|、|,|\s)*(?:(午前|午後|AM|PM)?\s*(\d{1,2})(?::(\d{2})|時(?:(\d{1,2})分|(半))?))?"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        for hit in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            func part(_ i: Int) -> String? { Range(hit.range(at: i), in: text).map { String(text[$0]) } }
            guard let month = part(2).flatMap(Int.init), let day = (part(3) ?? part(4)).flatMap(Int.init), (1...12).contains(month), (1...31).contains(day) else { continue }
            var hour = part(6).flatMap(Int.init)
            let minute = (part(7) ?? part(8)).flatMap(Int.init) ?? (part(9) == nil ? 0 : 30)
            if let h = hour, ["午後", "pm"].contains(part(5)?.lowercased()), h < 12 { hour = h + 12 }
            if let h = hour, h > 23 || minute > 59 { hour = nil }
            func make(_ year: Int) -> Date? {
                let c = DateComponents(year: year, month: month, day: day, hour: hour ?? 0, minute: hour == nil ? 0 : minute)
                guard let date = calendar.date(from: c), calendar.component(.day, from: date) == day else { return nil }
                return date
            }
            let year = calendar.component(.year, from: sent)
            if let y = part(1).flatMap(Int.init) { if let d = make(y) { return Found(date: d, hasTime: hour != nil) }; continue }
            guard let near = make(year) else { continue }
            let past = near < calendar.startOfDay(for: sent)
            return Found(date: past ? make(year + 1) ?? near : near, hasTime: hour != nil)
        }
        return nil
    }
}
