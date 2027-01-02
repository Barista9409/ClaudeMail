import Foundation

/// 繰り返しの決まり。Google の RRULE と行き来する。
public struct Recurrence: Equatable {
    public enum Unit: Equatable {
        case daily
        /// 曜日は 1（日）〜 7（土）。
        case weekly(Set<Int>)
        case monthlyDay(Int)
        /// 第 n の曜日。-1 は最終。
        case monthlyWeek(Int, Int)
        case yearly(month: Int, day: Int)
    }
    public enum End: Equatable {
        case never
        /// この日を含む。
        case on(Date)
        case count(Int)
    }
    public var unit: Unit
    public var every: Int
    public var end: End

    public init(_ unit: Unit, every: Int = 1, end: End = .never) {
        self.unit = unit
        self.every = every
        self.end = end
    }

    private static let codes = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]
    public static let weekdayNames = ["日", "月", "火", "水", "木", "金", "土"]
    static let weekdays: Set<Int> = [2, 3, 4, 5, 6]

    // MARK: 読む・書く

    /// 画面で扱えない細かい決まりなら nil。
    public init?(lines: [String], start: Date, calendar c: Calendar) {
        guard lines.filter({ $0.hasPrefix("RRULE:") }).count == 1, !lines.contains(where: { $0.hasPrefix("RDATE") || $0.hasPrefix("EXRULE") }),
              let line = lines.first(where: { $0.hasPrefix("RRULE:") }) else { return nil }
        var parts: [String: String] = [:]
        for p in line.dropFirst(6).split(separator: ";") {
            let kv = p.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2 { parts[kv[0]] = kv[1] }
        }
        parts["WKST"] = nil
        let (day, month, weekday) = (c.component(.day, from: start), c.component(.month, from: start), c.component(.weekday, from: start))
        every = parts.removeValue(forKey: "INTERVAL").flatMap(Int.init) ?? 1
        end = .never
        if let n = parts.removeValue(forKey: "COUNT").flatMap(Int.init) { end = .count(n) }
        if let text = parts.removeValue(forKey: "UNTIL") {
            guard let d = Self.until(text, c) else { return nil }
            // その日の開始時刻より前に終わる決まりでは、前の日が最後になる。
            let day = c.startOfDay(for: d), t = c.dateComponents([.hour, .minute, .second], from: start)
            let begins = c.date(bySettingHour: t.hour!, minute: t.minute!, second: t.second!, of: day) ?? day
            end = .on(text.count > 8 && d < begins ? c.date(byAdding: .day, value: -1, to: day)! : day)
        }
        let by = parts.removeValue(forKey: "BYDAY")
        switch parts.removeValue(forKey: "FREQ") {
        case "DAILY" where by == nil: unit = .daily
        case "WEEKLY":
            let days = by?.split(separator: ",").map { Self.codes.firstIndex(of: String($0)) } ?? [weekday - 1]
            guard !days.contains(nil) else { return nil }
            unit = .weekly(Set(days.compactMap { $0 }.map { $0 + 1 }))
        case "MONTHLY":
            let dayText = parts.removeValue(forKey: "BYMONTHDAY")
            if let by {
                guard dayText == nil, let w = Self.codes.firstIndex(of: String(by.suffix(2))), let n = Int(by.dropLast(2)), n == -1 || (1...4).contains(n) else { return nil }
                unit = .monthlyWeek(n, w + 1)
            } else {
                guard dayText == nil || dayText == "\(day)" else { return nil }
                unit = .monthlyDay(day)
            }
        case "YEARLY" where by == nil:
            let (m, d) = (parts.removeValue(forKey: "BYMONTH"), parts.removeValue(forKey: "BYMONTHDAY"))
            guard m == nil || m == "\(month)", d == nil || d == "\(day)" else { return nil }
            unit = .yearly(month: month, day: day)
        default: return nil
        }
        guard parts.isEmpty else { return nil }
    }

    public func line(allDay: Bool, calendar c: Calendar) -> String {
        var s = "RRULE:FREQ="
        switch unit {
        case .daily: s += "DAILY"
        case .weekly(let days): s += "WEEKLY;BYDAY=" + days.sorted().map { Self.codes[$0 - 1] }.joined(separator: ",")
        case .monthlyDay: s += "MONTHLY"
        case .monthlyWeek(let n, let w): s += "MONTHLY;BYDAY=\(n)\(Self.codes[w - 1])"
        case .yearly: s += "YEARLY"
        }
        if every > 1 { s += ";INTERVAL=\(every)" }
        switch end {
        case .never: break
        case .count(let n): s += ";COUNT=\(n)"
        case .on(let d):
            let day = c.startOfDay(for: d)
            s += ";UNTIL=" + Self.stamp(allDay ? day : c.date(byAdding: .day, value: 1, to: day)!.addingTimeInterval(-1), allDay: allDay, c)
        }
        return s
    }

    static func stamp(_ d: Date, allDay: Bool, _ c: Calendar) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = allDay ? c.timeZone : TimeZone(identifier: "UTC")
        f.dateFormat = allDay ? "yyyyMMdd" : "yyyyMMdd'T'HHmmss'Z'"
        return f.string(from: d)
    }
    private static func until(_ text: String, _ c: Calendar) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = text.hasSuffix("Z") ? TimeZone(identifier: "UTC") : c.timeZone
        f.dateFormat = text.count == 8 ? "yyyyMMdd" : text.hasSuffix("Z") ? "yyyyMMdd'T'HHmmss'Z'" : "yyyyMMdd'T'HHmmss"
        return f.date(from: text)
    }

    /// 元の決まりを、`cut` の直前で終わらせる。細かい決まりは、そのまま残す。
    static func ending(_ lines: [String], before cut: Date, allDay: Bool, _ c: Calendar) -> [String] {
        // 前の日の終わりで切る。同じ日の直前で切ると、後で時刻を早めたときに、消した回が戻ってしまう。
        let often = lines.contains { $0.contains("FREQ=HOURLY") || $0.contains("FREQ=MINUTELY") || $0.contains("FREQ=SECONDLY") }
        let last = stamp(allDay ? c.date(byAdding: .day, value: -1, to: cut)! : (often ? cut : c.startOfDay(for: cut)).addingTimeInterval(-1), allDay: allDay, c)
        return replacingEnd(lines, "UNTIL=\(last)")
    }
    static func replacingEnd(_ lines: [String], _ end: String) -> [String] {
        lines.map { line in
            guard line.hasPrefix("RRULE:") else { return line }
            let kept = line.dropFirst(6).split(separator: ";").filter { !$0.hasPrefix("UNTIL=") && !$0.hasPrefix("COUNT=") }
            return "RRULE:" + (kept.map(String.init) + [end]).joined(separator: ";")
        }
    }
    static func count(_ lines: [String]) -> Int? {
        lines.first { $0.hasPrefix("RRULE:") }?.dropFirst(6).split(separator: ";").first { $0.hasPrefix("COUNT=") }.flatMap { Int($0.dropFirst(6)) }
    }

    // MARK: 日付との関係

    /// その日が属する「第 n の曜日」。
    private static func week(_ d: Date, _ c: Calendar) -> (n: Int, isLast: Bool, weekday: Int) {
        let day = c.component(.day, from: d)
        return ((day - 1) / 7 + 1, day + 7 > c.range(of: .day, in: .month, for: d)!.count, c.component(.weekday, from: d))
    }

    /// Google カレンダーの一覧と同じ、よく使う決まり。
    public static func presets(_ d: Date, calendar c: Calendar) -> [Recurrence] {
        let w = week(d, c)
        var list = [Recurrence(.daily), Recurrence(.weekly([w.weekday])), Recurrence(.monthlyDay(c.component(.day, from: d)))]
        if w.n < 5 { list.append(Recurrence(.monthlyWeek(w.n, w.weekday))) }
        if w.isLast { list.append(Recurrence(.monthlyWeek(-1, w.weekday))) }
        list.append(Recurrence(.yearly(month: c.component(.month, from: d), day: c.component(.day, from: d))))
        list.append(Recurrence(.weekly(weekdays)))
        return list
    }

    func matches(_ d: Date, _ c: Calendar) -> Bool {
        let w = Self.week(d, c)
        switch unit {
        case .daily: return true
        case .weekly(let days): return days.contains(w.weekday)
        case .monthlyDay(let day): return c.component(.day, from: d) == day
        case .monthlyWeek(let n, let weekday): return w.weekday == weekday && (n == -1 ? w.isLast : w.n == n)
        case .yearly(let m, let day): return c.component(.month, from: d) == m && c.component(.day, from: d) == day
        }
    }
    /// 決まりに合う、`start` 以降で最初の日時。1 回目が決まりから外れないようにする。
    public func aligned(_ start: Date, calendar c: Calendar) -> Date {
        for n in 0..<1500 {
            let d = c.date(byAdding: .day, value: n, to: start)!
            if matches(d, c) { return d }
        }
        return start
    }

    /// 予定の日を動かしたとき、曜日や日にちも合わせて動かす。
    public func moved(from a: Date, to b: Date, calendar c: Calendar) -> Recurrence {
        guard !c.isDate(a, inSameDayAs: b) else { return self }
        var r = self
        let (old, new) = (Self.week(a, c), Self.week(b, c))
        switch unit {
        case .daily: break
        case .weekly(let days): if days.contains(old.weekday) { r.unit = .weekly(days.subtracting([old.weekday]).union([new.weekday])) }
        case .monthlyDay: r.unit = .monthlyDay(c.component(.day, from: b))
        case .monthlyWeek(let n, _): r.unit = .monthlyWeek((n == -1 && new.isLast) || new.n == 5 ? -1 : new.n, new.weekday)
        case .yearly: r.unit = .yearly(month: c.component(.month, from: b), day: c.component(.day, from: b))
        }
        return r
    }

    // MARK: 言葉

    public func text(calendar c: Calendar) -> String {
        var s: String
        switch unit {
        case .daily: s = every == 1 ? "毎日" : "\(every) 日ごと"
        case .weekly(let days):
            let names = days == Self.weekdays ? "平日（月〜金）" : days.count == 7 ? "すべての曜日" : days.sorted().map { Self.weekdayNames[$0 - 1] }.joined(separator: "・") + "曜日"
            s = (every == 1 ? "毎週 " : "\(every) 週間ごと ") + names
        case .monthlyDay(let d): s = (every == 1 ? "毎月 " : "\(every) か月ごと ") + "\(d)日"
        case .monthlyWeek(let n, let w): s = (every == 1 ? "毎月 " : "\(every) か月ごと ") + (n == -1 ? "最終" : "第\(n)") + Self.weekdayNames[w - 1] + "曜日"
        case .yearly(let m, let d): s = (every == 1 ? "毎年 " : "\(every) 年ごと ") + "\(m)月\(d)日"
        }
        switch end {
        case .never: break
        case .count(let n): s += "、\(n) 回"
        case .on(let d):
            let x = c.dateComponents([.year, .month, .day], from: d)
            s += "、\(x.year!)年\(x.month!)月\(x.day!)日まで"
        }
        return s
    }
}
