import AppKit
import ClaudeMailCore
import UserNotifications

/// 相手の候補、署名、新着、招待、ラベル、配信停止。
extension AppModel {
    private static var contactsFile: URL { folderURL.appendingPathComponent("contacts.json") }

    func startExtras() {
        if !SelfTest.isOn {
            contacts = (try? JSONDecoder().decode(ContactBook.self, from: Data(contentsOf: Self.contactsFile))) ?? ContactBook()
        }
        loadGroups()
        try? FileManager.default.removeItem(at: Self.previewFolder)
        Notifier.shared.listen()
        Notifier.shared.open = { [weak self] key in
            guard let self, self.account(key.account) != nil else { return }
            NSApp.activate(ignoringOtherApps: true)
            self.showMail()
            self.select(key)
        }
    }

    func forget(_ email: String) {
        contacts.remove(account: email)
        saveContacts()
        groups.remove(account: email)
        saveGroups()
        scanned.remove(email)
        senders[email] = nil
        signatures[email] = nil
        settingsAccounts.remove(email)
        driveAccounts.remove(email)
    }

    // MARK: 宛先の候補

    func saveContacts() {
        known = [:]
        guard !SelfTest.isOn, let data = try? JSONEncoder().encode(contacts) else { return }
        try? data.write(to: Self.contactsFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.contactsFile.path)
    }
    func meet(_ threads: [MailThread]) {
        for t in threads { for m in t.messages where !m.isDraft { contacts.add(m.from, date: m.date, sent: false, account: t.account) } }
    }
    /// 起動してから 1 回だけ、新しい送信済みメールの宛先を覚える。
    func learn(_ email: String) async {
        guard scanned.insert(email).inserted else { return }
        Task.detached(priority: .background) { [cache] in cache.tidy(email) }
        do {
            for s in try await gmail(email).sentRecipients(skipping: contacts.scanned) { contacts.addSent(id: s.id, recipients: s.to, date: s.date, account: email) }
            if account(email) == nil { contacts.remove(account: email) }
            saveContacts()
        } catch { scanned.remove(email) }
    }

    // MARK: 署名

    func sender(_ email: String) async -> GmailAPI.Sender {
        if let known = senders[email] { return known }
        guard let new = try? await gmail(email).sender() else { return .init(name: "", signature: "") }
        senders[email] = new
        return new
    }
    func signature(_ email: String) async -> String {
        if let own = signatures[email] { return own.isEmpty ? "" : "<div>\(RichText.html(own))</div>" }
        return await sender(email).signature
    }
    /// 送るときに付く署名を、書きかけのメールに入れておく。
    func sign(_ key: ThreadKey) {
        guard let email = outgoing[key]?.account else { return }
        Task {
            let text = await signature(email)
            setSignature(text, key, for: email)
        }
    }

    // MARK: 新着

    /// 同期で新しく読んだもののうち、いま届いた未読を知らせる。
    func tellNew(_ email: String, _ threads: [MailThread]) {
        guard notifies else { return }
        let ads: Set = ["CATEGORY_PROMOTIONS", "CATEGORY_SOCIAL"]
        // 前からある未読が繰り上がっただけのものは、知らせない。
        let new = threads.filter { t in
            guard let m = t.latest, m.labels.isSuperset(of: ["INBOX", "UNREAD"]), noticed.insert(m.id).inserted, m.date > started.addingTimeInterval(-60) else { return false }
            return m.from.email.lowercased() != email.lowercased() && (notifiesAds || t.labels.isDisjoint(with: ads))
        }
        guard !new.isEmpty else { return }
        if new.count > 3 {
            Notifier.shared.tell(title: "新着メール \(new.count) 件", subtitle: label(email), body: new.prefix(4).compactMap { $0.latest?.from.display }.joined(separator: "、"), key: new[0].id)
        } else {
            for t in new { Notifier.shared.tell(title: t.latest?.from.display ?? "", subtitle: t.subject, body: t.snippet, key: t.id) }
        }
    }

    // MARK: 招待

    func invite(_ message: MailMessage) -> Invite? { message.invite ?? fetchedInvites[message.id] }
    func loadInvite(_ message: MailMessage, account: String) async {
        if let file = message.inviteFile, fetchedInvites[message.id] == nil, let data = try? await attachment(file, account) {
            fetchedInvites[message.id] = Invite(ics: String(decoding: data, as: UTF8.self))
        }
        if let invite = invite(message), !invite.cancelled, asked.insert("\(account)/\(invite.uid)").inserted, let answer = try? await calendarAPI(account).answer(to: invite.uid) { answers["\(account)/\(invite.uid)"] = answer }
    }
    func answer(_ answer: Invite.Answer, _ invite: Invite, account: String) async {
        do {
            try await calendarAPI(account).answer(answer, to: invite.uid)
            answers["\(account)/\(invite.uid)"] = answer
            for thread in full.values where thread.account == account && thread.latest.flatMap({ self.invite($0) })?.uid == invite.uid { groups.read(thread, invite: false) }
            saveGroups()
            toast = Toast(text: "「\(answer.name)」と返事をしました")
            calendar.reload(relist: true)
        } catch { fail("返事ができませんでした", error) }
    }

    /// メールの件名と日時を入れて、予定の入力画面を開く。
    func makeEvent(_ key: ThreadKey) {
        Task {
            guard let thread = try? await body(key), let latest = thread.latest else { return }
            let found = MailDates.first(in: latest.subject + "\n" + latest.text, sent: latest.date)
            let title = thread.subject.replacingOccurrences(of: #"^((re|fwd?)\s*:\s*)+"#, with: "", options: [.regularExpression, .caseInsensitive])
            showCalendar()
            calendar.draft(title: title, note: "\(latest.from.full) からのメール（\(Dates.day(latest.date))）", at: found)
        }
    }

    // MARK: ラベル

    func newLabel(_ account: String, moving keys: [ThreadKey] = []) {
        guard let name = Ask.text("新しいラベル", "「家/学校」のように / で区切ると、中に入れられます。", button: "作る") else { return }
        makeLabel(name, account, moving: keys)
    }
    func makeLabel(_ name: String, _ account: String, moving keys: [ThreadKey] = []) {
        Task {
            do {
                let id = try await gmail(account).createLabel(name)
                await reloadLabels(account)
                if !keys.isEmpty { move(keys, to: .label(account: account, id: id, name: name)) }
            } catch { fail("ラベルを作れませんでした", error) }
        }
    }
    func renameLabel(_ id: String, _ old: String, _ account: String) {
        guard let name = Ask.text("ラベルの名前を変える", "", value: old, button: "変える"), name != old else { return }
        Task {
            do {
                let api = try gmail(account)
                try await api.renameLabel(id, to: name)
                // 中に入っているラベルの名前には、親の名前が付いている。
                for child in labels[account] ?? [] where child.isUser && child.name.hasPrefix(old + "/") {
                    try await api.renameLabel(child.id, to: name + child.name.dropFirst(old.count))
                }
                if case .label(account, id, _) = folder { open(.label(account: account, id: id, name: name)) }
            } catch { fail("名前を変えられませんでした", error) }
            await reloadLabels(account)
        }
    }
    // MARK: 配信停止

    func unsubscribe(_ message: MailMessage, account: String) {
        guard let way = message.unsubscribe else { return }
        let detail: String
        switch way {
        case .oneClick: detail = "差出人に、配信をやめるよう伝えます。"
        case .mail(let to, _): detail = "\(to) に、配信をやめるメールを送ります。"
        case .page: detail = "ブラウザーで、差出人の配信停止のページを開きます。"
        }
        guard Ask.sure("「\(message.from.display)」の配信を止めますか？", detail, button: "止める") else { return }
        Task {
            do {
                switch way {
                case .page(let url): NSWorkspace.shared.open(url); return
                case .oneClick(let url):
                    var request = URLRequest(url: url)
                    request.httpMethod = "POST"
                    request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
                    request.httpBody = Data("List-Unsubscribe=One-Click".utf8)
                    let session = URLSession(configuration: .ephemeral)
                    let (_, response) = try await session.data(for: request)
                    guard (200..<300).contains((response as? HTTPURLResponse)?.statusCode ?? 0) else { throw GoogleError("差出人の側で受け付けられませんでした。メールの中のリンクから止めてください。") }
                case .mail(let to, let subject):
                    var mail = Outgoing(account: account)
                    (mail.to, mail.subject, mail.draft) = (to, subject, Draft(text: "unsubscribe"))
                    try await gmail(account).send(mail.mime(senderName: sender(account).name, final: false), thread: nil)
                }
                toast = Toast(text: "配信停止を頼みました。止まるまで数日かかることがあります")
            } catch { fail("配信を止められませんでした", error) }
        }
    }

    // MARK: 印刷

    func printMail(_ message: MailMessage, account: String, in window: NSWindow? = nil, to file: URL? = nil) {
        guard let window = window ?? NSApp.keyWindow else { return }
        Task { Printer.print(message, images: await inlineImages(message, account: account), remote: showsImages(message), in: window, to: file) }
    }
    /// 開いているメールの、いちばん新しい 1 通。
    func printCurrent() {
        guard let key = current, let message = full[key]?.latest else { return }
        printMail(message, account: key.account)
    }

    // MARK: 添付をその場で見る

    static var previewFolder: URL { FileManager.default.temporaryDirectory.appendingPathComponent("ClaudeMail-preview") }

    func preview(_ file: MailAttachment, account: String) async -> URL? {
        do {
            busy(file.id, true)
            defer { busy(file.id, false) }
            let data = try await attachment(file, account)
            let folder = Self.previewFolder.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            return try Self.write(data, as: file.name, in: folder)
        } catch { fail("添付を開けませんでした", error); return nil }
    }

    /// 予定に付いたファイルを、ドライブから読む。`small` なら、軽い画像だけ。
    func driveFile(_ id: String, account: String, small: Bool) async throws -> URL? {
        if let url = driveFiles[id] { return url }
        guard let session = sessions[account] else { return nil }
        let drive = DriveAPI(session: session)
        let info = try await drive.info(id)
        if small, !info.isImage || info.bytes > 15_000_000 { return nil }
        let data = try await drive.data(id, info)
        let folder = Self.previewFolder.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = try Self.write(data, as: info.fileName, in: folder)
        driveFiles[id] = url
        return url
    }

    static func write(_ data: Data, as name: String, in folder: URL) throws -> URL {
        var name = name.components(separatedBy: CharacterSet(charactersIn: "/:\\\0").union(.newlines)).joined(separator: "_")
        while name.hasPrefix(".") { name.removeFirst() }
        if name.isEmpty { name = "添付" }
        var url = folder.appendingPathComponent(name)
        let (base, ext) = (url.deletingPathExtension().lastPathComponent, url.pathExtension)
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base) \(n)" + (ext.isEmpty ? "" : ".\(ext)"))
            n += 1
        }
        try data.write(to: url, options: .withoutOverwriting)
        // ブラウザーで落としたものと同じく、開く前に macOS の確認が入るようにする。
        var values = URLResourceValues()
        values.quarantineProperties = [kLSQuarantineAgentNameKey as String: "ClaudeMail", kLSQuarantineTypeKey as String: kLSQuarantineTypeEmailAttachment as String]
        try? url.setResourceValues(values)
        return url
    }
}

/// 短い入力や確認。
@MainActor
enum Ask {
    static func text(_ title: String, _ detail: String, value: String = "", button: String, mayBeEmpty: Bool = false) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "キャンセル")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = value
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty && !mayBeEmpty ? nil : text
    }
    static func sure(_ title: String, _ detail: String, button: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "キャンセル")
        return alert.runModal() == .alertFirstButtonReturn
    }
}

extension Ask {
    /// 選んだ番号。キャンセルなら nil。
    static func choose(_ title: String, _ detail: String, _ options: [String]) -> Int? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        for o in options { alert.addButton(withTitle: o) }
        alert.addButton(withTitle: "キャンセル").keyEquivalent = "\u{1b}"
        let i = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return options.indices.contains(i) ? i : nil
    }
}

/// macOS の通知。
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    var open: (ThreadKey) -> Void = { _ in }
    /// 試験のときは、出す代わりにここへ残す。
    private(set) var told: [String] = []
    private var asked = false

    /// 知らせを押して起動したときも受け取れるよう、起動してすぐに呼ぶ。
    func listen() { if !SelfTest.isOn { UNUserNotificationCenter.current().delegate = self } }

    /// 最初の 1 回だけ、macOS が許可を尋ねる。
    func ask() {
        guard !asked, !SelfTest.isOn else { return }
        asked = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func tell(title: String, subtitle: String, body: String, key: ThreadKey) {
        told.append(subtitle)
        guard !SelfTest.isOn else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.subtitle = subtitle
        content.body = body
        content.sound = .default
        content.userInfo = ["account": key.account, "id": key.id]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)) { _ in }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) { done([.banner]) }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        if let account = info["account"] as? String, let id = info["id"] as? String {
            Task { @MainActor in self.open(ThreadKey(account: account, id: id)) }
        }
        done()
    }
}
