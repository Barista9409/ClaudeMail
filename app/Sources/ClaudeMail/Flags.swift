import ClaudeMailCore
import SwiftUI

/// 「🚩要対応」「⏳返事待ち」の旗。Gmail のラベルで作り、番号で覚える。
extension AppModel {
    /// 旗のラベルの番号。使わない設定なら空。
    func flagIDs(_ account: String) -> [MailFlag: String] {
        guard groups.flagsOn, let ids = groups.flagLabels[account] else { return [:] }
        return Dictionary(uniqueKeysWithValues: MailFlag.allCases.compactMap { f in ids[f.rawValue].map { (f, $0) } })
    }
    func flags(_ thread: MailThread) -> [MailFlag] {
        let ids = flagIDs(thread.account)
        return ids.isEmpty ? [] : MailFlag.allCases.filter { f in ids[f].map(thread.labels.contains) == true }
    }
    /// Gmail で名前を変えていれば、その名前。
    func flagName(_ flag: MailFlag, _ account: String) -> String {
        flagIDs(account)[flag].flatMap { id in labels[account]?.first { $0.id == id }?.name } ?? flag.label
    }

    func setFlags(_ on: Bool) {
        groups.flagsOn = on
        saveGroups()
        guard on else { return }
        Task {
            for a in accounts {
                await reloadLabels(a.email, changed: [])
                if groups.flagsOn, flagIDs(a.email).count < MailFlag.allCases.count, account(a.email) != nil {
                    notice = Notice(title: "旗のラベルを用意できませんでした", detail: "\(a.label)：通信できるようになったら、自動でもう一度試します。")
                }
            }
        }
    }

    /// 旗のラベルがなければ作る。`now` は、いま Gmail から受け取ったラベル。
    func readyFlags(_ email: String, _ now: [MailLabel]) async {
        guard groups.flagsOn, makingFlags.insert(email).inserted else { return }
        defer { makingFlags.remove(email) }
        var ids = groups.flagLabels[email] ?? [:], made = false
        for flag in MailFlag.allCases where !now.contains(where: { $0.id == ids[flag.rawValue] }) {
            // ほかの Mac で作ってあれば、それを使う。
            if let same = now.first(where: { $0.isUser && $0.name == flag.label }) { ids[flag.rawValue] = same.id; continue }
            guard let id = try? await gmail(email).createLabel(flag.label) else { ids[flag.rawValue] = nil; continue }
            ids[flag.rawValue] = id
            made = true
        }
        guard account(email) != nil else { return }
        if groups.flagLabels[email] != ids { groups.flagLabels[email] = ids; saveGroups() }
        if made { await reloadLabels(email, changed: []) }
    }

    func toggleFlag(_ flag: MailFlag, _ keys: [ThreadKey]) {
        let on = !keys.allSatisfy { key in thread(key).map { flags($0).contains(flag) } == true }
        for (account, some) in Dictionary(grouping: keys, by: \.account) {
            guard let id = flagIDs(account)[flag] else {
                notice = Notice(title: "旗の準備ができていません", detail: "\(label(account))：Gmail にラベルを作っています。少し待ってから、もう一度押してください。")
                Task { await reloadLabels(account, changed: []) }
                continue
            }
            if on { change(some, add: [id]) } else { change(some, remove: [id]) }
        }
    }

    /// スマホなど、ほかの画面で片づけたものと、返事が届いたものの旗を外す。
    /// 通信が切れたときは、次の同期で同じ変化からやり直せるよう、失敗を伝える。
    func lowerFlags(_ email: String, _ changes: MailChanges) async throws {
        let ids = flagIDs(email), watch = FlagWatch(changes, account: email, ids: ids)
        guard !watch.threads.isEmpty else { return }
        do {
            let api = try gmail(email)
            var found: [MailThread] = [], far: Set<String> = []
            for id in watch.threads {
                if let t = stores[email]?.threads[id], watch.knows(t) { found.append(t) } else { far.insert(id) }
            }
            // この Mac にないメールは、旗の付いたものだけを読む。
            if !far.isEmpty {
                var flagged: Set<String> = []
                for id in ids.values {
                    var page: String?
                    repeat {
                        let part = try await api.messages(.label(account: email, id: id, name: ""), page: page)
                        flagged.formUnion(part.found.map(\.thread))
                        page = part.next
                    } while page != nil
                }
                for (_, t) in try await inOrder(Array(far.intersection(flagged)), { id in (id, try await api.summary(id, version: nil)) }) { if let t { found.append(t) } }
            }
            for t in found {
                let off = watch.lowered(t)
                guard !off.isEmpty else { continue }
                do { try await api.modify(t.threadID, remove: off) } catch let e as GoogleError where e.kind != .network { continue }
                apply(t.id, add: [], remove: off)
            }
        } catch let e as GoogleError where e.kind != .network {}
    }
}

extension MailFlag {
    var icon: String { self == .todo ? "flag.fill" : "hourglass" }
    var color: Color { Color(hex: self == .todo ? 0xC0392B : 0xA86400) }
}

/// 一覧の行に出す印。
struct FlagMarks: View {
    @EnvironmentObject var model: AppModel
    var thread: MailThread
    var body: some View {
        ForEach(model.flags(thread), id: \.self) { f in
            Image(systemName: f.icon).font(.system(size: 11)).foregroundStyle(f.color).accessibilityLabel(model.flagName(f, thread.account)).help(model.flagName(f, thread.account))
        }
    }
}

/// 付け外しのボタン。一覧の行と、開いたメールの上に出す。
struct FlagButtons: View {
    @EnvironmentObject var model: AppModel
    var keys: [ThreadKey]
    var body: some View {
        if model.groups.flagsOn, let first = keys.first {
            ForEach(MailFlag.allCases, id: \.self) { f in
                let on = keys.allSatisfy { key in model.thread(key).map { model.flags($0).contains(f) } == true }
                IconButton(title: (keys.count > 1 ? "選んだ \(keys.count) 件の" : "") + "「\(model.flagName(f, first.account))」を\(on ? "外す" : "付ける")", icon: on ? f.icon : f == .todo ? "flag" : "hourglass") { model.toggleFlag(f, keys) }
                    .foregroundStyle(on ? f.color : Theme.sub)
            }
        }
    }
}
