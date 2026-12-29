import Foundation

/// Claude に渡したメールの控え。番号を知っている会話だけが、その 1 件を読める。
public struct Handoffs {
    public static let lifetime: TimeInterval = 30 * 60
    private static let letters = Array("23456789ABCDEFGHJKMNPQRSTUVWXYZ")
    private var items: [String: (thread: ThreadKey, expires: Date)] = [:]

    public init() {}

    public mutating func issue(_ thread: ThreadKey, now: Date = Date(), id: String? = nil) -> String {
        items = items.filter { $0.value.expires > now }
        let id = id ?? String((0..<8).map { _ in Self.letters.randomElement()! })
        items[id] = (thread, now.addingTimeInterval(Self.lifetime))
        return id
    }

    public func thread(for id: String, now: Date = Date()) -> ThreadKey? {
        guard let item = items[id.trimmingCharacters(in: .whitespaces).uppercased()], item.expires > now else { return nil }
        return item.thread
    }
}
