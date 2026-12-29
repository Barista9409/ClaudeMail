import Foundation

/// メールの移し先。
public enum Place: Hashable {
    case inbox, archive, trash, spam, starred
    case label(account: String, id: String, name: String)

    public init?(_ folder: Folder) {
        switch folder {
        case .system("INBOX"): self = .inbox
        case .system("STARRED"): self = .starred
        case .system("SPAM"): self = .spam
        case .system("TRASH"): self = .trash
        case .archive: self = .archive
        case .label(let account, let id, let name): self = .label(account: account, id: id, name: name)
        case .system, .all: return nil
        }
    }

    public var done: String {
        switch self {
        case .inbox: "受信トレイに入れました"
        case .archive: "アーカイブしました"
        case .trash: "ゴミ箱に入れました"
        case .spam: "迷惑メールにしました"
        case .starred: "スターを付けました"
        case .label(_, _, let name): "「\(name)」に移しました"
        }
    }
}

/// 移すときに、付けるラベルと外すラベル。
public struct LabelChange: Equatable {
    public var add: Set<String>
    public var remove: Set<String>
    public init(add: Set<String> = [], remove: Set<String> = []) { self.add = add; self.remove = remove }

    /// `folder` は今見ている場所。ラベルからラベルへ移すときは、元のラベルを外す（Gmail の「移動」と同じ）。
    public init(to place: Place, from folder: Folder, labels: Set<String>) {
        switch place {
        case .inbox: self.init(add: ["INBOX"], remove: ["TRASH", "SPAM"])
        case .archive: self.init(remove: ["INBOX", "TRASH", "SPAM"])
        case .trash: self.init(add: ["TRASH"], remove: ["INBOX", "SPAM"])
        case .spam: self.init(add: ["SPAM"], remove: ["INBOX", "TRASH"])
        case .starred: self.init(add: ["STARRED"])
        case .label(_, let id, _):
            self.init(add: [id], remove: ["INBOX", "TRASH", "SPAM"])
            if case .label(_, let old, _) = folder, old != id { remove.insert(old) }
        }
        add.subtract(labels)
        remove.formIntersection(labels)
    }

    public var isEmpty: Bool { add.isEmpty && remove.isEmpty }
    public var reversed: LabelChange { LabelChange(add: remove, remove: add) }
}

extension Folder {
    /// このラベルのスレッドが、ここに並ぶか。
    public func holds(_ labels: Set<String>) -> Bool {
        if self == .system("TRASH") { return labels.contains("TRASH") }
        if self == .system("SPAM") { return labels.contains("SPAM") }
        guard labels.isDisjoint(with: ["TRASH", "SPAM"]) else { return false }
        switch self {
        case .all: return true
        case .archive: return !labels.contains("INBOX")
        case .system(let id), .label(_, let id, _): return labels.contains(id)
        }
    }
}
