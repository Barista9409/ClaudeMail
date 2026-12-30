import Foundation

/// 月の 1 週や、週の「終日」の段で、予定を置く行を決める。日をまたぐ予定は 1 本の帯にする。
public struct WeekRow: Equatable {
    public struct Bar: Equatable, Identifiable {
        public var id: String { event.id }
        public var event: CalendarEvent
        /// 何日目から何日目まで（その日を含む）。
        public var first: Int
        public var last: Int
        public var line: Int
        /// 前や次の週に続くか。
        public var before: Bool
        public var after: Bool
    }
    public var bars: [Bar] = []
    /// 入りきらない予定の数。日ごと。
    public var more: [Int]
    public var lines = 0

    /// `events` は、帯にするもの（`isBanner`）もしないものも含む。`room` は使える行の数。
    public init(_ events: [CalendarEvent], days: [Date], room: Int, calendar c: Calendar, isBanner: (CalendarEvent) -> Bool) {
        more = days.map { _ in 0 }
        let end = c.date(byAdding: .day, value: 1, to: days[days.count - 1])!
        var used = days.map { _ in Set<Int>() }, all: [Bar] = []
        func add(_ e: CalendarEvent) {
            guard e.start < end, e.end > days[0] || e.start >= days[0] else { return }
            let first = days.lastIndex { $0 <= e.start } ?? 0
            // 0 時ちょうどに終わる予定は、その日には出さない。
            let last = max(first, days.lastIndex { $0 < e.end } ?? first)
            var line = 0
            while (first...last).contains(where: { used[$0].contains(line) }) { line += 1 }
            for d in first...last { used[d].insert(line) }
            all.append(Bar(event: e, first: first, last: last, line: line, before: e.start < days[0], after: e.end > end))
        }
        let banners = events.filter(isBanner).sorted { ($0.start, $1.end) < ($1.start, $0.end) }
        banners.forEach(add)
        events.filter { !isBanner($0) }.sorted { ($0.start, $1.end) < ($1.start, $0.end) }.forEach(add)

        // 1 件でも隠れる日は、最後の行を「ほか n 件」に使う。帯が隠れると、ほかの日にも響く。
        var full = Set(days.indices.filter { d in used[d].contains { $0 >= room } })
        while true {
            let hidden = all.filter { b in b.line >= room || (b.line == room - 1 && (b.first...b.last).contains(where: full.contains)) }
            let next = full.union(hidden.flatMap { Array($0.first...$0.last) })
            if next == full {
                for b in hidden { for d in b.first...b.last { more[d] += 1 } }
                bars = all.filter { !hidden.contains($0) }
                break
            }
            full = next
        }
        lines = min(room, (bars.map(\.line).max() ?? -1) + 1)
    }
}
