import Foundation

/// 予定に付いたファイル。
public struct EventFile: Identifiable, Equatable, Hashable, Sendable, Codable {
    public var id: String { url }
    public var title: String
    public var url: String
    public var driveID: String?

    public init(title: String, url: String, driveID: String? = nil) {
        self.title = title
        self.url = url
        self.driveID = driveID ?? Self.driveID(in: url)
    }

    /// Google ドライブのリンクから、ファイルの番号を取り出す。
    public static func driveID(in url: String) -> String? {
        guard let parts = URLComponents(string: url), ["drive.google.com", "docs.google.com"].contains(parts.host) else { return nil }
        let path = parts.path.split(separator: "/").map(String.init)
        if path.contains("folders") { return nil }
        if let d = path.lastIndex(of: "d"), d + 1 < path.count { return path[d + 1] }
        return parts.queryItems?.first { $0.name == "id" }?.value
    }

    /// メモに書かれたドライブのリンクも、添付として扱う。「名前：リンク」の形なら名前も拾う。
    static func inNote(_ note: String) -> [EventFile] {
        note.components(separatedBy: "\n").flatMap { line -> [EventFile] in
            var found: [EventFile] = [], rest = Substring(line)
            while let r = rest.range(of: #"https://(drive|docs)\.google\.com/[^\s<>"'）)」]+"#, options: .regularExpression) {
                let url = String(rest[r])
                let name = rest[..<r.lowerBound].trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "・-*•:：、,（(「")))
                if driveID(in: url) != nil { found.append(EventFile(title: name.isEmpty ? "ドライブのファイル" : name, url: url)) }
                rest = rest[r.upperBound...]
            }
            return found
        }
    }
}

/// 予定に付いたファイルを、Google ドライブから読む。
public struct DriveAPI: Sendable {
    public struct Info: Decodable, Equatable { public var name: String; public var mimeType: String; var size: String?
        public var bytes: Int { size.flatMap(Int.init) ?? 0 }
        public var isImage: Bool { mimeType.hasPrefix("image/") }
        var isGoogleDocument: Bool { mimeType.hasPrefix("application/vnd.google-apps") }
        /// 保存するときの名前。拡張子がないと、何のファイルか分からない。
        public var fileName: String { isGoogleDocument ? name + ".pdf" : name }
    }
    let session: GoogleSession
    public init(session: GoogleSession) { self.session = session }

    private func url(_ id: String, _ tail: String = "", _ query: [(String, String)]) -> URL {
        Form.url(URL(string: session.endpoints.calendar.absoluteString + "/drive/v3/files/" + Form.escape(id) + tail)!, query)
    }
    public func info(_ id: String) async throws -> Info {
        try await session.json(Info.self, url(id, "", [("fields", "name,mimeType,size"), ("supportsAllDrives", "true")]))
    }
    /// 文書や表は、PDF にして受け取る。
    public func data(_ id: String, _ info: Info) async throws -> Data {
        try await session.request("GET", info.isGoogleDocument ? url(id, "/export", [("mimeType", "application/pdf")]) : url(id, "", [("alt", "media"), ("supportsAllDrives", "true")]))
    }
}
