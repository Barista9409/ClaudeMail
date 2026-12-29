import ClaudeMailCore
import SwiftUI

@MainActor
final class CalendarModel: ObservableObject {
    enum Mode: String, CaseIterable { case week = "週", month = "月" }

    struct Form: Identifiable {
        let id = UUID()
        var old: CalendarEvent?
        var title = ""
        var allDay = false
        var start: Date
        /// 終日のときは、最後の日（その日を含む）。
        var end: Date
        var place = ""
        var note = ""
        var calendar: String
        var repeats = Repeat.none
        var series = false
        var notify = true
    }

    @Published var mode = Mode.week { didSet { reload() } }
    @Published var day = Date() { didSet { reload() } }
    @Published private(set) var calendars: [CalendarInfo] = []
    @Published private(set) var events: [CalendarEvent] = []
    @Published private(set) var loading = false
    @Published private(set) var problem: String?
    @Published private(set) var busy = false
    @Published var form: Form?
    @Published private var shown: [String: Bool] = UserDefaults.standard.dictionary(forKey: "calendars") as? [String: Bool] ?? [:]

    var report: (String, Error) -> Void = { _, _ in }
    var say: (String, @escaping () -> Void) -> Void = { _, _ in }
    private var apis: [String: CalendarAPI] = [:]
    private var generation = 0
    let math: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.locale = Locale(identifier: "ja_JP")
        c.firstWeekday = 1
        return c
    }()

    func use(_ list: [CalendarAPI]) {
        apis = Dictionary(list.map { ($0.account, $0) }) { $1 }
        calendars.removeAll { apis[$0.account] == nil }
        reload()
    }

    func isShown(_ c: CalendarInfo) -> Bool { shown[c.id] ?? (c.shownInGoogle || c.isPrimary) }
    func toggle(_ c: CalendarInfo) {
        shown[c.id] = !isShown(c)
        UserDefaults.standard.set(shown, forKey: "calendars")
        reload()
    }
    func calendar(_ id: String) -> CalendarInfo? { calendars.first { $0.id == id } }
    func color(_ e: CalendarEvent) -> Color { Color(css: calendar(e.calendar)?.color) }

    // MARK: 期間

    var days: [Date] {
        let first: Date, count: Int
        switch mode {
        case .week:
            (first, count) = (math.dateInterval(of: .weekOfYear, for: day)!.start, 7)
        case .month:
            let month = math.dateInterval(of: .month, for: day)!.start
            (first, count) = (math.dateInterval(of: .weekOfYear, for: month)!.start, 42)
        }
        return (0..<count).map { math.date(byAdding: .day, value: $0, to: first)! }
    }
    func move(_ step: Int) { day = math.date(byAdding: mode == .week ? .weekOfYear : .month, value: step, to: day)! }

    func events(on date: Date, allDay: Bool? = nil) -> [CalendarEvent] {
        let next = math.date(byAdding: .day, value: 1, to: date)!
        return events.filter { e in
            let inside = e.start < next && (e.end > date || e.start >= date)
            return inside && (allDay == nil || isBanner(e) == allDay)
        }
    }
    /// 終日と、日をまたぐ長い予定は、上の帯に出す。
    func isBanner(_ e: CalendarEvent) -> Bool { e.allDay || e.end.timeIntervalSince(e.start) >= 86_400 }

    // MARK: 読み書き

    func reload() {
        generation += 1
        let now = generation
        guard !apis.isEmpty else { events = []; loading = false; return }
        let days = days
        let (from, to) = (days[0], math.date(byAdding: .day, value: 1, to: days[days.count - 1])!)
        loading = true
        Task {
            var found: [CalendarEvent] = [], failed: Error?
            for api in apis.values.sorted(by: { $0.account < $1.account }) {
                do {
                    if !calendars.contains(where: { $0.account == api.account }) {
                        let new = try await api.calendars()
                        guard now == generation else { return }
                        calendars += new
                    }
                    let list = calendars.filter { $0.account == api.account && isShown($0) }
                    try await withThrowingTaskGroup(of: [CalendarEvent].self) { group in
                        for c in list { group.addTask { try await api.list(c, from: from, to: to) } }
                        for try await some in group { found += some }
                    }
                } catch { failed = error }
            }
            guard now == generation else { return }
            events = found.sorted { ($0.start, $1.end) < ($1.start, $0.end) }
            problem = failed.map { $0.localizedDescription }
            loading = false
        }
    }

    func new(at start: Date? = nil, allDay: Bool = false) {
        guard let c = calendars.first(where: { $0.canEdit && $0.isPrimary }) ?? calendars.first(where: \.canEdit) else { return }
        let base = start ?? math.date(bySettingHour: min(math.component(.hour, from: Date()) + 1, 23), minute: 0, second: 0, of: day)!
        form = Form(allDay: allDay, start: base, end: allDay ? base : base.addingTimeInterval(3600), calendar: c.id)
    }

    func edit(_ e: CalendarEvent) {
        form = filled(e)
    }
    private func filled(_ e: CalendarEvent) -> Form {
        Form(old: e, title: e.title, allDay: e.allDay, start: e.start,
                    end: e.allDay ? math.date(byAdding: .day, value: -1, to: e.end)! : e.end,
                    place: e.place, note: HTMLText.plain(e.note.replacingOccurrences(of: "\n", with: "<br>")), calendar: e.calendar)
    }

    func canMove(_ e: CalendarEvent) -> Bool { calendar(e.calendar)?.canEdit == true && !isBanner(e) }

    /// ドラッグで日時を動かす。繰り返しと、参加者がいる予定は、範囲や知らせ方を選べるよう入力画面を開く。
    func shift(_ e: CalendarEvent, days: Int, minutes: Int) {
        guard days != 0 || minutes != 0, let day = math.date(byAdding: .day, value: days, to: e.start) else { return }
        var f = filled(e)
        f.start = day.addingTimeInterval(Double(minutes) * 60)
        f.end = f.start.addingTimeInterval(e.end.timeIntervalSince(e.start))
        guard e.seriesID == nil, e.guests.isEmpty else { form = f; return }
        var moved = e
        (moved.start, moved.end) = (f.start, f.end)
        if let i = events.firstIndex(of: e) { events[i] = moved }
        save(f)
        say("「\(e.title)」を \(Dates.point(f.start)) に動かしました") { [weak self] in
            guard let self else { return }
            f.old = moved
            (f.start, f.end) = (e.start, e.end)
            self.save(f)
        }
    }

    func save(_ f: Form) {
        guard let c = calendar(f.calendar), let api = apis[c.account] else { return }
        var e = f.old ?? CalendarEvent(calendar: c.id, eventID: "", title: "", start: f.start, end: f.end, allDay: f.allDay)
        e.title = f.title.trimmingCharacters(in: .whitespaces)
        if e.title.isEmpty { e.title = "（タイトルなし）" }
        e.place = f.place
        // 書式付きのメモは、直したときだけ置き換える。
        if f.old == nil || f.note != HTMLText.plain((f.old?.note ?? "").replacingOccurrences(of: "\n", with: "<br>")) { e.note = f.note }
        e.allDay = f.allDay
        e.start = f.allDay ? math.startOfDay(for: f.start) : f.start
        e.end = f.allDay ? math.date(byAdding: .day, value: 1, to: math.startOfDay(for: f.end))! : f.end
        run("予定を保存できませんでした") {
            if let old = f.old { try await api.update(old, to: e, series: f.series, notify: f.notify && !old.guests.isEmpty, in: c) }
            else { try await api.create(e, repeats: f.repeats, in: c) }
        }
    }

    func delete(_ f: Form) {
        guard let old = f.old, let c = calendar(old.calendar), let api = apis[c.account] else { return }
        run("予定を削除できませんでした") { try await api.delete(old, series: f.series, notify: f.notify && !old.guests.isEmpty, in: c) }
    }

    private func run(_ failure: String, _ work: @escaping () async throws -> Void) {
        busy = true
        Task {
            defer { busy = false }
            do {
                try await work()
                form = nil
                reload()
            } catch {
                problem = nil
                formError = error.localizedDescription
                if form == nil { report(failure, error); reload() }
            }
        }
    }
    @Published var formError: String?
}

extension Color {
    init(css: String?) {
        self.init(hex: css.flatMap { UInt32($0.drop { $0 == "#" }, radix: 16) } ?? 0x0B5C7A)
    }
}
