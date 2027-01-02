import ClaudeMailCore
import Foundation

/// 受信トレイを、要返信・要確認・お知らせ・配信に分ける。
extension AppModel {
    private static var groupsFile: URL { folderURL.appendingPathComponent("groups.json") }

    /// 今の一覧を分けて見せているか。検索の結果や、ほかのフォルダーは分けない。
    var grouping: Bool { grouped && folder == .system("INBOX") && searched.isEmpty }

    func group(_ thread: MailThread) -> MailGroup {
        let version = "\(thread.historyID)/\(thread.messages.count)"
        if let same = known[thread.id], same.version == version { return same.group }
        let new = groups.group(thread, known: contacts.hasWritten)
        known[thread.id] = (version, new)
        return new
    }

    var sections: [(group: MailGroup, threads: [MailThread])] {
        let all = Dictionary(grouping: allThreads, by: group)
        return groups.order.map { ($0, all[$0] ?? []) }
    }

    func loadGroups() {
        if !SelfTest.isOn, let saved = try? JSONDecoder().decode(GroupBook.self, from: Data(contentsOf: Self.groupsFile)) { groups = saved }
    }
    func saveGroups() {
        guard !SelfTest.isOn, let data = try? JSONEncoder().encode(groups) else { return }
        try? data.write(to: Self.groupsFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.groupsFile.path)
    }

    /// 一覧の書き出しだけでは足りないメールの本文を、裏で少しずつ読んで決める。
    func readForGroups(_ threads: [MailThread]) {
        guard grouped else { return }
        let wanted = threads.filter { groups.wantsBody($0, known: contacts.hasWritten) && reading.insert($0.id).inserted }
        guard !wanted.isEmpty else { return }
        Task {
            for t in wanted {
                await GoogleSession.$ceiling.withValue(GoogleSession.background) {
                    if let thread = try? await body(t.id) { await readGroup(thread) }
                }
                reading.remove(t.id)
            }
            saveGroups()
        }
    }
    func readGroup(_ thread: MailThread) async {
        guard let latest = thread.latest else { return }
        await loadInvite(latest, account: thread.account)
        let open = invite(latest).map { !$0.cancelled && $0.end > Date() && answers["\(thread.account)/\($0.uid)"] == nil }
        groups.read(thread, invite: open)
    }

    // MARK: 設定

    func setByTask(_ on: Bool) { groups.byTask = on; regroupAll() }
    func saveStyle(_ style: TaskStyle) { groups.setStyle(style); regroupAll() }
    func setRulesOn(_ on: Bool) { groups.rulesOn = on; regroupAll() }
    /// `place` が nil なら消す。`tell` なら、知らせて、元に戻せるようにする。
    func setRule(_ id: String, _ place: MailGroup?, tell: Bool = false) {
        let old = groups.rule(id)
        groups.setRule(id, place)
        regroupAll()
        guard tell else { return }
        let undo = { [weak self] in
            guard let self else { return }
            self.lastUndo = nil
            self.groups.setRule(id, old)
            self.regroupAll()
        }
        lastUndo = undo
        let who = id.hasPrefix("@") ? "\(id) の全員" : id
        toast = Toast(text: place.map { "\(who)を「\($0.placeName)」に入れます" } ?? "\(who)の決まりを消しました", button: "元に戻す", action: undo)
    }
    /// 決め方が変わった。覚えた本文の結果がないものは、読み直して決める。
    private func regroupAll() {
        saveGroups()
        readForGroups(stores.values.flatMap { $0.list(.system("INBOX"))?.threads ?? [] })
    }

    /// グループの中の、いま一覧に出ているメールをまとめて片づける。
    func clear(_ group: MailGroup, to place: Place) {
        move(sections.first { $0.group == group }?.threads.map(\.id) ?? [], to: place)
    }

    func regroup(_ keys: [ThreadKey], to group: MailGroup) {
        let threads = keys.compactMap(thread).filter { self.group($0) != group }
        guard !threads.isEmpty else { return }
        let before = groups
        for t in threads { groups.teach(t, group) }
        saveGroups()
        let learned = group == .notice || group == .broadcast
        let undo = { [weak self] in
            guard let self else { return }
            self.lastUndo = nil
            self.groups.undo(threads, to: before)
            self.saveGroups()
        }
        lastUndo = undo
        toast = Toast(text: "「\(groups.name(group))」に移しました" + (learned ? "。この差出人は次からここに入ります" : ""), button: "元に戻す", action: undo)
    }
}
