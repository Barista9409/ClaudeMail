import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 1 アカウント分の通信。期限の切れた通行証の取り直しと、混雑時のやり直しを受け持つ。
public actor GoogleSession {
    public nonisolated let endpoints: GoogleEndpoints
    private let client: OAuthClient
    private let refreshToken: String
    private let send: HTTPSend
    private var access: (token: String, expires: Date)?
    private var refreshing: Task<String, Error>?

    public init(client: OAuthClient, refreshToken: String, tokens: OAuthTokens? = nil,
                endpoints: GoogleEndpoints = GoogleEndpoints(), send: @escaping HTTPSend = sendOverNetwork) {
        self.client = client
        self.refreshToken = refreshToken
        self.endpoints = endpoints
        self.send = send
        access = tokens.map { ($0.access, $0.expires) }
    }

    private func accessToken() async throws -> String {
        if let access, access.expires > Date() { return access.token }
        if let refreshing { return try await refreshing.value }
        let task = Task {
            try await OAuth.token([
                ("client_id", client.id), ("client_secret", client.secret),
                ("refresh_token", refreshToken), ("grant_type", "refresh_token"),
            ], endpoints: endpoints, send: send).0
        }
        let value = Task { try await task.value.access }
        refreshing = value
        defer { refreshing = nil }
        let tokens = try await task.value
        access = (tokens.access, tokens.expires)
        return tokens.access
    }

    /// 送信など、二重に実行すると困るものは `retry: false` にする。
    @discardableResult
    func request(_ method: String, _ url: URL, body: Data? = nil, contentType: String = "application/json", retry: Bool = true) async throws -> Data {
        var renewed = false
        var attempt = 0
        while true {
            let token = try await accessToken()
            var request = URLRequest(url: url)
            request.httpMethod = method
            request.timeoutInterval = 60
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            if let body {
                request.httpBody = body
                request.setValue(contentType, forHTTPHeaderField: "Content-Type")
            }
            let data: Data, response: HTTPURLResponse
            do {
                (data, response) = try await send(request)
            } catch let error as GoogleError {
                throw error
            } catch {
                if Task.isCancelled || error is CancellationError { throw CancellationError() }
                throw GoogleError("Google につながりません。通信の状態を確かめてください。", kind: .network)
            }
            let status = response.statusCode
            if (200..<300).contains(status) { return data }
            if status == 401, !renewed {
                renewed = true
                access = nil
                continue
            }
            let detail = Self.detail(data)
            // 429 と利用上限の 403 は、Google が処理していないので、やり直しても二重にならない。
            let limited = status == 429 || (status == 403 && detail.reason.lowercased().contains("ratelimit"))
            if attempt < 4, limited || (retry && status >= 500) {
                let wait = Double(1 << attempt) + Double.random(in: 0..<0.5)
                attempt += 1
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                continue
            }
            switch status {
            case 401: throw GoogleError("ログインの期限が切れました。設定でログインし直してください。", kind: .signInAgain)
            case 404, 410: throw GoogleError("見つかりませんでした。ほかの画面で消された可能性があります。", kind: .notFound)
            case 403 where detail.reason == "accessNotConfigured" || detail.message.contains("has not been used"):
                if url.path.contains("/drive/") { throw GoogleError("Google Cloud で、Google Drive API を有効にしてください。", kind: .notEnabled) }
                throw GoogleError("Google Cloud で、Gmail API と Google Calendar API を有効にしてください。")
            case 403 where detail.reason == "insufficientPermissions" || detail.message.contains("insufficient authentication scopes"):
                throw GoogleError("Google の許可がもう 1 つ要ります。", kind: .needsPermission)
            case _ where limited: throw GoogleError("Google の利用上限に達しました。1 分ほど待ってください。")
            default: throw GoogleError("Google でエラーが起きました（\(status) \(detail.message)）。")
            }
        }
    }

    func json<T: Decodable>(_ type: T.Type, _ method: String, _ url: URL, body: [String: Any]? = nil, retry: Bool = true) async throws -> T {
        let data = try await request(method, url, body: body.map { try JSONSerialization.data(withJSONObject: $0) }, retry: retry)
        do { return try JSONDecoder().decode(type, from: data) } catch { throw GoogleError("Google の応答を読めませんでした。") }
    }

    func json<T: Decodable>(_ type: T.Type, _ url: URL) async throws -> T { try await json(type, "GET", url) }

    private static func detail(_ data: Data) -> (message: String, reason: String) {
        struct Reply: Decodable {
            struct Item: Decodable { var reason: String? }
            struct Body: Decodable { var message: String?; var errors: [Item]? }
            var error: Body
        }
        let body = (try? JSONDecoder().decode(Reply.self, from: data))?.error
        return (body?.message ?? "", body?.errors?.first?.reason ?? "")
    }
}
