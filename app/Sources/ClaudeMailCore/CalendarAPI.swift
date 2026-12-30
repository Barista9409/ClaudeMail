import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct CalendarInfo: Identifiable, Equatable {
    public var id: String { "\(account)/\(calendarID)" }
    public var account: String
    public var calendarID: String
    public var name: String
    public var color: String
    public var isPrimary: Bool
    public var canEdit: Bool
    public var shownInGoogle: Bool
}

public struct CalendarEvent: Identifiable, Equatable {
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

    public init(calendar: String, eventID: String, title: String, start: Date, end: Date, allDay: Bool,
                place: String = "", note: String = "", guests: [String] = [], seriesID: String? = nil) {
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
    }
}

public enum Repeat: String, CaseIterable, Identifiable {
    case none = "しない", daily = "毎日", weekly = "毎週", monthly = "毎月", yearly = "毎年"
    public var id: String { rawValue }
    var rule: String? {
        switch self {
        case .none: nil
        case .daily: "RRULE:FREQ=DAILY"
        case .weekly: "RRULE:FREQ=WEEKLY"
        case .monthly: "RRULE:FREQ=MONTHLY"
        case .yearly: "RRULE:FREQ=YEARLY"
        }
    }
}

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
        var start: When?; var end: When?; var attendees: [Guest]?; var recurringEventId: String?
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

    func event(_ e: EventDTO, _ calendar: CalendarInfo) -> CalendarEvent? {
        guard e.status != "cancelled", let start = date(e.start), let end = date(e.end) else { return nil }
        return CalendarEvent(calendar: calendar.id, eventID: e.id, title: e.summary ?? "（タイトルなし）", start: start, end: end,
                             allDay: e.start?.date != nil, place: e.location ?? "", note: e.description ?? "",
                             guests: (e.attendees ?? []).filter { $0.`self` != true && $0.resource != true }.compactMap { $0.displayName ?? $0.email },
                             seriesID: e.recurringEventId)
    }

    public func create(_ event: CalendarEvent, repeats: Repeat, in calendar: CalendarInfo) async throws {
        var body = fields(event)
        if let rule = repeats.rule { body["recurrence"] = [rule] }
        _ = try await session.json(EventDTO.self, "POST", url(events(calendar)), body: body, retry: false)
    }

    /// 変えた項目だけを送る。`series` なら、繰り返しの予定をすべて変える。
    public func update(_ old: CalendarEvent, to new: CalendarEvent, series: Bool, notify: Bool, in calendar: CalendarInfo) async throws {
        var body: [String: Any] = [:]
        if new.title != old.title { body["summary"] = new.title }
        if new.place != old.place { body["location"] = new.place }
        if new.note != old.note { body["description"] = new.note }
        var id = old.eventID
        let moved = new.start != old.start || new.end != old.end || new.allDay != old.allDay
        if series, let seriesID = old.seriesID {
            id = seriesID
            if moved {
                let first = try await session.json(EventDTO.self, url(events(calendar) + "/" + Form.escape(seriesID)))
                guard let start = date(first.start), first.start?.dateTime != nil, !new.allDay else {
                    throw GoogleError("この繰り返しの予定の時刻は、Google カレンダーで変えてください。")
                }
                // 日付は元のまま、時刻と長さだけを変える。
                var c = Calendar(identifier: .gregorian)
                c.timeZone = zone
                let time = c.dateComponents([.hour, .minute], from: new.start)
                var shifted = new
                shifted.start = c.date(bySettingHour: time.hour!, minute: time.minute!, second: 0, of: start)!
                shifted.end = shifted.start.addingTimeInterval(new.end.timeIntervalSince(new.start))
                body.merge(when(shifted)) { $1 }
            }
        } else if moved {
            body.merge(when(new)) { $1 }
        }
        guard !body.isEmpty else { return }
        _ = try await session.json(EventDTO.self, "PATCH", url(events(calendar) + "/" + Form.escape(id), [("sendUpdates", notify ? "all" : "none")]), body: body)
    }

    public func delete(_ event: CalendarEvent, series: Bool, notify: Bool, in calendar: CalendarInfo) async throws {
        let id = series ? event.seriesID ?? event.eventID : event.eventID
        try await session.request("DELETE", url(events(calendar) + "/" + Form.escape(id), [("sendUpdates", notify ? "all" : "none")]))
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
