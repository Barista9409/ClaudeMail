import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

/// 画面にそのまま出せる、日本語の説明付きのエラー。
public struct GoogleError: Error, Equatable, LocalizedError {
    public enum Kind: Equatable { case signInAgain, network, notFound, needsPermission, notEnabled, other }
    public var kind: Kind
    public var message: String
    public init(_ message: String, kind: Kind = .other) { self.message = message; self.kind = kind }
    public var errorDescription: String? { message }
}

/// Google Cloud で作った「デスクトップ アプリ」の OAuth クライアント。
public struct OAuthClient: Codable, Equatable {
    public var id: String
    public var secret: String

    public init(id: String, secret: String) { self.id = id; self.secret = secret }

    /// Google Cloud からダウンロードした JSON を読む。
    public init(json: Data) throws {
        struct File: Decodable {
            struct Installed: Decodable { var client_id: String; var client_secret: String }
            var installed: Installed?
        }
        guard let file = try? JSONDecoder().decode(File.self, from: json) else {
            throw GoogleError("Google のクライアントのファイルではないようです。")
        }
        guard let installed = file.installed else {
            throw GoogleError("種類が違います。Google Cloud で「デスクトップ アプリ」のクライアントを作ってください。")
        }
        id = installed.client_id
        secret = installed.client_secret
    }
}

/// 通信先。自動テストでは、手元の偽サーバーに向ける。
public struct GoogleEndpoints {
    public var auth = URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!
    public var token = URL(string: "https://oauth2.googleapis.com/token")!
    public var gmail = URL(string: "https://gmail.googleapis.com")!
    public var calendar = URL(string: "https://www.googleapis.com")!

    public init() {}
    public init(testServer base: URL) {
        auth = base.appendingPathComponent("auth")
        token = base.appendingPathComponent("token")
        gmail = base
        calendar = base
    }
}

public typealias HTTPSend = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

/// メールの中身や鍵を、通信の控えとしてディスクに残さない。
private let network: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    return URLSession(configuration: config)
}()

public let sendOverNetwork: HTTPSend = { request in
    let (data, response) = try await network.data(for: request)
    guard let http = response as? HTTPURLResponse else { throw GoogleError("応答を読めませんでした。", kind: .network) }
    return (data, http)
}

public struct OAuthTokens: Equatable {
    public var access: String
    public var expires: Date
    public var refresh: String?
}

/// ログイン 1 回分。ブラウザーで許可し、この Mac の中だけの窓口で結果を受け取る。
public struct OAuthSignIn {
    public static let scopes = [
        "https://www.googleapis.com/auth/gmail.modify",
        "https://www.googleapis.com/auth/calendar.events",
        "https://www.googleapis.com/auth/calendar.calendarlist.readonly",
    ]
    /// 振り分けと自動返信を変えるときだけ要る許可。
    public static let settingsScope = "https://www.googleapis.com/auth/gmail.settings.basic"
    /// 予定に付いたファイルを、アプリの中で見るときだけ要る許可。
    public static let driveScope = "https://www.googleapis.com/auth/drive.readonly"
    let scopes: [String]
    let hint: String?
    let client: OAuthClient
    let endpoints: GoogleEndpoints
    let redirect: String
    let state = Self.random()
    let verifier = Self.random() + Self.random()

    public init(client: OAuthClient, endpoints: GoogleEndpoints, port: UInt16, settings: Bool = false, drive: Bool = false, hint: String? = nil) {
        scopes = Self.scopes + (settings ? [Self.settingsScope] : []) + (drive ? [Self.driveScope] : [])
        self.hint = hint
        self.client = client
        self.endpoints = endpoints
        redirect = "http://127.0.0.1:\(port)"
    }

    public var url: URL {
        var challenge = verifier, method = "plain"
        #if canImport(CryptoKit)
        challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        method = "S256"
        #endif
        return Form.url(endpoints.auth, [
            ("client_id", client.id), ("redirect_uri", redirect), ("response_type", "code"),
            ("scope", scopes.joined(separator: " ")), ("access_type", "offline"),
            ("prompt", hint == nil ? "consent select_account" : "consent"), ("state", state),
            ("code_challenge", challenge), ("code_challenge_method", method),
        ] + (hint.map { [("login_hint", $0)] } ?? []))
    }

    /// 戻ってきた `/?code=…&state=…` を確かめ、トークンに換える。
    public func finish(callback path: String, send: HTTPSend = sendOverNetwork) async throws -> OAuthTokens {
        let items = URLComponents(string: path)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard value("state") == state else { throw GoogleError("ログインの結果を確かめられませんでした。もう一度お試しください。") }
        guard let code = value("code") else { throw GoogleError("ログインが取り消されました。") }
        let (tokens, scope) = try await OAuth.token([
            ("client_id", client.id), ("client_secret", client.secret), ("code", code),
            ("code_verifier", verifier), ("grant_type", "authorization_code"), ("redirect_uri", redirect),
        ], endpoints: endpoints, send: send)
        let granted = Set((scope ?? "").split(separator: " ").map(String.init))
        guard granted.isSuperset(of: scopes) else {
            throw GoogleError("許可が足りません。Google の画面で、すべての項目にチェックを入れてください。")
        }
        guard tokens.refresh != nil else { throw GoogleError("ログイン情報を受け取れませんでした。もう一度お試しください。") }
        return tokens
    }

    private static func random() -> String {
        Data((0..<32).map { _ in UInt8.random(in: 0...255) }).base64URL
    }
}

enum OAuth {
    static func token(_ fields: [(String, String)], endpoints: GoogleEndpoints, send: HTTPSend) async throws -> (OAuthTokens, scope: String?) {
        struct Reply: Decodable { var access_token: String; var expires_in: Double; var refresh_token: String?; var scope: String? }
        struct Failure: Decodable { var error: String?; var error_description: String? }
        var request = URLRequest(url: endpoints.token)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Form.encode(fields).utf8)
        let (data, response) = try await send(request)
        guard response.statusCode == 200, let reply = try? JSONDecoder().decode(Reply.self, from: data) else {
            let failure = try? JSONDecoder().decode(Failure.self, from: data)
            if failure?.error == "invalid_grant" {
                throw GoogleError("ログインの期限が切れました。設定でログインし直してください。", kind: .signInAgain)
            }
            throw GoogleError("Google のログインに失敗しました（\(failure?.error_description ?? failure?.error ?? "\(response.statusCode)")）。")
        }
        return (OAuthTokens(access: reply.access_token, expires: Date().addingTimeInterval(reply.expires_in - 60), refresh: reply.refresh_token), reply.scope)
    }
}

enum Form {
    private static let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    static func escape(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }
    static func encode(_ fields: [(String, String)]) -> String {
        fields.map { "\(escape($0.0))=\(escape($0.1))" }.joined(separator: "&")
    }
    static func url(_ base: URL, _ fields: [(String, String)]) -> URL {
        fields.isEmpty ? base : URL(string: base.absoluteString + "?" + encode(fields))!
    }
}

extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    init?(base64URL text: String) {
        var s = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        self.init(base64Encoded: s)
    }
}
