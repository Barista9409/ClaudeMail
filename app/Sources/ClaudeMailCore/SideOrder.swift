import Foundation

/// 左の欄の並び順と、隠した項目。この Mac に覚える。
public struct SideOrder: Equatable, Codable {
    public static let categories = "#categories"
    private var order: [String] = []
    public private(set) var hidden: Set<String> = []
    public init() {}

    public var isDefault: Bool { order.isEmpty && hidden.isEmpty }

    /// `all` は元の順番。後から増えた項目は、元の順番で 1 つ前の項目の次に入れる。
    public func arranged(_ all: [String]) -> [String] {
        var out = order.filter(Set(all).contains)
        for (i, key) in all.enumerated() where !out.contains(key) {
            let before = i == 0 ? nil : out.firstIndex(of: all[i - 1])
            out.insert(key, at: before.map { $0 + 1 } ?? 0)
        }
        return out
    }
    public func shown(_ all: [String]) -> [String] { arranged(all).filter { !hidden.contains($0) } }

    /// `key` を `target` の場所へ動かす。下へ動かすときは `target` の次、上へなら前に入る。
    public mutating func move(_ key: String, to target: String, in all: [String]) {
        var now = arranged(all)
        guard key != target, let from = now.firstIndex(of: key), let to = now.firstIndex(of: target) else { return }
        now.remove(at: from)
        now.insert(key, at: to)
        keep(now, all)
    }
    public mutating func set(_ now: [String], in all: [String]) { keep(now, all) }
    private mutating func keep(_ now: [String], _ all: [String]) { order = order.filter { !all.contains($0) } + now }

    /// 受信トレイは隠せない。
    public static func canHide(_ key: String) -> Bool { key != "INBOX" }
    public mutating func setHidden(_ key: String, _ on: Bool) {
        guard Self.canHide(key) else { return }
        if on { hidden.insert(key) } else { hidden.remove(key) }
    }
}

extension Folder {
    /// 左の欄で項目を見分ける名前。
    public var sideKey: String {
        if case .label(let account, let id, _) = self { return "label:\(account)/\(id)" }
        return countID
    }
}
