import Foundation

/// 拡張機能とのやり取り。1 行の JSON を受け取り、1 行の JSON を返す。
public struct BridgeError: Error, Equatable {
    public var message: String
    public init(_ message: String) { self.message = message }

    public static let unknownHandoff = BridgeError(
        "受け渡し番号が無効か、期限（30 分）が切れています。ClaudeMail でメールを開き、もう一度 Claude を呼び出すよう利用者に伝えてください。")
}

public struct ReadMailResult: Codable, Equatable {
    public struct Mail: Codable, Equatable {
        public var subject: String
        public var account: String
        public var messages: [Message]
    }
    public struct Message: Codable, Equatable {
        public var from: String
        public var to: String
        public var date: String
        public var body: String
        public var attachments: [String]
    }
    public var mail: Mail
    public var knowledge: String
    public var draft: String

    public init(thread: MailThread, knowledge: String, draft: String) {
        mail = Mail(subject: thread.subject, account: thread.account, messages: thread.messages.filter { !$0.isDraft }.map {
            Message(from: $0.from.full, to: $0.to, date: Outgoing.dateText($0.date), body: $0.text, attachments: $0.attachments.map(\.name))
        })
        self.knowledge = knowledge
        self.draft = draft
    }
}

public enum WriteStatus: String, Codable { case inserted, waiting }

public protocol BridgeBackend {
    func readMail(handoffID: String) throws -> ReadMailResult
    func writeReplyDraft(handoffID: String, body: String) throws -> WriteStatus
}

public enum BridgeRouter {
    private struct Request: Decodable {
        struct Params: Decodable { var handoff_id: String?; var body: String? }
        var token: String
        var method: String
        var params: Params?
    }
    private struct Success<T: Encodable>: Encodable { var ok = true; var result: T }
    private struct Failure: Encodable { var ok = false; var error: String }
    private struct Status: Encodable { var status: WriteStatus }

    public static func reply(to data: Data, token: String, backend: BridgeBackend) -> Data {
        let encoder = JSONEncoder()
        do {
            guard let request = try? JSONDecoder().decode(Request.self, from: data) else {
                throw BridgeError("要求を読めませんでした。")
            }
            guard request.token == token else { throw BridgeError("ClaudeMail に接続する許可がありません。") }
            guard let id = request.params?.handoff_id else { throw BridgeError.unknownHandoff }
            switch request.method {
            case "read_mail":
                return try encoder.encode(Success(result: backend.readMail(handoffID: id)))
            case "write_reply_draft":
                guard let body = request.params?.body,
                      !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                else { throw BridgeError("本文が空です。") }
                return try encoder.encode(Success(result: Status(status: backend.writeReplyDraft(handoffID: id, body: body))))
            default:
                throw BridgeError("使えない機能です。")
            }
        } catch {
            let message = (error as? BridgeError)?.message ?? "ClaudeMail でエラーが起きました。"
            return (try? encoder.encode(Failure(error: message))) ?? Data()
        }
    }
}
