import Foundation

/// GitHub に置いた、新しい版の情報。
public struct Release: Equatable {
    public static let feed = URL(string: "https://api.github.com/repos/Barista9409/ClaudeMail/releases/latest")!
    static let origin = "https://github.com/Barista9409/ClaudeMail/releases/download/"

    public var version: String
    public var notes: String
    public var download: URL
    /// ファイルの照合用の値（16 進数）。
    public var sha256: String

    /// `origin` は、ダウンロード先として認める場所。
    public init(json: Data, origin: String? = nil) throws {
        struct Reply: Decodable {
            struct Asset: Decodable { var name: String; var browser_download_url: String; var digest: String? }
            var tag_name: String; var body: String?; var assets: [Asset]
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: json),
              let asset = reply.assets.first(where: { $0.name == "ClaudeMail.zip" }),
              let url = URL(string: asset.browser_download_url), asset.browser_download_url.hasPrefix(origin ?? Self.origin),
              let digest = asset.digest, digest.range(of: "^sha256:[0-9a-f]{64}$", options: .regularExpression) != nil
        else { throw GoogleError("新しい版の情報を読めませんでした。") }
        version = String(reply.tag_name.drop { $0 == "v" })
        notes = (reply.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        download = url
        sha256 = String(digest.dropFirst(7))
    }

    public static func isNewer(_ a: String, than b: String) -> Bool {
        let (x, y) = (numbers(a), numbers(b))
        guard !x.isEmpty else { return false }
        for i in 0..<max(x.count, y.count) {
            let (l, r) = (i < x.count ? x[i] : 0, i < y.count ? y[i] : 0)
            if l != r { return l > r }
        }
        return false
    }
    private static func numbers(_ v: String) -> [Int] {
        let parts = v.split(separator: ".").map { Int($0) }
        return parts.contains(nil) ? [] : parts.compactMap { $0 }
    }
}
