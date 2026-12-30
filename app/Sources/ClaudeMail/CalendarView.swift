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
            if calendar.mode == .week { WeekView(calendar: calendar) } else { MonthView(calendar: calendar) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(item: $calendar.form) { EventForm(calendar: calendar, form: $0) }
    }

    private var bar: some View {
        HStack(spacing: 8) {
            Text(Dates.month(calendar.day)).font(.system(size: 20, weight: .bold)).fixedSize()
            IconButton(title: "前へ", icon: "chevron.left") { calendar.move(-1) }
            IconButton(title: "次へ", icon: "chevron.right") { calendar.move(1) }
            Button("今日") { calendar.day = Date() }.buttonStyle(ActionStyle())
            Spacer()
            if calendar.loading { ProgressView().controlSize(.small) }
            IconButton(title: "予定を読み直す（⌘R）", icon: "arrow.clockwise") { calendar.reload() }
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
                .pickerStyle(.segmented).labelsHidden().frame(width: 120)
        }
        .padding(.horizontal, 18).frame(height: 56)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

private struct EventChip: View {
    @ObservedObject var calendar: CalendarModel
    var event: CalendarEvent
    /// 高さに余裕があれば、時刻と場所も出す。
    var lines = 1

    var body: some View {
        let color = calendar.color(event)
        Button { calendar.edit(event) } label: {
            HStack(alignment: .top, spacing: 5) {
                Rectangle().fill(color).frame(width: 3)
                VStack(alignment: .leading, spacing: 1) {
                    Text(lines == 1 && !calendar.isBanner(event) ? "\(Dates.time(event.start)) \(event.title)" : event.title)
                        .font(.system(size: 12, weight: .semibold)).lineLimit(max(1, lines - 1))
                    if lines > 1 { Text("\(Dates.time(event.start))–\(Dates.time(event.end))").font(.system(size: 12)).lineLimit(1) }
                    if lines > 2, !event.place.isEmpty { Text(event.place).font(.system(size: 12)).lineLimit(1) }
                }
                .padding(.vertical, 1)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.white)
            .background(color)
            .overlay(color.opacity(0.16).allowsHitTesting(false))
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(event.title)
    }
}

private struct WeekView: View {
    @ObservedObject var calendar: CalendarModel
    private let gutter: CGFloat = 48
    /// 窓が高いほど、1 時間を高くする。およそ 13 時間が一度に見える。
    @State private var hour: CGFloat = 48
    @State private var drag: (event: CalendarEvent, day: Date, days: Int, minutes: Int)?

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                Text("終日").font(.system(size: 12)).foregroundStyle(Theme.sub).frame(width: gutter).padding(.top, 48)
                ForEach(calendar.days, id: \.self) { day in
                    VStack(spacing: 2) {
                        DayNumber(calendar: calendar, day: day, showWeekday: true).frame(height: 44)
                        ForEach(calendar.events(on: day, allDay: true)) { EventChip(calendar: calendar, event: $0).frame(height: 20) }
                    }
                    .padding(.horizontal, 2).padding(.bottom, 4).frame(maxWidth: .infinity, alignment: .top)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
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
                        ForEach(calendar.days, id: \.self) { day in column(day).zIndex(drag?.day == day ? 1 : 0) }
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { hour = min(max($0 / 13, 44), 72) }
                .onAppear { scroll.scrollTo(8, anchor: .top) }
            }
        }
    }

    private func column(_ day: Date) -> some View {
        let slots = DayLayout.place(calendar.events(on: day, allDay: false))
        return GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    ForEach(0..<24, id: \.self) { h in
                        Rectangle().fill(Color.white).frame(height: hour)
                            .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { calendar.new(at: calendar.math.date(bySettingHour: h, minute: 0, second: 0, of: day)) }
                    }
                }
                ForEach(slots, id: \.event.id) { slot in
                    let top = y(slot.event.start, day), height = max(y(slot.event.end, day) - top, hour / 2)
                    let width = (geo.size.width - 4) / CGFloat(slot.columns)
                    let moving = drag?.event.id == slot.event.id && drag?.day == day
                    let by = moving ? CGSize(width: CGFloat(drag!.days) * geo.size.width, height: CGFloat(drag!.minutes) / 60 * hour) : .zero
                    EventChip(calendar: calendar, event: moving ? moved(slot.event) : slot.event, lines: height < 36 ? 1 : height < 60 ? 2 : 3)
                        .frame(width: max(width - 2, 8), height: height - 2)
                        .shadow(color: .black.opacity(moving ? 0.25 : 0), radius: 6, y: 3)
                        .testSpot("event:\(slot.event.title)")
                        .offset(x: 2 + width * CGFloat(slot.column) + by.width, y: top + 1 + by.height)
                        .zIndex(moving ? 1 : 0)
                        .highPriorityGesture(move(slot.event, day, geo.size.width), including: calendar.canMove(slot.event) ? .all : .subviews)
                }
                if calendar.math.isDateInToday(day) {
                    TimelineView(.everyMinute) { time in
                        Rectangle().fill(Color(hex: 0xC0392B)).frame(height: 2).offset(y: y(time.date, day)).allowsHitTesting(false)
                    }
                }
            }
        }
        .frame(height: hour * 24).frame(maxWidth: .infinity)
        .overlay(alignment: .leading) { Rectangle().fill(Theme.line).frame(width: 1) }
    }

    /// 予定をつかんで、15 分きざみで日時を動かす。
    private func move(_ event: CalendarEvent, _ day: Date, _ width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .global)
            .onChanged { v in
                let column = calendar.days.firstIndex(of: day) ?? 0
                let days = min(max(Int((v.translation.width / width).rounded()), -column), 6 - column)
                drag = (event, day, days, Int((v.translation.height / hour * 4).rounded()) * 15)
            }
            .onEnded { _ in
                if let d = drag { calendar.shift(d.event, days: d.days, minutes: d.minutes) }
                drag = nil
            }
    }
    private func moved(_ event: CalendarEvent) -> CalendarEvent {
        var e = event
        let by = Double(drag?.minutes ?? 0) * 60
        (e.start, e.end) = (e.start.addingTimeInterval(by), e.end.addingTimeInterval(by))
        return e
    }

    private func y(_ date: Date, _ day: Date) -> CGFloat { min(max(CGFloat(date.timeIntervalSince(day) / 3600), 0), 24) * hour }
}

private struct DayNumber: View {
    @ObservedObject var calendar: CalendarModel
    var day: Date
    var showWeekday: Bool
    var body: some View {
        let today = calendar.math.isDateInToday(day)
        let weekday = calendar.math.component(.weekday, from: day)
        VStack(spacing: 2) {
            if showWeekday { Text(Dates.weekday(day)).font(.system(size: 12)).foregroundStyle(weekday == 1 ? Color(hex: 0xB3362B) : weekday == 7 ? Theme.accent : Theme.sub) }
            Text("\(calendar.math.component(.day, from: day))").font(.system(size: 13, weight: .semibold))
                .foregroundStyle(today ? Color.white : Theme.ink).frame(width: 24, height: 22)
                .background(today ? Theme.accent : .clear, in: RoundedRectangle(cornerRadius: 6))
        }
    }
}

private struct MonthView: View {
    @ObservedObject var calendar: CalendarModel

    var body: some View {
        let days = calendar.days
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(days.prefix(7), id: \.self) { Text(Dates.weekday($0)).font(.system(size: 12)).foregroundStyle(Theme.sub).frame(maxWidth: .infinity) }
            }
            .frame(height: 26)
            GeometryReader { geo in
                let height = geo.size.height / 6
                VStack(spacing: 0) {
                    ForEach(0..<6, id: \.self) { w in
                        HStack(spacing: 0) { ForEach(days[(w * 7)..<(w * 7 + 7)], id: \.self) { cell($0, height) } }.frame(height: height)
                    }
                }
            }
        }
    }

    private func cell(_ day: Date, _ height: CGFloat) -> some View {
        let events = calendar.events(on: day).sorted { calendar.isBanner($0) && !calendar.isBanner($1) }
        let room = max(1, Int((height - 30) / 20))
        let shown = events.count > room ? max(room - 1, 0) : events.count
        let inMonth = calendar.math.isDate(day, equalTo: calendar.day, toGranularity: .month)
        return VStack(spacing: 2) {
            DayNumber(calendar: calendar, day: day, showWeekday: false)
            ForEach(events.prefix(shown)) { EventChip(calendar: calendar, event: $0).frame(height: 18) }
            if events.count > shown {
                Button("ほか \(events.count - shown) 件") { calendar.day = day; calendar.mode = .week }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.accent)
            }
            Spacer(minLength: 0)
        }
        .padding(3).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(inMonth ? Color.white : Theme.ground)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
        .overlay(alignment: .leading) { Rectangle().fill(Theme.line).frame(width: 1) }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { calendar.new(at: day, allDay: true) }
    }
}

private struct EventForm: View {
    @ObservedObject var calendar: CalendarModel
    @State var form: CalendarModel.Form
    @State private var confirming = false

    init(calendar: CalendarModel, form: CalendarModel.Form) {
        self.calendar = calendar
        _form = State(initialValue: form)
    }

    private var info: CalendarInfo? { calendar.calendar(form.calendar) }
    private var canEdit: Bool { info?.canEdit ?? false }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("タイトル", text: $form.title)
                    Toggle("終日", isOn: $form.allDay)
                    DatePicker("開始", selection: $form.start, displayedComponents: form.allDay ? .date : [.date, .hourAndMinute])
                    DatePicker("終了", selection: $form.end, in: form.start..., displayedComponents: form.allDay ? .date : [.date, .hourAndMinute])
                    if form.old == nil {
                        Picker("繰り返し", selection: $form.repeats) { ForEach(Repeat.allCases) { Text($0.rawValue).tag($0) } }
                        Picker("カレンダー", selection: $form.calendar) { ForEach(calendar.calendars.filter(\.canEdit)) { Text($0.name).tag($0.id) } }
                    } else {
                        LabeledContent("カレンダー", value: info?.name ?? "")
                    }
                    TextField("場所", text: $form.place)
                    TextField("メモ", text: $form.note, axis: .vertical).lineLimit(3...8)
                }
                .disabled(!canEdit)
                if let old = form.old, canEdit, old.seriesID != nil || !old.guests.isEmpty {
                    Section {
                        if old.seriesID != nil {
                            Picker("変える・消す範囲", selection: $form.series) { Text("この予定だけ").tag(false); Text("繰り返しのすべて").tag(true) }
                            if form.series { Text("日付は変わりません。時刻、長さ、内容が、すべての回で変わります。").font(.system(size: 12)).foregroundStyle(Theme.sub) }
                        }
                        if !old.guests.isEmpty { Toggle("参加者にメールで知らせる", isOn: $form.notify) }
                    }
                }
                if let guests = form.old?.guests, !guests.isEmpty { Section { LabeledContent("参加者", value: guests.joined(separator: "、")) } }
            }
            .formStyle(.grouped)
            .environment(\.locale, Locale(identifier: "ja_JP"))
            if let error = calendar.formError { Text(error).font(.system(size: 12)).foregroundStyle(Color(hex: 0xB3362B)).padding(.horizontal, 20) }
            HStack {
                if form.old != nil, canEdit { Button("削除", role: .destructive) { confirming = true } }
                if !canEdit { Text("見るだけのカレンダーです").font(.system(size: 12)).foregroundStyle(Theme.sub) }
                Spacer()
                if calendar.busy { ProgressView().controlSize(.small) }
                Button(canEdit ? "やめる" : "閉じる") { calendar.form = nil }.keyboardShortcut(.cancelAction)
                if canEdit { Button("保存") { calendar.save(form) }.keyboardShortcut(.defaultAction) }
            }
            .disabled(calendar.busy).padding(16)
        }
        .frame(width: 460, height: 560)
        .onAppear { calendar.formError = nil }
        .onChange(of: form.start) { old, new in form.end = form.end.addingTimeInterval(new.timeIntervalSince(old)) }
        .onChange(of: form.allDay) { if !form.allDay, form.end <= form.start { form.end = form.start.addingTimeInterval(3600) } }
        .confirmationDialog(form.series ? "繰り返しの予定を、すべての回で削除しますか？" : "この予定を削除しますか？", isPresented: $confirming) {
            Button("削除", role: .destructive) { calendar.delete(form) }
            Button("やめる", role: .cancel) {}
        }
    }
}
