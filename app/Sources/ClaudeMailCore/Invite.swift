import Foundation

/// メールに付いてきた会議の招待（iCalendar）。
public struct Invite: Equatable, Codable {
    public enum Answer: String, CaseIterable, Sendable {
        case accepted, tentative, declined
        public var name: String { ["accepted": "参加", "tentative": "未定", "declined": "不参加"][rawValue]! }
    }
    public var uid: String
    public var title: String
    public var start: Date
    public var end: Date
    public var allDay: Bool
    public var place: String
    public var organizer: String
    /// 取り消しの知らせ。
    public var cancelled: Bool

    /// 返事の要る招待と取り消しだけを読む。相手からの返事（REPLY）は招待ではない。
    public init?(ics text: String) {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n ", with: "").replacingOccurrences(of: "\n\t", with: "").components(separatedBy: "\n")
        var method = "", inside = 0, found: [String: (value: String, params: String)] = [:]
        for line in lines {
            if line == "BEGIN:VEVENT" { if !found.isEmpty { break }; inside = 1; continue }
            if line.hasPrefix("BEGIN:") { if inside > 0 { inside += 1 }; continue }
            if line.hasPrefix("END:") { if inside > 0 { inside -= 1 }; continue }
            guard let (name, params, value) = Self.split(line) else { continue }
            if name == "METHOD" { method = value.uppercased() }
            if inside == 1, found[name] == nil { found[name] = (value, params) }
        }
        guard ["REQUEST", "CANCEL"].contains(method), let uid = found["UID"]?.value, let s = found["DTSTART"], let start = Self.date(s.value, s.params) else { return nil }
        self.uid = uid
        self.start = start
        allDay = s.value.count == 8
        end = found["DTEND"].flatMap { Self.date($0.value, $0.params) } ?? start.addingTimeInterval(allDay ? 86_400 : 3600)
        title = Self.plain(found["SUMMARY"]?.value ?? "（タイトルなし）")
        place = Self.plain(found["LOCATION"]?.value ?? "")
        let by = found["ORGANIZER"]
        let name = by?.params.components(separatedBy: ";").first { $0.uppercased().hasPrefix("CN=") }.map { String($0.dropFirst(3)).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
        organizer = name ?? by?.value.replacingOccurrences(of: "mailto:", with: "", options: .caseInsensitive) ?? ""
        cancelled = method == "CANCEL"
    }

    private static func split(_ line: String) -> (String, String, String)? {
        var quoted = false
        guard let colon = line.firstIndex(where: { if $0 == "\"" { quoted.toggle() }; return $0 == ":" && !quoted }) else { return nil }
        let head = line[..<colon], value = String(line[line.index(after: colon)...])
        let semi = head.firstIndex(of: ";") ?? head.endIndex
        return (head[..<semi].uppercased(), semi == head.endIndex ? "" : String(head[head.index(after: semi)...]), value)
    }
    private static func plain(_ s: String) -> String {
        s.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\,", with: ",").replacingOccurrences(of: "\\;", with: ";").replacingOccurrences(of: "\\\\", with: "\\")
    }
    private static func date(_ value: String, _ params: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        let zone = params.components(separatedBy: ";").first { $0.uppercased().hasPrefix("TZID=") }.map { String($0.dropFirst(5)).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
        f.timeZone = value.hasSuffix("Z") ? TimeZone(identifier: "UTC") : zone.flatMap(TimeZone.init(identifier:)) ?? .current
        f.dateFormat = value.count == 8 ? "yyyyMMdd" : value.hasSuffix("Z") ? "yyyyMMdd'T'HHmmss'Z'" : "yyyyMMdd'T'HHmmss"
        return f.date(from: value)
    }
}

/// メルマガの配信停止の方法（List-Unsubscribe）。
public enum Unsubscribe: Equatable, Codable {
    /// 押すだけで止まる（RFC 8058）。
    case oneClick(URL)
    case mail(to: String, subject: String)
    case page(URL)

    public init?(header: String, post: String) {
        let urls = header.components(separatedBy: "<").dropFirst().compactMap { $0.components(separatedBy: ">").first }
            .compactMap { URL(string: $0.components(separatedBy: .whitespacesAndNewlines).joined()) }
        let web = urls.first { $0.scheme?.lowercased() == "https" }
        if let web, post.lowercased().contains("list-unsubscribe=one-click") { self = .oneClick(web); return }
        if let mail = urls.first(where: { $0.scheme?.lowercased() == "mailto" }), let parts = URLComponents(url: mail, resolvingAgainstBaseURL: false),
           MailAddress(email: parts.path).isValid {
            self = .mail(to: parts.path, subject: parts.queryItems?.first { $0.name.lowercased() == "subject" }?.value ?? "unsubscribe")
            return
        }
        guard let web else { return nil }
        self = .page(web)
    }
}
