import ClaudeMailCore
import SwiftUI

@MainActor
final class CalendarModel: ObservableObject {
    enum Mode: String, CaseIterable { case day = "日", week = "週", month = "月" }

    struct Form: Identifiable, Equatable {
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
        var rule: Recurrence?
        /// 開いたときの決まり。
        var oldRule: Recurrence?
        /// 繰り返しの決まりを、まだ読めていない、または画面で扱えない。
        var ruleState = RuleState.known
        var notify = true
    }
    enum RuleState { case known, loading, complex }

    @Published var mode = Mode(rawValue: UserDefaults.standard.string(forKey: "calendarMode") ?? "") ?? .week {
        didSet {
            if !SelfTest.isOn { UserDefaults.standard.set(mode.rawValue, forKey: "calendarMode") }
            row = nil
            close()
            fill()
        }
    }
    @Published var day = Date() { didSet { row = nil; close(); fill() } }
    /// 月の表示を 1 週ずつ送ったときの、いちばん上の週。
    @Published private var row: Date?
    /// 吹き出しで開いている予定。`CalendarEvent.id` と場所の組。
    @Published var opened: String?
    var closedAt = Date.distantPast
    /// 空いた所を押して作りかけの予定。
    @Published var quick: Form?
    @Published private(set) var calendars: [CalendarInfo] = []
    @Published private(set) var events: [CalendarEvent] = []
    @Published private(set) var loading = false
    @Published private(set) var problem: String?
    @Published private(set) var busy = false
    @Published var form: Form?
    @Published private var shown: [String: Bool] = UserDefaults.standard.dictionary(forKey: "calendars") as? [String: Bool] ?? [:]

    var report: (String, Error) -> Void = { _, _ in }
    var say: (String, @escaping () -> Void) -> Void = { _, _ in }
    var tell: (String) -> Void = { _ in }
    var cache: MailCache?
    /// アカウントごとの、この Mac に置いた控え。画面にはここから出す。
    private var stores: [String: CalendarStore] = [:]
    /// 起動してから、カレンダーの一覧を確かめたアカウント。
    private var listed: Set<String> = []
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
        stores = stores.filter { apis[$0.key] != nil }
        listed.formIntersection(apis.keys)
        for account in apis.keys where stores[account] == nil { stores[account] = cache?.calendar(account) ?? CalendarStore() }
        reload()
    }

    func isShown(_ c: CalendarInfo) -> Bool { shown[c.id] ?? (c.shownInGoogle || c.isPrimary) }
    func toggle(_ c: CalendarInfo) {
        shown[c.id] = !isShown(c)
        UserDefaults.standard.set(shown, forKey: "calendars")
        reload()
    }
    func calendar(_ id: String) -> CalendarInfo? { calendars.first { $0.id == id } }
    func color(_ e: CalendarEvent) -> String { e.color ?? calendar(e.calendar)?.color ?? "#0B5C7A" }
    private func close() { opened = nil; quick = nil }

    // MARK: 期間

    var days: [Date] {
        let first: Date, count: Int
        switch mode {
        case .day: (first, count) = (math.startOfDay(for: day), 1)
        case .week: (first, count) = (math.dateInterval(of: .weekOfYear, for: day)!.start, 7)
        case .month:
            let month = math.dateInterval(of: .month, for: day)!.start
            (first, count) = (row ?? math.dateInterval(of: .weekOfYear, for: month)!.start, 42)
        }
        return (0..<count).map { plus($0, first) }
    }
    func plus(_ days: Int, _ date: Date) -> Date { math.date(byAdding: .day, value: days, to: date)! }
    /// 見出しに出し、濃く見せる月。
    var month: Date { row.map { plus(17, $0) } ?? day }
    func move(_ step: Int) {
        let from = mode == .month ? month : day
        day = math.date(byAdding: mode == .day ? .day : mode == .week ? .weekOfYear : .month, value: step, to: from)!
    }
    /// 月の表示を、週の単位で上下に送る。
    func roll(_ weeks: Int) {
        guard mode == .month, weeks != 0 else { return }
        row = plus(weeks * 7, days[0])
        close()
        fill()
    }
    func open(_ date: Date, _ new: Mode) { day = date; mode = new }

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

    private var waiting: Task<Void, Never>?

    /// 見える範囲が、読み込んだ範囲から出たときだけ読む。続けて送っている間は待つ。
    private func fill() {
        let days = days
        let ready = calendars.filter(isShown).allSatisfy { stores[$0.account]?.slots[$0.id]?.covers(days[0], plus(1, days[days.count - 1])) == true }
        guard !ready else { return }
        waiting?.cancel()
        waiting = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            if !Task.isCancelled { self?.reload() }
        }
    }

    /// 控えにあるものを画面に写す。
    private func show() {
        let all = stores.sorted { $0.key < $1.key }.flatMap(\.value.calendars)
        if calendars != all { calendars = all }
        let now = all.filter(isShown).flatMap { stores[$0.account]?.slots[$0.id]?.events ?? [] }.sorted { ($0.start, $1.end) < ($1.start, $0.end) }
        if events != now { events = now }
    }

    /// まず控えを出し、変わったカレンダーだけを読み直す。`relist` は予定を変えた後、`thorough` は人が「読み直す」を押したとき。
    func reload(relist: Bool = false, thorough: Bool = false) {
        generation += 1
        let now = generation
        show()
        guard !apis.isEmpty else { loading = false; return }
        let days = days
        let seen = (days[0], plus(1, days[days.count - 1]))
        // 前後も読んでおき、送ったときにすぐ出す。
        let range = (plus(-28, seen.0), plus(28, seen.1))
        loading = true
        Task {
            var failed: Error?
            for (account, api) in apis.sorted(by: { $0.key < $1.key }) {
                do {
                    if thorough || !listed.contains(account) {
                        let new = try await api.calendars()
                        guard stores[account] != nil else { continue }
                        stores[account]?.calendars = new
                        let ids = Set(new.map(\.id))
                        let slots = stores[account]?.slots.filter { ids.contains($0.key) } ?? [:]
                        stores[account]?.slots = slots
                        listed.insert(account)
                        show()
                    }
                    let list = calendars.filter { $0.account == account && isShown($0) }
                    try await withThrowingTaskGroup(of: (String, CalendarStore.Slot).self) { group in
                        for c in list {
                            let old = relist || thorough ? nil : stores[account]?.slots[c.id]
                            group.addTask { (c.id, try await Self.renew(api, c, old, seen, range)) }
                        }
                        for try await (id, slot) in group {
                            // 後から始めた読み直しがあれば、そちらに任せる。
                            guard now == generation else { return }
                            stores[account]?.slots[id] = slot
                        }
                    }
                    guard now == generation else { return }
                    show()
                } catch { failed = error }
            }
            show()
            for (account, store) in stores { Task.detached(priority: .utility) { [cache] in cache?.save(store, account) } }
            guard now == generation else { return }
            problem = failed.map { $0.localizedDescription }
            loading = false
        }
    }

    /// 前に読んだ後、変わっていなければそのまま使う。見える範囲が足りないときは、足りない分を足す。
    private nonisolated static func renew(_ api: CalendarAPI, _ c: CalendarInfo, _ old: CalendarStore.Slot?, _ seen: (Date, Date), _ range: (Date, Date)) async throws -> CalendarStore.Slot {
        let start = Date()
        var (from, to) = range, rest: [CalendarEvent] = []
        // 時計のずれを見込んで、少し前から尋ねる。
        if var old, try await !api.changed(c, since: old.checked.addingTimeInterval(-300)) {
            if old.covers(seen.0, seen.1) { old.checked = start; return old }
            if old.from <= to, from <= old.to, max(to, old.to).timeIntervalSince(min(from, old.from)) < 400 * 86_400 {
                rest = old.events.filter { !($0.end > range.0 && $0.start < range.1) }
                (from, to) = (min(from, old.from), max(to, old.to))
            }
        }
        return CalendarStore.Slot(from: from, to: to, checked: start, events: rest + (try await api.list(c, from: range.0, to: range.1)))
    }

    /// 新しい予定の中身。最後に使ったカレンダーを選んでおく。
    private func blank(_ start: Date, _ end: Date, allDay: Bool) -> Form? {
        let last = UserDefaults.standard.string(forKey: "lastCalendar")
        let list = calendars.filter(\.canEdit)
        guard let c = list.first(where: { $0.id == last }) ?? list.first(where: \.isPrimary) ?? list.first else { return nil }
        return Form(allDay: allDay, start: start, end: end, calendar: c.id)
    }
    /// 空いた所を押したとき。その場に小さな入力欄を出す。
    func begin(_ start: Date, _ end: Date, allDay: Bool) {
        // 吹き出しの外を押して閉じただけのときは、作らない。
        guard Date().timeIntervalSince(closedAt) > 0.4 else { return }
        opened = nil
        quick = blank(start, end, allDay: allDay)
    }
    func new() {
        close()
        let now = Date()
        let hour = min(math.component(.hour, from: now) + 1, 23)
        let start = math.date(bySettingHour: hour, minute: 0, second: 0, of: mode == .month && !math.isDate(day, equalTo: month, toGranularity: .month) ? month : day)!
        form = blank(start, start.addingTimeInterval(3600), allDay: false)
    }

    /// メールの内容から予定を作る。日時が読み取れなければ、次の 1 時間にする。
    func draft(title: String, note: String, at found: MailDates.Found?) {
        close()
        let next = math.date(byAdding: .hour, value: 1, to: math.dateInterval(of: .hour, for: Date())!.start)!
        let start = found?.date ?? next, allDay = found.map { !$0.hasTime } ?? false
        day = start
        guard var new = blank(start, allDay ? start : start.addingTimeInterval(3600), allDay: allDay) else { return }
        new.title = title
        new.note = note
        form = new
    }

    func edit(_ e: CalendarEvent) {
        close()
        // 吹き出しが閉じてから開く。
        later { self.form = self.filled(e) }
    }
    func expand(_ f: Form) {
        close()
        later { self.form = f }
    }
    private func later(_ work: @escaping @MainActor () -> Void) {
        Task { try? await Task.sleep(for: .milliseconds(200)); work() }
    }
    private func filled(_ e: CalendarEvent) -> Form {
        Form(old: e, title: e.title, allDay: e.allDay, start: e.start, end: e.allDay ? plus(-1, e.end) : e.end,
             place: e.place, note: e.plainNote, calendar: e.calendar, ruleState: e.seriesID == nil ? .known : .loading)
    }
    /// 繰り返しの決まり。読めないときは `.complex`。
    func rule(of e: CalendarEvent) async -> (Recurrence?, RuleState) {
        guard e.seriesID != nil, let c = calendar(e.calendar), let api = apis[c.account] else { return (nil, .known) }
        let rule = try? await api.rule(of: e, in: c)
        return (rule, rule == nil ? .complex : .known)
    }

    func canMove(_ e: CalendarEvent) -> Bool { calendar(e.calendar)?.canEdit == true }

    /// ドラッグで日時を動かす。`longer` は、終わりだけを動かす分。
    func shift(_ e: CalendarEvent, days: Int, minutes: Int, longer: Int = 0) {
        guard days != 0 || minutes != 0 || longer != 0 else { return }
        var f = filled(e)
        f.start = plus(days, e.start).addingTimeInterval(Double(minutes) * 60)
        f.end = e.allDay ? plus(days, f.end) : f.start.addingTimeInterval(max(e.end.timeIntervalSince(e.start) + Double(longer) * 60, 900))
        guard e.seriesID == nil, e.guests.isEmpty else { return commit(f) }
        var moved = e
        (moved.start, moved.end) = (f.start, e.allDay ? plus(1, f.end) : f.end)
        put(moved)
        let work = save(f, scope: .one, quiet: true) { [weak self] in self?.put(e) }
        say("「\(e.title)」を \(e.allDay ? Dates.day(f.start) : Dates.point(f.start)) に\(longer == 0 ? "動かしました" : "合わせました")") { [weak self] in
            guard let self else { return }
            var back = self.filled(e)
            back.old = moved
            self.put(e)
            // 先の保存と追い越し合わないよう、終わってから戻す。
            Task { [back] in
                await work?.value
                self.save(back, scope: .one) { [weak self] in self?.put(moved) }
            }
        }
    }

    func ruleChanged(_ f: Form) -> Bool {
        guard f.ruleState == .known else { return false }
        guard let old = f.old else { return f.rule != nil }
        return f.rule != f.oldRule?.moved(from: old.start, to: f.start, calendar: math)
    }

    /// 保存する。繰り返しの予定は、変える範囲を尋ねる。
    func commit(_ f: Form) {
        guard let old = f.old, old.seriesID != nil else {
            var f = f
            if let old = f.old, !old.guests.isEmpty, form == nil {
                guard let answer = Ask.choose("参加者に知らせますか？", "\(old.guests.count) 人の参加者がいる予定です。", ["知らせて保存", "知らせずに保存"]) else { return }
                f.notify = answer == 0
            }
            save(f, scope: .one)
            return
        }
        // 決まりやカレンダーを変えるときは、1 回だけを変えることはできない。
        var scopes: [(String, SeriesScope)] = [("この予定", .one), ("これ以降のすべての予定", .following), ("すべての予定", .all)]
        if f.calendar != old.calendar { scopes = [("すべての予定", .all)] } else if ruleChanged(f) { scopes.removeFirst() }
        guard let i = Ask.choose("定期的な予定の変更", "どこまで変えますか？" + (old.guests.isEmpty ? "" : f.notify ? "参加者にメールで知らせます。" : "参加者には知らせません。"), scopes.map(\.0)) else { return }
        save(f, scope: scopes[i].1)
    }

    /// 手元の控えの予定を、読み直す前に直しておく。
    private func put(_ e: CalendarEvent) { change(e.calendar) { list in if let i = list.firstIndex(where: { $0.id == e.id }) { list[i] = e } } }
    private func change(_ id: String, _ edit: (inout [CalendarEvent]) -> Void) {
        guard let c = calendar(id), var slot = stores[c.account]?.slots[id] else { return }
        edit(&slot.events)
        stores[c.account]?.slots[id] = slot
        show()
    }

    /// `quiet` なら、できたときに何も出さない。
    @discardableResult
    func save(_ f: Form, scope: SeriesScope, quiet: Bool = false, failed: @escaping () -> Void = {}) -> Task<Void, Never>? {
        guard let c = calendar(f.calendar), let api = apis[c.account] else { return nil }
        var e = f.old ?? CalendarEvent(calendar: c.id, eventID: "", title: "", start: f.start, end: f.end, allDay: f.allDay)
        e.title = f.title.trimmingCharacters(in: .whitespaces)
        if e.title.isEmpty { e.title = "（タイトルなし）" }
        e.place = f.place
        // 書式付きのメモは、直したときだけ置き換える。
        if f.old == nil || f.note != f.old?.plainNote { e.note = f.note }
        e.allDay = f.allDay
        e.start = f.allDay ? math.startOfDay(for: f.start) : f.start
        e.end = f.allDay ? plus(1, math.startOfDay(for: f.end)) : f.end
        let changed = ruleChanged(f)
        return run("予定を保存できませんでした", done: quiet ? nil : "「\(e.title)」を保存しました", failed: failed) { [self] in
            guard let old = f.old, let from = calendar(old.calendar) else {
                try await api.create(e, rule: f.rule, in: c)
                UserDefaults.standard.set(c.id, forKey: "lastCalendar")
                return
            }
            let notify = f.notify && !old.guests.isEmpty
            try await api.update(old, to: e, scope: scope, rule: changed ? .set(f.rule) : .keep, notify: notify, in: from)
            if from.id != c.id { try await api.move(old, from: from, to: c, notify: notify) } else if scope == .one, !changed { put(e) }
        }
    }

    /// 消す範囲と、参加者に知らせるかを尋ねてから消す。
    func askDelete(_ e: CalendarEvent) {
        var scope = SeriesScope.one, notify = false
        if e.seriesID != nil {
            guard let i = Ask.choose("定期的な予定の削除", "「\(e.title)」を、どこまで削除しますか？", ["この予定", "これ以降のすべての予定", "すべての予定"]) else { return }
            scope = [.one, .following, .all][i]
        }
        if !e.guests.isEmpty {
            guard let i = Ask.choose("「\(e.title)」を削除しますか？", "\(e.guests.count) 人の参加者がいます。", ["知らせて削除", "知らせずに削除"]) else { return }
            notify = i == 0
        } else if e.seriesID == nil {
            guard Ask.sure("「\(e.title)」を削除しますか？", "Google カレンダーからも消えます。", button: "削除") else { return }
        }
        delete(e, scope: scope, notify: notify)
    }
    func delete(_ e: CalendarEvent, scope: SeriesScope, notify: Bool) {
        guard let c = calendar(e.calendar), let api = apis[c.account] else { return }
        close()
        run("予定を削除できませんでした", done: "「\(e.title)」を削除しました") { [self] in
            try await api.delete(e, scope: scope, notify: notify, in: c)
            change(c.id) { $0.removeAll { scope == .one ? $0.id == e.id : $0.seriesID == e.seriesID && (scope == .all || $0.start >= e.start) } }
        }
    }

    private var running = 0 { didSet { busy = running > 0 } }
    @discardableResult
    private func run(_ failure: String, done: String? = nil, failed: @escaping () -> Void = {}, _ work: @escaping () async throws -> Void) -> Task<Void, Never> {
        running += 1
        // 待っている間に別の予定を書き始めていたら、そちらは閉じない。
        let (sheet, bubble) = (form?.id, quick?.id)
        return Task {
            defer { running -= 1 }
            do {
                try await work()
                if form?.id == sheet { form = nil }
                if quick?.id == bubble { quick = nil }
                if let done { tell(done) }
                reload(relist: true)
            } catch {
                failed()
                problem = nil
                if (sheet != nil && form?.id == sheet) || (bubble != nil && quick?.id == bubble) { formError = error.localizedDescription } else { report(failure, error); reload(relist: true) }
            }
        }
    }
    @Published var formError: String?
}

extension Color {
    private static func number(_ css: String?) -> UInt32 { css.flatMap { UInt32($0.drop { $0 == "#" }, radix: 16) } ?? 0x0B5C7A }
    init(css: String?) { self.init(hex: Self.number(css)) }
    /// その色の上で読みやすい文字の色。
    static func text(on css: String?) -> Color {
        let n = number(css)
        func part(_ shift: UInt32) -> Double {
            let v = Double(n >> shift & 0xFF) / 255
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        let light = 0.2126 * part(16) + 0.7152 * part(8) + 0.0722 * part(0)
        return light < 0.3 ? .white : Theme.ink
    }
}
