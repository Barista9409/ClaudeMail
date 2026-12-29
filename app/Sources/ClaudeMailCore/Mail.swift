import Foundation

public struct MailMessage: Codable, Equatable {
    public var from: String
    public var to: String
    public var date: String
    public var body: String
    public var attachments: [String]

    public init(from: String, to: String, date: String, body: String, attachments: [String] = []) {
        self.from = from
        self.to = to
        self.date = date
        self.body = body
        self.attachments = attachments
    }
}

public struct MailThread: Identifiable, Equatable {
    public var id: String
    public var account: String
    public var subject: String
    public var shortDate: String
    public var unread: Bool
    public var messages: [MailMessage]

    public init(id: String, account: String, subject: String, shortDate: String, unread: Bool, messages: [MailMessage]) {
        self.id = id
        self.account = account
        self.subject = subject
        self.shortDate = shortDate
        self.unread = unread
        self.messages = messages
    }

    public var latest: MailMessage { messages[messages.count - 1] }

    public func matches(_ query: String) -> Bool {
        let words = query.split(whereSeparator: \.isWhitespace)
        let all = ([subject] + messages.flatMap { [$0.from, $0.body] }).joined(separator: "\n")
        return words.allSatisfy { all.localizedCaseInsensitiveContains($0) }
    }
}
