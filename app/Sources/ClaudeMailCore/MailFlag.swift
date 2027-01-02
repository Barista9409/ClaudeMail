import Foundation

/// 自分で付ける旗。Gmail のラベルで作るので、スマホの Gmail でも見える。スターとは別。
public enum MailFlag: String, CaseIterable, Sendable {
    case todo, waiting
    /// 初めに作るラベルの名前。作った後は番号で覚えるので、変えてもよい。
    public var label: String { self == .todo ? "🚩要対応" : "⏳返事待ち" }
}

/// ほかの画面での変化から、外す旗を決める。
/// 今の状態ではなく「受信トレイから外れた」という変化を見る。送信済みだけのメールに付けた旗を、外さないため。
public struct FlagWatch {
    private let account: String
    private let ids: [MailFlag: String]
    /// 受信トレイから外れたやり取りと、そのときに外す旗。
    private var left: [String: Set<MailFlag>] = [:]
    /// 返事待ちの間に届いたかもしれないメール。
    private var arrived: [String: Set<String>] = [:]

    public init(_ changes: MailChanges, account: String, ids: [MailFlag: String]) {
        (self.account, self.ids) = (account.lowercased(), ids)
        guard !ids.isEmpty else { return }
        for (_, step) in changes.steps {
            switch step {
            case .arrived(let thread, let message): arrived[thread, default: []].insert(message)
            case .deleted(let thread, let message): arrived[thread]?.remove(message)
            case .labels(let thread, _, let add, let remove):
                if remove.contains("INBOX") { left[thread] = Set(ids.keys) }
                if add.contains("INBOX") { left[thread] = nil }
                // 後から付けた旗は残す。
                for (flag, id) in ids where add.contains(id) {
                    left[thread]?.remove(flag)
                    if flag == .waiting { arrived[thread] = nil }
                }
            }
        }
        left = left.filter { !$0.value.isEmpty }
        arrived = arrived.filter { !$0.value.isEmpty }
        if ids[.waiting] == nil { arrived = [:] }
    }

    /// 確かめるやり取り。
    public var threads: Set<String> { Set(left.keys).union(arrived.keys) }
    /// 決めるのに要るメールが、そろっているか。
    public func knows(_ thread: MailThread) -> Bool { (arrived[thread.threadID] ?? []).isSubset(of: thread.messages.map(\.id)) }

    /// `thread` は、変化を当てはめた後のもの。
    public func lowered(_ thread: MailThread) -> Set<String> {
        var out: Set<String> = []
        if let flags = left[thread.threadID], !Folder.system("INBOX").holds(thread) { out.formUnion(flags.compactMap { ids[$0] }) }
        if let new = arrived[thread.threadID], let waiting = ids[.waiting], thread.messages.contains(where: { m in
            new.contains(m.id) && m.labels.isDisjoint(with: ["DRAFT", "SENT", "SPAM", "TRASH"]) && m.from.email.lowercased() != account
        }) { out.insert(waiting) }
        return out.intersection(thread.messages.reduce(into: Set<String>()) { $0.formUnion($1.labels) })
    }
}
