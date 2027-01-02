import AppKit
import ClaudeMailCore
import QuickLookUI
import SwiftUI

/// 予定を押すと出る吹き出し。
struct EventCard: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var calendar: CalendarModel
    var event: CalendarEvent
    @State private var rule: String?
    @State private var height: CGFloat = 80

    private var info: CalendarInfo? { calendar.calendar(event.calendar) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                Spacer()
                if info?.canEdit == true {
                    IconButton(title: "編集", icon: "pencil") { calendar.edit(event) }
                    IconButton(title: "削除", icon: "trash") {
                        let event = event
                        calendar.opened = nil
                        DispatchQueue.main.async { calendar.askDelete(event) }
                    }
                }
                IconButton(title: "閉じる", icon: "xmark") { calendar.opened = nil }
            }
            .padding(.horizontal, 8).padding(.top, 6)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top, spacing: 14) {
                        RoundedRectangle(cornerRadius: 4).fill(Color(css: calendar.color(event))).frame(width: 16, height: 16).padding(.top, 5).frame(width: 20)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(event.title).font(.system(size: 20, weight: .semibold)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                            Text(time).font(.system(size: 13))
                            if let rule { Text(rule).font(.system(size: 13)).foregroundStyle(Theme.sub) }
                        }
                    }
                    if let link = event.meeting.flatMap(URL.init) { line("video") { Link("ビデオ会議に参加", destination: link) } }
                    if !event.place.isEmpty {
                        line("mappin.and.ellipse") {
                            if let map = Self.map(event.place) { Link(event.place, destination: map).multilineTextAlignment(.leading) } else { Text(event.place) }
                        }
                    }
                    if !event.shortNote.isEmpty { line("text.alignleft") { Text(Self.linked(event.shortNote)).textSelection(.enabled) } }
                    if !event.allFiles.isEmpty { line("paperclip") { EventFiles(files: event.allFiles, account: info?.account ?? "") } }
                    if !event.guests.isEmpty { line("person.2") { Text("参加者 \(event.guests.count) 人\n" + event.guests.joined(separator: "、")).foregroundStyle(Theme.ink) } }
                    if let info { line("calendar") { Text(info.name == info.account ? model.label(info.account) : "\(info.name)（\(model.label(info.account))）") } }
                }
                .padding(EdgeInsets(top: 2, leading: 16, bottom: 18, trailing: 16))
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .frame(height: min(height, 480))
        }
        .frame(width: 400).foregroundStyle(Theme.ink).background(Color.white)
        .task {
            let (r, state) = await calendar.rule(of: event)
            if event.seriesID != nil { rule = r?.text(calendar: calendar.math) ?? (state == .complex ? "定期的な予定" : nil) }
        }
    }

    private var time: String {
        let c = calendar.math
        if event.allDay {
            let last = calendar.plus(-1, event.end)
            return c.isDate(event.start, inSameDayAs: last) ? Dates.full(event.start) : "\(Dates.full(event.start)) 〜 \(Dates.day(last))"
        }
        return "\(Dates.full(event.start)) \(Dates.time(event.start)) 〜 " + (c.isDate(event.start, inSameDayAs: event.end) ? Dates.time(event.end) : Dates.point(event.end))
    }
    private func line(_ icon: String, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.system(size: 14)).foregroundStyle(Theme.sub).frame(width: 20, height: 18)
            content().font(.system(size: 13)).lineSpacing(3).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private static func map(_ place: String) -> URL? {
        if place.hasPrefix("https://") { return URL(string: place) }
        var c = URLComponents(string: "https://www.google.com/maps/search/")
        c?.queryItems = [URLQueryItem(name: "api", value: "1"), URLQueryItem(name: "query", value: place)]
        return c?.url
    }
    static func linked(_ text: String) -> AttributedString {
        var out = AttributedString(text)
        let found = (try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue))?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
        for m in found {
            if let url = m.url, ["https", "http", "mailto"].contains(url.scheme ?? ""), let r = Range(m.range, in: out) { out[r].link = url }
        }
        return out
    }
}

/// 予定に付いたファイル。写真は、許可があればその場に出す。
struct EventFiles: View {
    @EnvironmentObject var model: AppModel
    var files: [EventFile]
    var account: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(files) { FileItem(file: $0, account: account) }
            if files.contains(where: { $0.driveID != nil }), !model.driveAccounts.contains(account) {
                HStack(spacing: 8) {
                    Text("ここで中身を見るには、Google ドライブを読む許可が要ります。").font(.system(size: 12)).foregroundStyle(Theme.sub).fixedSize(horizontal: false, vertical: true)
                    Button("許可する") { model.addAccount(hint: account, drive: true) }.buttonStyle(ActionStyle(small: true)).disabled(model.signingIn)
                }
            }
        }
    }

    private struct FileItem: View {
        @EnvironmentObject var model: AppModel
        var file: EventFile
        var account: String
        @State private var image: NSImage?
        @State private var working = false
        @State private var problem: String?

        private var allowed: Bool { model.driveAccounts.contains(account) }

        var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                Button(action: open) {
                    VStack(alignment: .leading, spacing: 6) {
                        if let image {
                            Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: 300, maxHeight: 170, alignment: .leading).clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        HStack(spacing: 6) {
                            Image(systemName: image == nil ? "doc" : "photo").foregroundStyle(Theme.sub)
                            Text(file.title).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                            if working { ProgressView().controlSize(.mini) }
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(allowed && file.driveID != nil ? "大きく見る" : "ブラウザーで開く")
                .contextMenu { if let url = web { Button("ブラウザーで開く") { NSWorkspace.shared.open(url) } } }
                if let problem {
                    HStack(spacing: 8) {
                        Text(problem).font(.system(size: 12)).foregroundStyle(Theme.sub).fixedSize(horizontal: false, vertical: true)
                        if let url = web { Button("ブラウザーで開く") { NSWorkspace.shared.open(url) }.buttonStyle(ActionStyle(small: true)) }
                    }
                }
            }
            .task(id: allowed) { if allowed, let url = await load(small: true) { image = NSImage(contentsOf: url) } }
        }

        private var web: URL? { URL(string: file.url).flatMap { ["https", "http"].contains($0.scheme ?? "") ? $0 : nil } }

        private func open() {
            guard allowed, file.driveID != nil else {
                if let web { NSWorkspace.shared.open(web) }
                return
            }
            Task { if let url = await load(small: false) { PreviewWindow.show(url, title: file.title) } }
        }
        private func load(small: Bool) async -> URL? {
            guard let id = file.driveID else { return nil }
            working = true
            defer { working = false }
            do {
                problem = nil
                return try await model.driveFile(id, account: account, small: small)
            } catch {
                if error is CancellationError { return nil }
                switch (error as? GoogleError)?.kind {
                case .needsPermission: model.driveAccounts.remove(account)
                case .notFound: problem = "\(model.label(account)) では、このファイルを見られません。"
                default: problem = error.localizedDescription
                }
                return nil
            }
        }
    }
}

/// ファイルを大きく見る窓。
@MainActor
enum PreviewWindow {
    private(set) static var window: NSWindow?
    static func show(_ url: URL, title: String) {
        let w = window ?? {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 640), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.center()
            window = w
            return w
        }()
        guard let view = QLPreviewView(frame: .zero, style: .normal) else { return }
        view.shouldCloseWithWindow = false
        view.previewItem = url as NSURL
        w.contentView = view
        w.title = title
        w.makeKeyAndOrderFront(nil)
    }
}

// MARK: 入力

/// 空いた所を押したときの、小さな入力欄。
struct QuickForm: View {
    @ObservedObject var calendar: CalendarModel
    @State var form: CalendarModel.Form
    @FocusState private var focused: Bool

    init(calendar: CalendarModel, form: CalendarModel.Form) {
        self.calendar = calendar
        _form = State(initialValue: form)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            TitleField(text: $form.title, size: 18).focused($focused).onSubmit(save)
            WhenFields(calendar: calendar, form: $form)
            CalendarPicker(calendar: calendar, form: $form)
            if let error = calendar.formError { Text(error).font(.system(size: 12)).foregroundStyle(Color(hex: 0xB3362B)).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button("くわしく入力…") { calendar.expand(form) }.buttonStyle(ActionStyle())
                Spacer()
                if calendar.busy { ProgressView().controlSize(.small) }
                Button("保存", action: save).buttonStyle(ActionStyle(primary: true)).disabled(calendar.busy)
            }
        }
        .padding(18).frame(width: 440).foregroundStyle(Theme.ink).background(Color.white)
        .onAppear { calendar.formError = nil; focused = true }
    }
    private func save() {
        // 続けて Enter を押しても、2 つ作らない。
        guard !calendar.busy else { return }
        calendar.save(form, scope: .one)
    }
}

/// 予定の追加と編集。
struct EventEditor: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var calendar: CalendarModel
    @State var form: CalendarModel.Form
    @FocusState private var focused: Bool

    init(calendar: CalendarModel, form: CalendarModel.Form) {
        self.calendar = calendar
        _form = State(initialValue: form)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    TitleField(text: $form.title, size: 22).focused($focused)
                    row("clock") { WhenFields(calendar: calendar, form: $form) }
                    row("calendar") { CalendarPicker(calendar: calendar, form: $form) }
                    row("mappin.and.ellipse") { BoxField(title: "場所を追加", text: $form.place) }
                    row("text.alignleft") {
                        TextEditor(text: $form.note).font(.system(size: 13)).scrollContentBackground(.hidden).padding(6).frame(height: 130)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
                            .overlay(alignment: .topLeading) { if form.note.isEmpty { Text("説明を追加").font(.system(size: 13)).foregroundStyle(Color(nsColor: .placeholderTextColor)).padding(.leading, 11).padding(.top, 6).allowsHitTesting(false) } }
                            .accessibilityLabel("説明")
                    }
                    if let guests = form.old?.guests, !guests.isEmpty {
                        row("person.2") {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(guests.joined(separator: "、")).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                                Toggle("変更を参加者にメールで知らせる", isOn: $form.notify).font(.system(size: 13))
                            }
                            .padding(.top, 7)
                        }
                    }
                    if let old = form.old, !old.allFiles.isEmpty {
                        row("paperclip") { EventFiles(files: old.allFiles, account: calendar.calendar(old.calendar)?.account ?? "").padding(.top, 6) }
                    }
                }
                .padding(24)
            }
            Rectangle().fill(Theme.line).frame(height: 1)
            if let error = calendar.formError {
                Text(error).font(.system(size: 12)).foregroundStyle(Color(hex: 0xB3362B)).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 24).padding(.top, 10)
            }
            HStack(spacing: 10) {
                if let old = form.old { Button("削除") { calendar.askDelete(old) }.buttonStyle(ActionStyle()) }
                Spacer()
                if calendar.busy { ProgressView().controlSize(.small) }
                Button("キャンセル") { calendar.form = nil }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Button("保存") { calendar.commit(form) }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction).disabled(form.ruleState == .loading)
            }
            .disabled(calendar.busy).padding(.horizontal, 24).padding(.vertical, 14)
        }
        .frame(width: 620, height: 600).foregroundStyle(Theme.ink).background(Color.white)
        .onAppear { calendar.formError = nil; focused = form.old == nil }
        .task {
            guard form.ruleState == .loading, let old = form.old else { return }
            let (rule, state) = await calendar.rule(of: old)
            // 読んでいる間に日付を変えていたら、曜日なども合わせる。
            form.oldRule = rule
            form.rule = rule?.moved(from: old.start, to: form.start, calendar: calendar.math)
            form.ruleState = state
        }
    }

    private func row(_ icon: String, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.system(size: 15)).foregroundStyle(Theme.sub).frame(width: 20, height: 34)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct TitleField: View {
    @Binding var text: String
    var size: CGFloat
    var body: some View {
        TextField("タイトルを追加", text: $text).textFieldStyle(.plain).font(.system(size: size)).padding(.bottom, 6)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.accent).frame(height: 2) }
    }
}
private struct BoxField: View {
    var title: String
    @Binding var text: String
    var body: some View {
        TextField(title, text: $text).textFieldStyle(.plain).font(.system(size: 13)).padding(.horizontal, 10).frame(height: 34)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
    }
}

/// 日付、時刻、終日、繰り返し。
private struct WhenFields: View {
    @ObservedObject var calendar: CalendarModel
    @Binding var form: CalendarModel.Form
    @State private var custom = false

    private var sameDay: Bool { calendar.math.isDate(form.start, inSameDayAs: form.end) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                DateButton(title: "開始日", calendar: calendar, date: form.start) { setStart(join($0, form.start)) }
                if !form.allDay { TimeButton(title: "開始時刻", calendar: calendar, date: form.start, from: nil) { setStart($0) } }
                Text("〜").foregroundStyle(Theme.sub)
                if !form.allDay { TimeButton(title: "終了時刻", calendar: calendar, date: form.end, from: sameDay ? form.start : nil) { setEnd($0) } }
                if form.allDay || !sameDay { DateButton(title: "終了日", calendar: calendar, date: form.end) { setEnd(join($0, form.end)) } }
            }
            HStack(spacing: 14) {
                Toggle("終日", isOn: Binding(get: { form.allDay }, set: setAllDay)).font(.system(size: 13)).toggleStyle(.checkbox)
                if !form.allDay, sameDay { Button("別の日まで") { setEnd(calendar.plus(1, form.end)) }.buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.accent) }
                repeats
            }
        }
    }

    private var repeats: some View {
        Menu {
            Button("繰り返さない") { form.rule = nil; form.ruleState = .known }
            Divider()
            ForEach(Array(Recurrence.presets(form.start, calendar: calendar.math).enumerated()), id: \.offset) { _, r in
                Button(r.text(calendar: calendar.math)) { form.rule = r; form.ruleState = .known }
            }
            Divider()
            Button("カスタム…") { DispatchQueue.main.async { custom = true } }
        } label: {
            Text(form.ruleState == .loading ? "読み込み中…" : form.ruleState == .complex ? "細かい繰り返し（このまま）" : form.rule?.text(calendar: calendar.math) ?? "繰り返さない")
        }
        .fixedSize().disabled(form.ruleState == .loading).accessibilityLabel("繰り返し")
        .popover(isPresented: $custom, arrowEdge: .bottom) {
            RuleEditor(calendar: calendar, start: form.start, rule: form.rule) { form.rule = $0; form.ruleState = .known; custom = false } cancel: { custom = false }
        }
    }

    /// 日付は `day`、時刻は `time` から取る。
    private func join(_ day: Date, _ time: Date) -> Date {
        let t = calendar.math.dateComponents([.hour, .minute], from: time)
        return calendar.math.date(bySettingHour: t.hour!, minute: t.minute!, second: 0, of: day) ?? day
    }
    /// 開始を動かすと、長さを保って終わりも動く。
    private func setStart(_ d: Date) {
        form.rule = form.rule?.moved(from: form.start, to: d, calendar: calendar.math)
        if form.allDay {
            let days = calendar.math.dateComponents([.day], from: calendar.math.startOfDay(for: form.start), to: calendar.math.startOfDay(for: d)).day!
            form.end = calendar.plus(days, form.end)
        } else { form.end = d.addingTimeInterval(form.end.timeIntervalSince(form.start)) }
        form.start = d
    }
    private func setEnd(_ d: Date) { form.end = form.allDay ? max(d, form.start) : d > form.start ? d : form.start.addingTimeInterval(900) }
    private func setAllDay(_ on: Bool) {
        form.allDay = on
        guard !on else {
            // 0 時ちょうどに終わる予定は、前の日まで。
            if form.end > form.start, form.end == calendar.math.startOfDay(for: form.end) { form.end = calendar.plus(-1, form.end) }
            return
        }
        // 終日から戻したときは、区切りのよい 1 時間にする。
        if calendar.math.component(.hour, from: form.start) == 0 { form.start = calendar.math.date(bySettingHour: 9, minute: 0, second: 0, of: form.start)! }
        form.end = max(join(form.end, form.start), form.start).addingTimeInterval(3600)
    }
}

private struct FieldLook: ViewModifier {
    func body(content: Content) -> some View {
        content.font(.system(size: 13)).padding(.horizontal, 10).frame(height: 32).background(Theme.ground, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
    }
}

/// 押すと小さな月が出て、日付を選べる。
private struct DateButton: View {
    var title: String
    @ObservedObject var calendar: CalendarModel
    var date: Date
    var pick: (Date) -> Void
    @State private var open = false
    var body: some View {
        Button { open = true } label: { Text(Dates.full(date)).fixedSize().modifier(FieldLook()) }.buttonStyle(.plain)
            .accessibilityLabel("\(title) \(Dates.full(date))")
            .popover(isPresented: $open, arrowEdge: .bottom) {
                MiniMonth(calendar: calendar, picked: date) { pick($0); open = false }.padding(12).frame(width: 240).background(Color.white)
            }
    }
}

/// 押すと 15 分きざみの一覧が出る。打ち込むこともできる。
private struct TimeButton: View {
    var title: String
    @ObservedObject var calendar: CalendarModel
    var date: Date
    /// 終わりの時刻なら、始まり。長さも出す。
    var from: Date?
    var pick: (Date) -> Void
    @State private var open = false
    @State private var text = ""

    private var choices: [Date] {
        if let from { return (1..<96).map { from.addingTimeInterval(Double($0) * 900) }.filter { calendar.math.isDate($0, inSameDayAs: from) } }
        let day = calendar.math.startOfDay(for: date)
        return (0..<96).map { day.addingTimeInterval(Double($0) * 900) }
    }

    var body: some View {
        Button { text = Dates.time(date); open = true } label: { Text(Dates.time(date)).monospacedDigit().fixedSize().modifier(FieldLook()) }.buttonStyle(.plain)
            .accessibilityLabel("\(title) \(Dates.time(date))")
            .popover(isPresented: $open, arrowEdge: .bottom) {
                VStack(spacing: 0) {
                    TextField("例 930", text: $text).textFieldStyle(.roundedBorder).padding(8).onSubmit {
                        if let d = typed { pick(d); open = false }
                    }
                    ScrollViewReader { scroll in
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(choices, id: \.self) { d in
                                    Button { pick(d); open = false } label: {
                                        HStack {
                                            Text(Dates.time(d)).monospacedDigit()
                                            if let from { Text(Self.length(d.timeIntervalSince(from))).foregroundStyle(Theme.sub) }
                                            Spacer()
                                        }
                                        .font(.system(size: 13)).padding(.horizontal, 12).frame(height: 28)
                                        .background(d == date ? Theme.selected : .clear).contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain).id(d)
                                }
                            }
                        }
                        .onAppear { if let near = choices.last(where: { $0 <= date }) { scroll.scrollTo(near, anchor: .center) } }
                    }
                }
                .frame(width: 170, height: 260).foregroundStyle(Theme.ink).background(Color.white)
            }
    }

    /// 「930」「9:30」「9」を読む。
    private var typed: Date? {
        let s = (text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text).trimmingCharacters(in: .whitespaces)
        let parts = s.split(separator: ":").map(String.init)
        var (h, m): (Int?, Int?) = (Int(parts.first ?? ""), 0)
        if parts.count == 2 { m = Int(parts[1]) } else if s.count > 2, let n = Int(s) { (h, m) = (n / 100, n % 100) }
        guard let h, let m, (0..<24).contains(h), (0..<60).contains(m) else { return nil }
        return calendar.math.date(bySettingHour: h, minute: m, second: 0, of: date)
    }
    private static func length(_ t: TimeInterval) -> String {
        let m = Int(t / 60)
        return m < 60 ? "\(m)分" : m % 60 == 0 ? "\(m / 60)時間" : "\(m / 60)時間\(m % 60)分"
    }
}

/// 色の付いた印で、どのカレンダーかを選ぶ。編集では、同じアカウントの中だけで移せる。
private struct CalendarPicker: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var calendar: CalendarModel
    @Binding var form: CalendarModel.Form

    var body: some View {
        let now = calendar.calendar(form.calendar)
        let account = form.old.flatMap { calendar.calendar($0.calendar)?.account }
        let accounts = model.accounts.filter { account == nil || $0.email == account }
        HStack(spacing: 8) {
            Circle().fill(Color(css: now?.color)).frame(width: 12, height: 12)
            Menu {
                ForEach(accounts) { a in
                    Section(a.label) {
                        ForEach(calendar.calendars.filter { $0.account == a.email && $0.canEdit }) { c in
                            Button { form.calendar = c.id } label: { Label { Text(c.name) } icon: { Image(nsImage: Self.dot(c.color)) } }
                        }
                    }
                }
            } label: { Text(now?.name ?? "") }
            .labelStyle(.titleAndIcon).fixedSize().accessibilityLabel("カレンダー")
            if let now, model.accounts.count > 1 { Text(model.label(now.account)).font(.system(size: 12)).foregroundStyle(Theme.sub) }
        }
        .frame(minHeight: 34)
    }
    private static func dot(_ css: String) -> NSImage {
        let image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { NSColor(Color(css: css)).setFill(); NSBezierPath(ovalIn: $0).fill(); return true }
        image.isTemplate = false
        return image
    }
}

/// 繰り返しの細かい決まり。
private struct RuleEditor: View {
    enum Unit: String, CaseIterable { case day = "日", week = "週間", month = "か月", year = "年" }
    enum Finish: String, CaseIterable { case never = "なし", on = "終了日", count = "回数" }
    @ObservedObject var calendar: CalendarModel
    var start: Date
    var done: (Recurrence) -> Void
    var cancel: () -> Void
    @State private var every: Int
    @State private var unit: Unit
    @State private var days: Set<Int>
    @State private var monthly: Recurrence.Unit
    @State private var finish: Finish
    @State private var until: Date
    @State private var count: Int

    init(calendar: CalendarModel, start: Date, rule: Recurrence?, done: @escaping (Recurrence) -> Void, cancel: @escaping () -> Void) {
        self.calendar = calendar
        self.start = start
        self.done = done
        self.cancel = cancel
        let c = calendar.math
        let r = rule ?? Recurrence(.weekly([c.component(.weekday, from: start)]))
        _every = State(initialValue: r.every)
        _days = State(initialValue: [c.component(.weekday, from: start)])
        _monthly = State(initialValue: .monthlyDay(c.component(.day, from: start)))
        switch r.unit {
        case .daily: _unit = State(initialValue: .day)
        case .weekly(let d): _unit = State(initialValue: .week); _days = State(initialValue: d)
        case .monthlyDay, .monthlyWeek: _unit = State(initialValue: .month); _monthly = State(initialValue: r.unit)
        case .yearly: _unit = State(initialValue: .year)
        }
        _until = State(initialValue: c.date(byAdding: .month, value: 3, to: start)!)
        _count = State(initialValue: 10)
        switch r.end {
        case .never: _finish = State(initialValue: .never)
        case .on(let d): _finish = State(initialValue: .on); _until = State(initialValue: d)
        case .count(let n): _finish = State(initialValue: .count); _count = State(initialValue: n)
        }
    }

    private var rule: Recurrence {
        let c = calendar.math
        let u: Recurrence.Unit
        switch unit {
        case .day: u = .daily
        case .week: u = .weekly(days)
        case .month: u = monthly
        case .year: u = .yearly(month: c.component(.month, from: start), day: c.component(.day, from: start))
        }
        return Recurrence(u, every: every, end: finish == .never ? .never : finish == .on ? .on(max(until, start)) : .count(count))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("繰り返しのカスタム").font(.system(size: 15, weight: .bold))
            HStack(spacing: 8) {
                Stepper(value: $every, in: 1...99) { Text("\(every)").font(.system(size: 13)).monospacedDigit().frame(width: 24, alignment: .trailing) }.accessibilityLabel("間隔")
                Picker("単位", selection: $unit) { ForEach(Unit.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.labelsHidden().fixedSize()
                Text("ごと").font(.system(size: 13))
            }
            if unit == .week {
                HStack(spacing: 6) {
                    ForEach(1...7, id: \.self) { d in
                        let on = days.contains(d)
                        Button { if on { if days.count > 1 { days.remove(d) } } else { days.insert(d) } } label: {
                            Text(Recurrence.weekdayNames[d - 1]).font(.system(size: 13, weight: .medium)).frame(width: 30, height: 30)
                                .foregroundStyle(on ? Color.white : Theme.ink).background(on ? Theme.accent : Theme.side, in: Circle())
                        }
                        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            if unit == .month {
                let choices = Recurrence.presets(start, calendar: calendar.math).filter { if case .monthlyDay = $0.unit { return true }; if case .monthlyWeek = $0.unit { return true }; return false }
                ForEach(choices, id: \.unit.name) { r in
                    Button { monthly = r.unit } label: {
                        HStack(spacing: 6) { Image(systemName: monthly == r.unit ? "largecircle.fill.circle" : "circle").foregroundStyle(Theme.accent); Text(r.text(calendar: calendar.math)) }.font(.system(size: 13)).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 8) {
                Picker("終わり", selection: $finish) { ForEach(Finish.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.font(.system(size: 13)).fixedSize()
                if finish == .on { DateButton(title: "終了日", calendar: calendar, date: until) { until = $0 } }
                if finish == .count { Stepper("\(count) 回", value: $count, in: 1...400).font(.system(size: 13)) }
            }
            .frame(minHeight: 32)
            Text(rule.text(calendar: calendar.math)).font(.system(size: 12)).foregroundStyle(Theme.sub)
            HStack {
                Spacer()
                Button("キャンセル", action: cancel).buttonStyle(ActionStyle())
                Button("完了") { done(rule) }.buttonStyle(ActionStyle(primary: true))
            }
        }
        .padding(18).frame(width: 340).foregroundStyle(Theme.ink).background(Color.white)
    }
}
private extension Recurrence.Unit { var name: String { "\(self)" } }

/// 日付を選ぶ小さな月。
struct MiniMonth: View {
    @ObservedObject var calendar: CalendarModel
    var picked: Date
    var pick: (Date) -> Void
    /// 見ている月。nil なら、選んでいる日の月。
    @State private var page: Date?

    var body: some View {
        let c = calendar.math
        let month = c.dateInterval(of: .month, for: page ?? picked)!.start
        let first = c.dateInterval(of: .weekOfYear, for: month)!.start
        VStack(spacing: 2) {
            HStack(spacing: 0) {
                Text(Dates.month(month)).font(.system(size: 13, weight: .semibold)).padding(.leading, 6)
                Spacer()
                IconButton(title: "前の月", icon: "chevron.left") { page = c.date(byAdding: .month, value: -1, to: month) }
                IconButton(title: "次の月", icon: "chevron.right") { page = c.date(byAdding: .month, value: 1, to: month) }
            }
            HStack(spacing: 0) { ForEach(Recurrence.weekdayNames, id: \.self) { Text($0).font(.system(size: 12)).foregroundStyle(Theme.sub).frame(maxWidth: .infinity) } }
            ForEach(0..<6, id: \.self) { w in
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { i in
                        let d = calendar.plus(w * 7 + i, first)
                        let (today, on) = (c.isDateInToday(d), c.isDate(d, inSameDayAs: picked))
                        Button { pick(d) } label: {
                            Text("\(c.component(.day, from: d))").font(.system(size: 12)).monospacedDigit()
                                .foregroundStyle(today ? Color.white : c.isDate(d, equalTo: month, toGranularity: .month) ? Theme.ink : Theme.sub.opacity(0.7))
                                .frame(width: 24, height: 24).background(today ? Theme.accent : on ? Theme.selected : .clear, in: Circle())
                                .frame(maxWidth: .infinity).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel(Dates.full(d))
                    }
                }
            }
        }
        .onChange(of: picked) { page = nil }
    }
}
