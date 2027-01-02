import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct CalendarInfo: Identifiable, Equatable, Codable {
    public var id: String { "\(account)/\(calendarID)" }
    public var account: String
    public var calendarID: String
    public var name: String
    public var color: String
    public var isPrimary: Bool
    public var canEdit: Bool
    public var shownInGoogle: Bool
}

public struct CalendarEvent: Identifiable, Equatable, Codable {
    public var id: String { "\(calendar)/\(eventID)" }
    /// `CalendarInfo.id`
    public var calendar: String
    public var eventID: String
    public var title: String
    public var start: Date
    /// 終日の予定では、最後の日の翌日 0 時。
    public var end: Date
    public var allDay: Bool
    public var place = ""
    public var note = ""
    public var guests: [String] = []
    /// 繰り返しの予定なら、その元の番号。
    public var seriesID: String?
    public var files: [EventFile] = []
    /// この予定だけに付けた色。
    public var color: String?
    /// ビデオ会議のリンク。
    public var meeting: String?

    public init(calendar: String, eventID: String, title: String, start: Date, end: Date, allDay: Bool,
                place: String = "", note: String = "", guests: [String] = [], seriesID: String? = nil,
                files: [EventFile] = [], color: String? = nil, meeting: String? = nil) {
        self.calendar = calendar
        self.eventID = eventID
        self.title = title
        self.start = start
        self.end = end
        self.allDay = allDay
        self.place = place
        self.note = note
        self.guests = guests
        self.seriesID = seriesID
        self.files = files
        self.color = color
        self.meeting = meeting
    }

    /// 書式を外したメモ。
    public var plainNote: String { HTMLText.plain(note.replacingOccurrences(of: "\n", with: "<br>")) }
    /// 添付として見せるドライブのリンクの行を除いたメモ。
    public var shortNote: String {
        plainNote.components(separatedBy: "\n").filter {
            EventFile.inNote($0).isEmpty && $0.range(of: #"^[―—ー\-\s]*添付ファイル[―—ー\-\s]*$"#, options: .regularExpression) == nil
        }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// 添付と、メモに書かれたドライブのファイル。
    public var allFiles: [EventFile] {
        var seen = Set<String>()
        return (files + EventFile.inNote(plainNote)).filter { seen.insert($0.driveID ?? $0.url).inserted }
    }
}

/// 繰り返しの予定を、どこまで変えるか。
public enum SeriesScope: Equatable { case one, following, all }
public enum RuleEdit: Equatable { case keep, set(Recurrence?) }

public struct CalendarAPI: Sendable {
    public let session: GoogleSession
    public let account: String
    let zone: TimeZone

    public init(session: GoogleSession, account: String, zone: TimeZone = .current) {
        self.session = session
        self.account = account
        self.zone = zone
    }

    private func url(_ path: String, _ query: [(String, String)] = []) -> URL {
        Form.url(URL(string: session.endpoints.calendar.absoluteString + "/calendar/v3/" + path)!, query)
    }
    private func events(_ calendar: CalendarInfo) -> String { "calendars/\(Form.escape(calendar.calendarID))/events" }

    public func calendars() async throws -> [CalendarInfo] {
        struct Reply: Decodable {
            struct Item: Decodable {
                var id: String; var summary: String?; var summaryOverride: String?; var backgroundColor: String?
                var primary: Bool?; var accessRole: String?; var selected: Bool?
            }
            var items: [Item]?
        }
        return try await session.json(Reply.self, url("users/me/calendarList", [("maxResults", "250")])).items?.map {
            CalendarInfo(account: account, calendarID: $0.id, name: $0.summaryOverride ?? $0.summary ?? $0.id, color: $0.backgroundColor ?? "#0B5C7A",
                         isPrimary: $0.primary ?? false, canEdit: ["owner", "writer"].contains($0.accessRole), shownInGoogle: $0.selected ?? false)
        } ?? []
    }

    struct When: Decodable { var date: String?; var dateTime: String?; var timeZone: String? }
    struct EventDTO: Decodable {
        struct Guest: Decodable { var email: String?; var displayName: String?; var `self`: Bool?; var resource: Bool? }
        var id: String; var status: String?; var summary: String?; var location: String?; var description: String?
        struct File: Decodable { var title: String?; var fileUrl: String?; var fileId: String? }
        var start: When?; var end: When?; var attendees: [Guest]?; var recurringEventId: String?
        var originalStartTime: When?; var attachments: [File]?; var colorId: String?; var hangoutLink: String?
    }

    public func list(_ calendar: CalendarInfo, from: Date, to: Date) async throws -> [CalendarEvent] {
        struct Reply: Decodable { var items: [EventDTO]?; var nextPageToken: String? }
        var found: [CalendarEvent] = [], page: String?
        repeat {
            var q = [("timeMin", Self.stamp(from)), ("timeMax", Self.stamp(to)), ("singleEvents", "true"), ("orderBy", "startTime"), ("maxResults", "2500")]
            if let page { q.append(("pageToken", page)) }
            let reply = try await session.json(Reply.self, url(events(calendar), q))
            found += (reply.items ?? []).compactMap { event($0, calendar) }
            page = reply.nextPageToken
        } while page != nil
        return found
    }

    /// `since` より後に、足す・直す・消すのどれかがあったか。予定そのものは読まない。
    public func changed(_ calendar: CalendarInfo, since: Date) async throws -> Bool {
        struct Reply: Decodable { struct Item: Decodable {}; var items: [Item]?; var nextPageToken: String? }
        do {
            let reply = try await session.json(Reply.self, url(events(calendar), [
                ("updatedMin", Self.stamp(since)), ("showDeleted", "true"), ("maxResults", "1"), ("fields", "nextPageToken,items(id)"),
            ]))
            return reply.items?.isEmpty == false || reply.nextPageToken != nil
        } catch let e as GoogleError where e.kind == .notFound { return true } // 間が空きすぎて、変化を答えてもらえない。
    }

    func event(_ e: EventDTO, _ calendar: CalendarInfo) -> CalendarEvent? {
        guard e.status != "cancelled", let start = date(e.start), let end = date(e.end) else { return nil }
        return CalendarEvent(calendar: calendar.id, eventID: e.id, title: e.summary ?? "（タイトルなし）", start: start, end: end,
                             allDay: e.start?.date != nil, place: e.location ?? "", note: e.description ?? "",
                             guests: (e.attendees ?? []).filter { $0.`self` != true && $0.resource != true }.compactMap { $0.displayName ?? $0.email },
                             seriesID: e.recurringEventId,
                             files: (e.attachments ?? []).compactMap { f in f.fileUrl.map { EventFile(title: f.title ?? "添付ファイル", url: $0, driveID: f.fileId) } },
                             color: e.colorId.flatMap { Self.eventColors[$0] }, meeting: e.hangoutLink)
    }

    /// Google カレンダーの画面で、予定ごとに選べる 11 色。
    private static let eventColors = ["1": "#7986CB", "2": "#33B679", "3": "#8E24AA", "4": "#E67C73", "5": "#F6BF26", "6": "#F4511E",
                                      "7": "#039BE5", "8": "#616161", "9": "#3F51B5", "10": "#0B8043", "11": "#D50000"]

    var math: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        return c
    }
    private func one(_ calendar: CalendarInfo, _ id: String, _ query: [(String, String)] = []) -> URL { url(events(calendar) + "/" + Form.escape(id), query) }
    private func options(_ notify: Bool) -> [(String, String)] { [("sendUpdates", notify ? "all" : "none"), ("supportsAttachments", "true")] }
    private func raw(_ id: String, _ calendar: CalendarInfo) async throws -> (dto: EventDTO, json: [String: Any]) {
        let data = try await session.request("GET", one(calendar, id))
        guard let dto = try? JSONDecoder().decode(EventDTO.self, from: data), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw GoogleError("Google の応答を読めませんでした。")
        }
        return (dto, json)
    }
    /// 1 回目が決まりに合うよう、必要なら初日を後ろへずらす。
    private func aligned(_ e: CalendarEvent, _ rule: Recurrence?) -> CalendarEvent {
        guard let start = rule?.aligned(e.start, calendar: math) else { return e }
        var e = e
        let days = math.dateComponents([.day], from: e.start, to: start).day ?? 0
        (e.start, e.end) = (start, math.date(byAdding: .day, value: days, to: e.end)!)
        return e
    }

    public func create(_ event: CalendarEvent, rule: Recurrence?, in calendar: CalendarInfo) async throws {
        var body = fields(aligned(event, rule))
        if let rule { body["recurrence"] = [rule.line(allDay: event.allDay, calendar: math)] }
        _ = try await session.json(EventDTO.self, "POST", url(events(calendar)), body: body, retry: false)
    }

    /// 繰り返しの決まり。画面で扱えない細かいものは nil。
    public func rule(of event: CalendarEvent, in calendar: CalendarInfo) async throws -> Recurrence? {
        guard let id = event.seriesID else { return nil }
        let (dto, json) = try await raw(id, calendar)
        return date(dto.start).flatMap { Recurrence(lines: json["recurrence"] as? [String] ?? [], start: $0, calendar: math) }
    }

    /// 変えた項目だけを送る。
    public func update(_ old: CalendarEvent, to new: CalendarEvent, scope: SeriesScope, rule: RuleEdit = .keep, notify: Bool, in calendar: CalendarInfo) async throws {
        var body: [String: Any] = [:]
        if new.title != old.title { body["summary"] = new.title }
        if new.place != old.place { body["location"] = new.place }
        if new.note != old.note { body["description"] = new.note }
        let moved = new.start != old.start || new.end != old.end || new.allDay != old.allDay
        var id = old.eventID
        if let seriesID = old.seriesID, scope != .one {
            id = seriesID
            let (dto, json) = try await raw(seriesID, calendar)
            guard let first = date(dto.start) else { throw GoogleError("Google の応答を読めませんでした。") }
            let lines = json["recurrence"] as? [String] ?? []
            let wasAllDay = dto.start?.date != nil
            let known = Recurrence(lines: lines, start: first, calendar: math)
            let days = math.dateComponents([.day], from: math.startOfDay(for: old.start), to: math.startOfDay(for: new.start)).day ?? 0
            var next = known?.moved(from: old.start, to: new.start, calendar: math)
            if case .set(let r) = rule { next = r } else if known == nil, days != 0 || new.allDay != wasAllDay {
                throw GoogleError("この繰り返しは決まりが細かいので、日付は Google カレンダーで変えてください。")
            }
            if scope == .following {
                let cut = try await cut(old, calendar)
                if cut > first {
                    return try await split(old, new, json, lines, cut, wasAllDay, known == nil && rule == .keep ? nil : .some(next), rule == .keep, notify, calendar)
                }
            }
            // すべての回：1 回目の日付に、動かした日数と、新しい時刻・長さを当てはめる。
            if moved || rule != .keep {
                var head = new
                // 曜日がいくつもある繰り返しで、1 回目が動かした曜日でなければ、1 回目の日付はそのままにする。
                var step = days
                if case .weekly = known?.unit, math.component(.weekday, from: first) != math.component(.weekday, from: old.start) { step = 0 }
                let day = math.date(byAdding: .day, value: step, to: math.startOfDay(for: first))!
                let time = math.dateComponents([.hour, .minute], from: new.start)
                head.start = new.allDay ? day : math.date(bySettingHour: time.hour!, minute: time.minute!, second: 0, of: day)!
                head.end = new.allDay ? math.date(byAdding: .day, value: math.dateComponents([.day], from: new.start, to: new.end).day!, to: day)!
                    : head.start.addingTimeInterval(new.end.timeIntervalSince(new.start))
                if rule != .keep { head = aligned(head, next) }
                body.merge(when(head)) { $1 }
                if rule != .keep || (known != nil && (days != 0 || new.allDay != wasAllDay)) {
                    // 決まりを読めたときだけ作り直す。取り消した回の控えは、時刻が変わると効かないので残さない。
                    body["recurrence"] = next.map { [$0.line(allDay: new.allDay, calendar: math)] } ?? []
                }
            }
        } else {
            if case .set(let r) = rule {
                let head = aligned(new, r)
                body.merge(when(head)) { $1 }
                body["recurrence"] = r.map { [$0.line(allDay: new.allDay, calendar: math)] } ?? []
            } else if moved { body.merge(when(new)) { $1 } }
        }
        guard !body.isEmpty else { return }
        _ = try await session.json(EventDTO.self, "PATCH", one(calendar, id, options(notify)), body: body)
    }

    /// この回の、もともとの日時。前に動かしていても、決まりの上の位置で切る。
    private func cut(_ event: CalendarEvent, _ calendar: CalendarInfo) async throws -> Date {
        try await date(raw(event.eventID, calendar).dto.originalStartTime) ?? event.start
    }

    /// 元の繰り返しをこの回の前で終わらせ、この回から新しい繰り返しを始める。
    /// `rule` が nil なら、元の細かい決まりをそのまま引き継ぐ。
    private func split(_ old: CalendarEvent, _ new: CalendarEvent, _ json: [String: Any], _ lines: [String], _ cut: Date, _ wasAllDay: Bool,
                       _ rule: Recurrence??, _ keep: Bool, _ notify: Bool, _ calendar: CalendarInfo) async throws {
        // 回数で終わる繰り返しは、残りの回数にする。
        var left: Int?
        if let count = Recurrence.count(lines) {
            struct Reply: Decodable { var items: [EventDTO]? }
            let all = try await session.json(Reply.self, one(calendar, old.seriesID!, []).appendingPathComponent("instances").adding([("showDeleted", "true"), ("maxResults", "2500")])).items ?? []
            left = max(1, count - all.filter { (date($0.originalStartTime) ?? date($0.start) ?? cut) < cut }.count)
        }
        var body: [String: Any] = [:]
        for key in ["attendees", "reminders", "colorId", "attachments", "visibility", "transparency", "guestsCanModify", "guestsCanInviteOthers", "guestsCanSeeOtherGuests", "conferenceData"] {
            if let value = json[key] { body[key] = value }
        }
        var head = new
        if let rule {
            var r = rule
            if keep, let left { r?.end = .count(left) }
            head = aligned(new, r)
            if let r { body["recurrence"] = [r.line(allDay: new.allDay, calendar: math)] }
        } else {
            body["recurrence"] = left.map { Recurrence.replacingEnd(lines, "COUNT=\($0)") } ?? lines
        }
        body.merge(fields(head)) { $1 }
        let made = try await session.json(EventDTO.self, "POST", url(events(calendar), options(notify) + (body["conferenceData"] == nil ? [] : [("conferenceDataVersion", "1")])), body: body, retry: false)
        do {
            try await end(old.seriesID!, lines, cut, wasAllDay, notify, calendar)
        } catch {
            // 元を終わらせられなかったら、二重にならないよう、作った分を消す。
            _ = try? await session.request("DELETE", one(calendar, made.id, [("sendUpdates", "none")]))
            throw error
        }
    }
    private func end(_ id: String, _ lines: [String], _ cut: Date, _ allDay: Bool, _ notify: Bool, _ calendar: CalendarInfo) async throws {
        let body = ["recurrence": Recurrence.ending(lines, before: cut, allDay: allDay, math)]
        _ = try await session.json(EventDTO.self, "PATCH", one(calendar, id, options(notify)), body: body)
    }

    public func delete(_ event: CalendarEvent, scope: SeriesScope, notify: Bool, in calendar: CalendarInfo) async throws {
        var id = event.eventID
        if let seriesID = event.seriesID, scope != .one {
            id = seriesID
            if scope == .following {
                let (dto, json) = try await raw(seriesID, calendar)
                let cut = try await cut(event, calendar)
                if let first = date(dto.start), cut > first {
                    return try await end(seriesID, json["recurrence"] as? [String] ?? [], cut, dto.start?.date != nil, notify, calendar)
                }
            }
        }
        try await session.request("DELETE", one(calendar, id, [("sendUpdates", notify ? "all" : "none")]))
    }

    /// 同じアカウントの、別のカレンダーへ移す。繰り返しは、すべての回が移る。
    public func move(_ event: CalendarEvent, from: CalendarInfo, to: CalendarInfo, notify: Bool) async throws {
        try await session.request("POST", url(events(from) + "/" + Form.escape(event.seriesID ?? event.eventID) + "/move",
                                              [("destination", to.calendarID), ("sendUpdates", notify ? "all" : "none")]), retry: false)
    }

    // MARK: 招待への返事

    /// 招待と同じ予定を、自分のカレンダーから探す。繰り返しなら、元の予定を返す。
    private func invited(_ uid: String) async throws -> [String: Any]? {
        let data = try await session.request("GET", url("calendars/primary/events", [("iCalUID", uid)]))
        let items = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["items"] as? [[String: Any]] ?? []
        let live = items.filter { $0["status"] as? String != "cancelled" }
        return live.first { $0["recurringEventId"] == nil } ?? live.first
    }
    private func isMe(_ guest: [String: Any]) -> Bool {
        guest["self"] as? Bool == true || (guest["email"] as? String)?.lowercased() == account.lowercased()
    }
    /// 今の返事。まだなら nil。
    public func answer(to uid: String) async throws -> Invite.Answer? {
        let guests = try await invited(uid)?["attendees"] as? [[String: Any]] ?? []
        return (guests.first(where: isMe)?["responseStatus"] as? String).flatMap(Invite.Answer.init)
    }
    /// 返事をして、主催者に知らせる。
    public func answer(_ answer: Invite.Answer, to uid: String) async throws {
        guard let event = try await invited(uid), let id = event["id"] as? String else {
            throw GoogleError("この招待が、自分のカレンダーに見つかりません。メールの中のリンクから返事をしてください。", kind: .notFound)
        }
        // 参加者の並びは丸ごと置き換わるので、ほかの人の分もそのまま送り返す。
        var guests = event["attendees"] as? [[String: Any]] ?? []
        guard let i = guests.firstIndex(where: isMe) else { throw GoogleError("招待の宛先に、このアカウントが入っていません。") }
        guests[i]["responseStatus"] = answer.rawValue
        var body: [String: Any] = ["attendees": guests]
        if event["attendeesOmitted"] as? Bool == true { body = ["attendees": [guests[i]], "attendeesOmitted": true] }
        _ = try await session.json(EventDTO.self, "PATCH", url("calendars/primary/events/" + Form.escape(id), [("sendUpdates", "all")]), body: body)
    }

    private func fields(_ e: CalendarEvent) -> [String: Any] {
        ["summary": e.title, "location": e.place, "description": e.note].merging(when(e)) { $1 }
    }

    /// 終日と時刻ありを切り替えられるよう、使わないほうは null にする。
    private func when(_ e: CalendarEvent) -> [String: Any] {
        func side(_ d: Date) -> [String: Any] {
            e.allDay ? ["date": dayFormat.string(from: d), "dateTime": NSNull(), "timeZone": NSNull()]
                : ["dateTime": Self.stamp(d), "date": NSNull(), "timeZone": zone.identifier]
        }
        return ["start": side(e.start), "end": side(e.end)]
    }

    private var dayFormat: DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = zone
        f.dateFormat = "yyyy-MM-dd"
        return f
    }
    private func date(_ w: When?) -> Date? {
        if let day = w?.date { return dayFormat.date(from: day) }
        guard let text = w?.dateTime else { return nil }
        let f = ISO8601DateFormatter()
        if let d = f.date(from: text) { return d }
        f.formatOptions.insert(.withFractionalSeconds)
        return f.date(from: text)
    }
    private static func stamp(_ d: Date) -> String { ISO8601DateFormatter().string(from: d) }
}

private extension URL {
    func adding(_ query: [(String, String)]) -> URL { Form.url(self, query) }
}

/// 時間が重なる予定を、横に並べるための列を決める。
public enum DayLayout {
    public struct Slot: Equatable { public var event: CalendarEvent; public var column: Int; public var columns: Int }

    public static func place(_ events: [CalendarEvent]) -> [Slot] {
        var slots: [Slot] = [], group: [Slot] = [], ends: [Date] = []
        func close() {
            slots += group.map { Slot(event: $0.event, column: $0.column, columns: ends.count) }
            group = []
            ends = []
        }
        for e in events.sorted(by: { ($0.start, $1.end) < ($1.start, $0.end) }) {
            if let last = ends.max(), last <= e.start { close() }
            // 短い予定も文字が読める高さ（30 分）で描くので、その分も重なりとみなす。
            let end = max(e.end, e.start.addingTimeInterval(1800))
            if let free = ends.firstIndex(where: { $0 <= e.start }) {
                ends[free] = end
                group.append(Slot(event: e, column: free, columns: 0))
            } else {
                ends.append(end)
                group.append(Slot(event: e, column: ends.count - 1, columns: 0))
            }
        }
        close()
        return slots
    }
}
