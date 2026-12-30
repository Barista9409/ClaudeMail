import AppKit
import ClaudeMailCore
import SwiftUI

struct CalendarView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var calendar: CalendarModel
    /// カレンダーだけの窓では、左の欄がないので、追加と表示の切り替えも上に置く。
    var alone = false

    var body: some View {
        VStack(spacing: 0) {
            bar
            if let problem = calendar.problem {
                Text(problem).font(.system(size: 12)).padding(10).frame(maxWidth: .infinity, alignment: .leading).background(Color(hex: 0xFBE9DC))
            }
            if calendar.mode == .month { MonthView(calendar: calendar) } else { TimeGrid(calendar: calendar) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(item: $calendar.form) { EventEditor(calendar: calendar, form: $0) }
    }

    private var title: String {
        let days = calendar.days
        switch calendar.mode {
        case .day: return Dates.full(calendar.day)
        case .month: return Dates.month(calendar.month)
        case .week:
            let (a, b) = (Dates.month(days[0]), Dates.month(days[days.count - 1]))
            return a == b ? a : a.prefix(5) == b.prefix(5) ? "\(a) – \(b.dropFirst(5))" : "\(a) – \(b)"
        }
    }

    private var bar: some View {
        HStack(spacing: 8) {
            Button("今日") { calendar.day = Date() }.buttonStyle(ActionStyle()).help("今日へ（T）")
            IconButton(title: "前へ（K）", icon: "chevron.left") { calendar.move(-1) }
            IconButton(title: "次へ（J）", icon: "chevron.right") { calendar.move(1) }
            Text(title).font(.system(size: 20, weight: .bold)).lineLimit(1)
            Spacer()
            if calendar.loading { ProgressView().controlSize(.small) }
            IconButton(title: "予定を読み直す（⌘R）", icon: "arrow.clockwise") { calendar.reload(thorough: true) }
            if alone {
                Menu("カレンダー") {
                    ForEach(calendar.calendars) { c in
                        Toggle("\(c.name)（\(model.label(c.account))）", isOn: Binding(get: { calendar.isShown(c) }, set: { _ in calendar.toggle(c) }))
                    }
                }
                .fixedSize().help("表示するカレンダーを選ぶ")
                Button { calendar.new() } label: { ActionLabel(title: "予定を追加", icon: "plus") }.buttonStyle(ActionStyle())
            } else {
                IconButton(title: "新しいウインドウで開く", icon: "macwindow.badge.plus") { model.openCalendarWindow() }
            }
            Picker("表示", selection: $calendar.mode) { ForEach(CalendarModel.Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().frame(width: 150).help("日・週・月（D・W・M）")
        }
        .padding(.horizontal, 18).frame(height: 56)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

// MARK: 予定の札

private struct EventChip: View {
    enum Look: Equatable {
        /// 塗りつぶした帯。前後の週に続く側は、角を丸めない。
        case bar(before: Bool, after: Bool)
        /// 時間の欄の箱。行数で出す内容を変える。
        case block(lines: Int)
        /// 月の表示の、時刻のある予定。
        case line
    }
    @ObservedObject var calendar: CalendarModel
    var event: CalendarEvent
    var look: Look
    /// 同じ予定が何か所かに出るので、吹き出しを出す場所を区別する。
    var spot: String
    @State private var over = false

    private var key: String { "\(event.id)|\(spot)" }
    private var isOpen: Binding<Bool> {
        Binding(get: { calendar.opened == key }, set: { on in
            if !on, calendar.opened == key { calendar.opened = nil; calendar.closedAt = Date() }
        })
    }

    var body: some View {
        let css = calendar.color(event)
        Button { calendar.quick = nil; calendar.opened = key } label: { inside(Color(css: css), Color.text(on: css)).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .onHover { over = $0 }
            .accessibilityLabel("\(event.allDay ? "終日" : Dates.time(event.start)) \(event.title)")
            .popover(isPresented: isOpen, arrowEdge: .trailing) { EventCard(calendar: calendar, event: event) }
    }

    @ViewBuilder private func inside(_ color: Color, _ text: Color) -> some View {
        switch look {
        case .bar(let before, let after):
            Text(event.allDay || before ? event.title : "\(Dates.time(event.start)) \(event.title)").font(.system(size: 12, weight: .medium)).lineLimit(1)
                .padding(.horizontal, 7)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .foregroundStyle(text)
                .background(color, in: UnevenRoundedRectangle(topLeadingRadius: before ? 0 : 5, bottomLeadingRadius: before ? 0 : 5, bottomTrailingRadius: after ? 0 : 5, topTrailingRadius: after ? 0 : 5))
                .brightness(over ? -0.04 : 0)
        case .block(let lines):
            VStack(alignment: .leading, spacing: 1) {
                if lines == 1 {
                    Text("\(event.title)、\(Dates.time(event.start))").font(.system(size: 12, weight: .medium)).lineLimit(1)
                } else {
                    Text(event.title).font(.system(size: 12, weight: .semibold)).lineLimit(lines - 1)
                    Text("\(Dates.time(event.start))〜\(Dates.time(event.end))").font(.system(size: 12)).lineLimit(1)
                    if lines > 2, !event.place.isEmpty { Text(event.place).font(.system(size: 12)).lineLimit(1) }
                }
            }
            .padding(.horizontal, 7).padding(.vertical, lines == 1 ? 1 : 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .foregroundStyle(text)
            .background(color, in: RoundedRectangle(cornerRadius: 5))
            .brightness(over ? -0.04 : 0)
        case .line:
            HStack(spacing: 5) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(Dates.time(event.start)).font(.system(size: 12)).foregroundStyle(Theme.sub)
                Text(event.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 5).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(over ? Theme.side : .clear, in: RoundedRectangle(cornerRadius: 5))
        }
    }
}

/// 空いた所を押したときの、作りかけの予定の入力欄。
private struct QuickPopover: ViewModifier {
    @ObservedObject var calendar: CalendarModel
    var here: Bool
    func body(content: Content) -> some View {
        content.popover(isPresented: Binding(get: { here && calendar.quick != nil }, set: { on in
            if !on, here, calendar.quick != nil { calendar.quick = nil; calendar.closedAt = Date() }
        }), arrowEdge: .trailing) {
            if let form = calendar.quick { QuickForm(calendar: calendar, form: form) }
        }
    }
}

// MARK: 日と週

private struct TimeGrid: View {
    @ObservedObject var calendar: CalendarModel
    private let gutter: CGFloat = 52
    /// 窓が高いほど、1 時間を高くする。およそ 13 時間が一度に見える。
    @State private var hour: CGFloat = 48
    @State private var drag: (event: CalendarEvent, day: Date, days: Int, minutes: Int, longer: Int)?
    /// 下の端に触れている予定。ここから引きずると、長さが変わる。
    @State private var edge: String?
    /// 空いた所を引きずって選んでいる時間（分）。
    @State private var picking: (day: Date, from: Int, to: Int)?

    var body: some View {
        let days = calendar.days
        VStack(spacing: 0) {
            head(days)
            Rectangle().fill(Theme.line).frame(height: 1)
            ScrollViewReader { scroll in
                ScrollView {
                    HStack(alignment: .top, spacing: 0) {
                        VStack(spacing: 0) {
                            ForEach(0..<24, id: \.self) { h in
                                Text(h == 0 ? "" : "\(h):00").font(.system(size: 12)).foregroundStyle(Theme.sub)
                                    .offset(y: -8).frame(width: gutter, height: hour, alignment: .top).id(h)
                            }
                        }
                        ForEach(days, id: \.self) { day in column(day, days).zIndex(drag?.day == day ? 1 : 0) }
                    }
                }
                // スクロールバーが場所を取ると、上の日付と列がずれる。
                .scrollIndicators(.never)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { hour = min(max($0 / 13, 44), 72) }
                .onAppear { scroll.scrollTo(8, anchor: .top) }
            }
        }
        .background(WheelCatcher(vertical: false) { calendar.move($0) })
    }

    /// 日付と、終日や日をまたぐ予定。
    private func head(_ days: [Date]) -> some View {
        let row = WeekRow(calendar.events.filter(calendar.isBanner), days: days, room: 8, calendar: calendar.math, isBanner: { _ in true })
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: gutter, height: 1)
                ForEach(days, id: \.self) { day in
                    DayNumber(calendar: calendar, day: day, showWeekday: true).frame(maxWidth: .infinity)
                }
            }
            .frame(height: 50)
            HStack(alignment: .top, spacing: 0) {
                Text("終日").font(.system(size: 12)).foregroundStyle(Theme.sub).frame(width: gutter, height: 22)
                GeometryReader { geo in
                    let width = geo.size.width / CGFloat(days.count)
                    ZStack(alignment: .topLeading) {
                        HStack(spacing: 0) {
                            ForEach(days, id: \.self) { day in
                                let here = calendar.quick.map { $0.allDay && calendar.math.isDate($0.start, inSameDayAs: day) } == true
                                Rectangle().fill(here ? Theme.selected : Color.white)
                                    .overlay(alignment: .leading) { Rectangle().fill(Theme.line).frame(width: 1) }
                                    .contentShape(Rectangle())
                                    .onTapGesture { calendar.begin(day, day, allDay: true) }
                                    .modifier(QuickPopover(calendar: calendar, here: here))
                            }
                        }
                        ForEach(row.bars) { b in
                            EventChip(calendar: calendar, event: b.event, look: .bar(before: b.before, after: b.after), spot: "head")
                                .frame(width: max(width * CGFloat(b.last - b.first + 1) - 6, 8), height: 20)
                                .offset(x: width * CGFloat(b.first) + 3, y: CGFloat(b.line) * 22)
                        }
                        ForEach(days.indices, id: \.self) { i in
                            if row.more[i] > 0 {
                                Text("ほか \(row.more[i]) 件").font(.system(size: 12)).foregroundStyle(Theme.sub).frame(width: width, height: 20).offset(x: width * CGFloat(i), y: 7 * 22)
                            }
                        }
                    }
                }
                .frame(height: CGFloat(max(row.more.contains { $0 > 0 } ? 8 : row.lines, 1)) * 22 + 4)
            }
        }
    }

    private func column(_ day: Date, _ days: [Date]) -> some View {
        let slots = DayLayout.place(calendar.events(on: day, allDay: false))
        return GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    ForEach(0..<24, id: \.self) { _ in
                        Rectangle().fill(Color.white).frame(height: hour).overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
                    }
                }
                .contentShape(Rectangle())
                .gesture(pick(day))
                draft(day)
                ForEach(slots, id: \.event.id) { slot in
                    let grabbed = drag?.event.id == slot.event.id
                    let moving = grabbed && drag?.day == day
                    let shown = moving ? moved(slot.event) : slot.event
                    let top = y(slot.event.start, day)
                    let height = max(y(slot.event.end, day) - top + (moving ? CGFloat(drag!.longer) / 60 * hour : 0), hour / 2)
                    let width = (geo.size.width - 8) / CGFloat(slot.columns)
                    let by = moving ? CGSize(width: CGFloat(drag!.days) * geo.size.width, height: CGFloat(drag!.minutes) / 60 * hour) : .zero
                    EventChip(calendar: calendar, event: shown, look: .block(lines: height < 36 ? 1 : height < 62 ? 2 : 3), spot: "\(day.timeIntervalSince1970)")
                        .overlay(alignment: .bottom) {
                            if calendar.canMove(slot.event) {
                                Color.clear.frame(height: 7).contentShape(Rectangle()).pointerStyle(.rowResize)
                                    .onHover { on in if on { edge = slot.event.id } else if edge == slot.event.id { edge = nil } }
                            }
                        }
                        .frame(width: max(width - 2, 8), height: max(height - 2, 10))
                        .shadow(color: .black.opacity(moving ? 0.25 : 0), radius: 6, y: 3)
                        .testSpot("event:\(slot.event.title)")
                        .offset(x: 2 + width * CGFloat(slot.column) + by.width, y: top + 1 + by.height)
                        .zIndex(moving ? 1 : 0)
                        .highPriorityGesture(move(slot.event, day, days, geo.size.width), including: calendar.canMove(slot.event) ? .all : .subviews)
                }
                if calendar.math.isDateInToday(day) {
                    TimelineView(.everyMinute) { time in
                        Rectangle().fill(Color(hex: 0xC0392B)).frame(height: 2)
                            .overlay(alignment: .leading) { Circle().fill(Color(hex: 0xC0392B)).frame(width: 10, height: 10).offset(x: -5) }
                            .offset(y: y(time.date, day)).allowsHitTesting(false)
                    }
                }
            }
        }
        .frame(height: hour * 24).frame(maxWidth: .infinity)
        .overlay(alignment: .leading) { Rectangle().fill(Theme.line).frame(width: 1) }
    }

    /// 作りかけの予定と、引きずって選んでいる範囲。
    @ViewBuilder private func draft(_ day: Date) -> some View {
        if let p = picking, p.day == day {
            ghost("\(clock(min(p.from, p.to)))〜\(clock(max(p.from, p.to)))", CGFloat(min(p.from, p.to)) / 60 * hour, CGFloat(abs(p.to - p.from)) / 60 * hour)
        } else if let q = calendar.quick, !q.allDay, calendar.math.isDate(q.start, inSameDayAs: day) {
            ghost("（タイトルなし）", y(q.start, day), y(q.end, day) - y(q.start, day)).modifier(QuickPopover(calendar: calendar, here: true))
                .offset(y: y(q.start, day))
        }
    }
    private func ghost(_ text: String, _ top: CGFloat, _ height: CGFloat) -> some View {
        Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).padding(6)
            .frame(maxWidth: .infinity, alignment: .topLeading).frame(height: max(height, 20), alignment: .top)
            .background(Theme.accent.opacity(0.85), in: RoundedRectangle(cornerRadius: 5)).clipped()
            .padding(.trailing, 8).padding(.leading, 2)
            .offset(y: picking == nil ? 0 : top)
            .allowsHitTesting(false)
    }
    private func clock(_ m: Int) -> String { "\(m / 60):\(String(format: "%02d", m % 60))" }

    /// 押すと 1 時間の予定、引きずるとその長さの予定を作る。
    private func pick(_ day: Date) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                guard abs(v.translation.height) > 6 || picking != nil else { return }
                let from = min(max(Int(v.startLocation.y / hour * 4) * 15, 0), 1425)
                let to = min(max(Int((v.location.y / hour * 4).rounded()) * 15, 0), 1440)
                picking = (day, from, to == from ? from + 15 : to)
            }
            .onEnded { v in
                let range = picking.map { (min($0.from, $0.to), max($0.from, $0.to)) } ?? {
                    let from = min(max(Int(v.startLocation.y / hour * 2) * 30, 0), 1380)
                    return (from, from + 60)
                }()
                picking = nil
                calendar.begin(day.addingTimeInterval(Double(range.0) * 60), day.addingTimeInterval(Double(range.1) * 60), allDay: false)
            }
    }

    /// 予定をつかんで、15 分きざみで動かす。下の端なら、長さを変える。
    private func move(_ event: CalendarEvent, _ day: Date, _ days: [Date], _ width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .global)
            .onChanged { v in
                let minutes = Int((v.translation.height / hour * 4).rounded()) * 15
                let stretching = drag.map { $0.longer != 0 || ($0.days == 0 && $0.minutes == 0 && edge == event.id) } ?? (edge == event.id)
                if stretching {
                    drag = (event, day, 0, 0, minutes)
                } else {
                    let column = days.firstIndex(of: day) ?? 0
                    drag = (event, day, min(max(Int((v.translation.width / width).rounded()), -column), days.count - 1 - column), minutes, 0)
                }
            }
            .onEnded { _ in
                let done = drag
                drag = nil
                if let d = done { DispatchQueue.main.async { calendar.shift(d.event, days: d.days, minutes: d.minutes, longer: d.longer) } }
            }
    }
    private func moved(_ event: CalendarEvent) -> CalendarEvent {
        var e = event
        let by = Double(drag?.minutes ?? 0) * 60
        (e.start, e.end) = (e.start.addingTimeInterval(by), e.end.addingTimeInterval(by + Double(drag?.longer ?? 0) * 60))
        return e
    }

    private func y(_ date: Date, _ day: Date) -> CGFloat { min(max(CGFloat(date.timeIntervalSince(day) / 3600), 0), 24) * hour }
}

/// 日付。押すと、その日の表示になる。
private struct DayNumber: View {
    @ObservedObject var calendar: CalendarModel
    var day: Date
    var showWeekday: Bool
    var body: some View {
        let today = calendar.math.isDateInToday(day)
        let weekday = calendar.math.component(.weekday, from: day)
        let number = calendar.math.component(.day, from: day)
        Button { calendar.open(day, .day) } label: {
            VStack(spacing: 2) {
                if showWeekday { Text(Dates.weekday(day)).font(.system(size: 12)).foregroundStyle(weekday == 1 ? Color(hex: 0xB3362B) : weekday == 7 ? Theme.accent : Theme.sub) }
                Text(!showWeekday && number == 1 ? "\(calendar.math.component(.month, from: day))月1日" : "\(number)")
                    .font(.system(size: showWeekday ? 16 : 13, weight: .semibold)).fixedSize()
                    .foregroundStyle(today ? Color.white : Theme.ink).padding(.horizontal, 5).frame(minWidth: 26, minHeight: 22)
                    .background(today ? Theme.accent : .clear, in: Capsule())
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("この日を開く").accessibilityLabel(Dates.day(day))
    }
}

// MARK: 月

private struct MonthView: View {
    @ObservedObject var calendar: CalendarModel
    @State private var drag: (id: String, by: CGSize)?
    @State private var listing: Date?

    var body: some View {
        let days = calendar.days
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(days.prefix(7), id: \.self) { Text(Dates.weekday($0)).font(.system(size: 12)).foregroundStyle(Theme.sub).frame(maxWidth: .infinity) }
            }
            .frame(height: 26)
            GeometryReader { geo in
                let size = CGSize(width: geo.size.width / 7, height: geo.size.height / 6)
                VStack(spacing: 0) {
                    // 表示を切り替える途中で日数が変わっても、はみ出して読まない。
                    ForEach(0..<(days.count / 7), id: \.self) { w in
                        week(Array(days[(w * 7)..<(w * 7 + 7)]), size).frame(height: size.height).zIndex(drag == nil ? 0 : 1)
                    }
                }
            }
        }
        .background(WheelCatcher(vertical: true) { calendar.roll($0) })
    }

    private func week(_ days: [Date], _ size: CGSize) -> some View {
        let line: CGFloat = 20
        let row = WeekRow(calendar.events, days: days, room: max(1, Int((size.height - 30) / line)), calendar: calendar.math, isBanner: calendar.isBanner)
        let room = max(1, Int((size.height - 30) / line))
        return ZStack(alignment: .topLeading) {
            HStack(spacing: 0) { ForEach(days, id: \.self) { cell($0) } }
            ForEach(row.bars) { b in
                let moving = drag?.id == b.event.id
                EventChip(calendar: calendar, event: b.event, look: calendar.isBanner(b.event) ? .bar(before: b.before, after: b.after) : .line, spot: "\(days[0].timeIntervalSince1970)")
                    .frame(width: max(size.width * CGFloat(b.last - b.first + 1) - 6, 8), height: line - 2)
                    .opacity(moving ? 0.8 : 1)
                    .testSpot("month:\(b.event.title)")
                    .offset(x: size.width * CGFloat(b.first) + 3 + (moving ? drag!.by.width : 0), y: 28 + CGFloat(b.line) * line + (moving ? drag!.by.height : 0))
                    .zIndex(moving ? 1 : 0)
                    .highPriorityGesture(move(b.event, size), including: calendar.canMove(b.event) ? .all : .subviews)
            }
            ForEach(days.indices, id: \.self) { i in
                if row.more[i] > 0 {
                    Button { listing = days[i] } label: {
                        Text("ほか \(row.more[i]) 件").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.sub).padding(.horizontal, 5)
                            .frame(width: size.width - 6, height: line - 2, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: Binding(get: { listing == days[i] }, set: { if !$0 { listing = nil; calendar.closedAt = Date() } }), arrowEdge: .trailing) { DayList(calendar: calendar, day: days[i]) }
                    .offset(x: size.width * CGFloat(i) + 3, y: 28 + CGFloat(room - 1) * line)
                }
            }
        }
    }

    private func cell(_ day: Date) -> some View {
        let here = calendar.quick.map { calendar.math.isDate($0.start, inSameDayAs: day) } == true
        let inMonth = calendar.math.isDate(day, equalTo: calendar.month, toGranularity: .month)
        return Rectangle().fill(here ? Theme.selected : inMonth ? Color.white : Theme.ground)
            .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
            .overlay(alignment: .leading) { Rectangle().fill(Theme.line).frame(width: 1) }
            .contentShape(Rectangle())
            .onTapGesture { calendar.begin(day, day, allDay: true) }
            .modifier(QuickPopover(calendar: calendar, here: here))
            .overlay(alignment: .top) { DayNumber(calendar: calendar, day: day, showWeekday: false).padding(.top, 3) }
    }

    /// つかんで、別の日に動かす。
    private func move(_ event: CalendarEvent, _ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { drag = (event.id, $0.translation) }
            .onEnded { v in
                drag = nil
                let days = Int((v.translation.width / size.width).rounded()) + Int((v.translation.height / size.height).rounded()) * 7
                DispatchQueue.main.async { calendar.shift(event, days: days, minutes: 0) }
            }
    }
}

/// 入りきらなかった日の、すべての予定。
private struct DayList: View {
    @ObservedObject var calendar: CalendarModel
    var day: Date
    var body: some View {
        let events = calendar.events(on: day).sorted { calendar.isBanner($0) && !calendar.isBanner($1) }
        VStack(alignment: .leading, spacing: 4) {
            Text(Dates.day(day)).font(.system(size: 14, weight: .bold)).padding(.bottom, 4)
            ForEach(events) { e in
                EventChip(calendar: calendar, event: e, look: calendar.isBanner(e) ? .bar(before: false, after: false) : .line, spot: "list").frame(height: 22)
            }
        }
        .padding(14).frame(width: 260).foregroundStyle(Theme.ink)
    }
}

// MARK: スクロール

/// マウスのホイールやトラックパッドで、前後へ送る。縦は 1 週ずつ、横は 1 回のなぞりで 1 画面。
private struct WheelCatcher: NSViewRepresentable {
    var vertical: Bool
    var move: @MainActor (Int) -> Void

    func makeNSView(context: Context) -> Catcher { Catcher(vertical, move) }
    func updateNSView(_ view: Catcher, context: Context) { view.move = move }
    static func dismantleNSView(_ view: Catcher, coordinator: ()) { view.stop() }

    final class Catcher: NSView {
        var move: @MainActor (Int) -> Void
        private let vertical: Bool
        private var monitor: Any?
        private var sum: CGFloat = 0
        private var done = false

        init(_ vertical: Bool, _ move: @escaping @MainActor (Int) -> Void) {
            self.vertical = vertical
            self.move = move
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                MainActor.assumeIsolated { self?.take(event) == true } ? nil : event
            }
        }
        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func take(_ event: NSEvent) -> Bool {
            guard let window, event.window === window, window.attachedSheet == nil, bounds.contains(convert(event.locationInWindow, from: nil)) else { return false }
            let (x, y) = (event.scrollingDeltaX, event.scrollingDeltaY)
            if event.phase == .began || event.phase == .mayBegin { sum = 0; done = false }
            if vertical {
                guard abs(y) >= abs(x) else { return true }
                // ホイールは 1 目盛りで 1 週、トラックパッドは動かした長さで決める。
                guard event.hasPreciseScrollingDeltas else { if y != 0 { move(y > 0 ? -1 : 1) }; return true }
                sum += y
                let weeks = Int(sum / 50)
                if weeks != 0 { sum -= CGFloat(weeks) * 50; move(-weeks) }
                return true
            }
            guard abs(x) > abs(y) else { return false }
            guard event.hasPreciseScrollingDeltas else { move(x > 0 ? -1 : 1); return true }
            guard event.momentumPhase.isEmpty, !done else { return true }
            sum += x
            if abs(sum) > 60 { done = true; move(sum > 0 ? -1 : 1) }
            return true
        }
    }
}
