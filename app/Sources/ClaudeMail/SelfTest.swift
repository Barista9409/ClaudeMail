import AppKit
import ClaudeMailCore
import SwiftUI
import WebKit

/// 自動テスト用。環境変数があるときだけ、手元の偽 Google につなぎ、決まった操作をして画面を画像に残す。
/// 本物の Google と Keychain には触らない。
@MainActor
enum SelfTest {
    private static var folder: URL? { ProcessInfo.processInfo.environment["CLAUDEMAIL_SELFTEST"].map { URL(fileURLWithPath: $0) } }

    static var isOn: Bool { folder != nil }

    /// 試験でつかむ場所。窓の左上からの位置。
    static var spots: [String: CGRect] = [:]
    /// 一覧の行が、いま画面に出している状態（選んだ色、未読）。
    static var rows: [String: [Bool]] = [:]
    /// Claude に渡した指示。
    static var asked: [String] = []

    /// 行う区切り（scripts/scope.sh）。指定がなければ全部。
    private static func on(_ part: String) -> Bool {
        ProcessInfo.processInfo.environment["CLAUDEMAIL_TEST_PARTS"].map { $0.split(separator: " ").contains(Substring(part)) } ?? true
    }

    /// 身代わりの Claude（test/fake-claude.swift）を前に出し、指示を渡す。
    static func openClaude(_ prompt: String?) {
        if let prompt { asked.append(prompt); tellClaude(["do": "new", "text": prompt]) }
        guard let app = ProcessInfo.processInfo.environment["CLAUDEMAIL_FAKE_CLAUDE"] else { return }
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app), configuration: NSWorkspace.OpenConfiguration())
    }
    private static func tellClaude(_ order: [String: String]) {
        try? JSONEncoder().encode(order).write(to: folder!.appendingPathComponent("claude-open.json"), options: .atomic)
    }
    /// 身代わりの Claude で送られた文と、場所。
    private static var heard: [[String: String]] {
        (try? Data(contentsOf: folder!.appendingPathComponent("claude-sent.json"))).flatMap { try? JSONDecoder().decode([[String: String]].self, from: $0) } ?? []
    }

    static func prepare(_ model: AppModel) {
        guard folder != nil else { return }
        let port = ProcessInfo.processInfo.environment["CLAUDEMAIL_FAKE_GOOGLE"] ?? "0"
        model.useTestServer(URL(string: "http://127.0.0.1:\(port)")!)
    }

    /// 偽の Google に届いた問い合わせ。読むと空になる。
    private static func calls() async -> [String] {
        let port = ProcessInfo.processInfo.environment["CLAUDEMAIL_FAKE_GOOGLE"] ?? "0"
        guard let (data, _) = try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/debug/calls")!) else { return [] }
        return (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }

    static func run(_ model: AppModel) {
        guard folder != nil else { return }
        if let port = ProcessInfo.processInfo.environment["CLAUDEMAIL_FAKE_UPDATE"] { return update(model, port) }
        Task {
            await pause(2)
            main?.setContentSize(NSSize(width: 1280, height: 800))
            await pause(1)
            shoot("welcome")
            for count in 1...2 {
                model.addAccount()
                await until { model.accounts.count == count && !model.signingIn }
            }
            model.rename("hana@example.com", to: "個人")
            model.rename("hana@work.example", to: "仕事")
            let news = ThreadKey(account: "hana@example.com", id: "news")
            let wallpaper = ThreadKey(account: "hana@example.com", id: "wallpaper")
            await until { model.allThreads.count >= 6 }
            if on("list") {
                // アカウントの順番を入れ替えて、元に戻す。端からは動かない。
                let order = model.accounts.map(\.email)
                model.stepAccount(order[0], -1)
                precondition(model.accounts.map(\.email) == order)
                model.stepAccount(order[0], 1)
                precondition(model.accounts.map(\.email) == [order[1], order[0]] + order.dropFirst(2))
                await pause(1)
                shoot("account-order")
                model.stepAccount(order[0], -1)
                precondition(model.accounts.map(\.email) == order)
                // 受信トレイを 4 つに分ける。
                @MainActor func names(_ g: MailGroup) -> Set<String> { Set(model.sections.first { $0.group == g }!.threads.map(\.threadID)) }
                await until { names(.reply) == ["wallpaper", "meeting", "expense"] && names(.check).isEmpty && names(.notice) == ["news", "trip"] && names(.broadcast) == ["sale"] }
                await pause(1)
                shoot("groups")
                // 「お知らせ」へ引きずると、その差出人を覚える。
                await drag("group", from: "row:expense", to: "group:お知らせ")
                await until { names(.notice) == ["news", "trip", "expense"] && names(.reply) == ["wallpaper", "meeting"] }
                model.toast?.action()
                await until { names(.reply).contains("expense") }
                // 並べ替えは、グループの中にも、分けない一覧にも効く。
                model.order = .oldest
                await until { model.visibleThreads.count >= 5 && model.sections.allSatisfy { s in zip(s.threads, s.threads.dropFirst()).allSatisfy { $0.date <= $1.date } } }
                model.grouped = false
                model.order = .sender
                await pause(1)
                shoot("sort")
                (model.grouped, model.order) = (true, .newest)
                model.select(news)
                await pause(3)
                shoot("html")
                // 止めていた画像を許すと、手元の画像も、本物の https の画像も出る。開き直しても出る。
                model.trustImages("library@example.org")
                await untilImages(2)
                shoot("images")
                model.select(wallpaper)
                await until { model.selected?.id == wallpaper }
                await pause(1)
                model.select(news)
                await untilImages(2)
                // 「お知らせ」をまとめてアーカイブして、元に戻す。
                model.clear(.notice, to: .archive)
                await until { model.lastUndo != nil && names(.notice).isEmpty }
                model.lastUndo?()
                await until { names(.notice) == ["news", "trip"] }
                model.select(wallpaper)
                await until { model.selected?.id == wallpaper && model.selected?.unread == false }
                await until { rows["wallpaper"] == [true, false] && rows["news"]?[0] == false }
                await pause(1)
                shoot("read")

                // ダブルクリックで、1 通だけの窓を開く。
                await drag("open", from: "row:news", to: "row:news")
                await until { model.windows[news] != nil && model.full[news] != nil }
                await pause(2)
                shoot("mail-window", window: model.windows[news])
                model.windows[news]?.close()
                await until { model.windows.isEmpty }
                model.select(wallpaper)
                await until { model.selected?.id == wallpaper }

                // 本物のマウスで、一覧から左のラベルへ引きずる。
                let trip = ThreadKey(account: "hana@example.com", id: "trip")
                await drag("mail", from: "row:trip", to: "folder:住まい")
                await until { !model.visibleThreads.contains { $0.id == trip } && model.lastUndo != nil }
                model.lastUndo?()
                await until { model.thread(trip)?.labels.isSuperset(of: ["INBOX", "Label_2"]) == true }
                precondition(model.thread(trip)?.labels.contains("Label_1") == false)
                // 2 件をまとめてアーカイブし、アーカイブの一覧に出るのを見て、元に戻す。
                model.click(trip, .command)
                await until { rows["wallpaper"]?[0] == true && rows["trip"]?[0] == true && rows["news"]?[0] == false }
                await pause(1)
                shoot("bulk")
                // 行の上に出る小さなボタンを押しても、選んだ全部が動く。
                await drag("bulk", from: "row:trip", to: "row:trip", press: CGSize(width: 58, height: 22))
                await until { model.lastUndo != nil && !model.visibleThreads.contains { $0.id == trip || $0.id == wallpaper } }
                model.open(.archive)
                await until { model.visibleThreads.count == 4 }
                await pause(1)
                await until { model.visibleThreads.allSatisfy { rows[$0.threadID]?[0] == false } }
                shoot("archive")
                // 検索の結果から範囲で選ぶ。色の付いた行と、動くメールが、ぴったり同じになる。
                model.query = "の"
                model.search()
                let insurance = ThreadKey(account: "hana@example.com", id: "insurance")
                await until { !model.loading && Set(model.visibleThreads.map(\.id)).isSuperset(of: [wallpaper, trip, insurance]) }
                let found = model.visibleThreads.map(\.id), range = Array(found[found.firstIndex(of: wallpaper)!...found.firstIndex(of: trip)!])
                model.click(wallpaper, [])
                await until { model.selected?.id == wallpaper }
                model.click(trip, .shift)
                // 画面の外の行は、まだ描かれていないことがある。
                await until { found.allSatisfy { (rows[$0.id]?[0] ?? false) == range.contains($0) } }
                precondition(model.targets == range && !range.contains(insurance), "選んだ行と、動かす相手が違う")
                await pause(1)
                shoot("search-range")
                let before = Set(found.filter { model.thread($0)!.labels.contains("INBOX") })
                precondition(before.isDisjoint(with: [wallpaper, trip]))
                // 受信トレイへ移す。選んだものだけが動き、選択は外れる。
                model.move(model.targets, to: .inbox)
                await until { model.picked.isEmpty && found.allSatisfy { rows[$0.id]?[0] != true } }
                precondition(Set(found.filter { model.thread($0)!.labels.contains("INBOX") }) == before.union(range), "選んでいないメールまで動いた")
                model.open(.system("INBOX"))
                precondition(!model.allThreads.isEmpty, "前に見た一覧が、すぐ出ていない")
                await until { model.visibleThreads.contains { $0.id == wallpaper } && model.visibleThreads.contains { $0.id == trip } }
                // 下まで送ると、押さなくても続きを読み込む。
                model.open(.system("SENT"))
                await until { !model.loading && model.hasMore && model.visibleThreads.count >= 20 }
                for _ in 0..<40 where model.hasMore {
                    if let last = model.visibleThreads.last { model.select(last.id) }
                    await pause(0.5)
                }
                await until { !model.hasMore && model.visibleThreads.count >= 61 }
                // 長いやり取りは、前のメールを 1 行にまとめ、押すと広がる。
                let long = ThreadKey(account: "hana@work.example", id: "log0")
                model.select(long)
                await until { spots["fold"] != nil && spots["card:log0-6"] != nil }
                precondition(spots["card:log0-1"] == nil && spots["card:log0-5"] == nil, "前のメールがまとまっていない")
                await pause(1)
                shoot("folded")
                await drag("fold", from: "fold", to: "fold", press: CGSize(width: 500, height: 18))
                await until { (1...5).allSatisfy { spots["card:log0-\($0)"] != nil } }
                await pause(1)
                shoot("unfolded")
                // 受信トレイをすべて既読にして、元に戻す。左の未読の数も合う。
                let box = Folder.system("INBOX")
                model.open(box)
                await until { model.countText(box) == "（1）" && rows["meeting"]?[1] == true }
                await pause(1)
                shoot("unread")
                model.readAll(box)
                await until { model.clearing == nil && model.countText(box) == "" && rows["meeting"]?[1] == false }
                await until { model.toast?.text == "「受信トレイ」の 1 通を既読にしました" }
                model.toast?.action()
                await until { model.countText(box) == "（1）" && rows["meeting"]?[1] == true }
                // スター付きの一覧でスターを外すと、読み直さなくても、すぐ消える。付け直すと戻る。
                model.open(.system("STARRED"))
                await until { !model.loading && !model.visibleThreads.isEmpty }
                let starred = model.visibleThreads[0].id
                model.select(starred)
                await until { model.selected?.id == starred }
                model.toggleStar([starred])
                precondition(!model.visibleThreads.contains { $0.id == starred } && model.selectedID == starred, "スターを外しても、一覧に残っている")
                model.toggleStar([starred])
                precondition(model.visibleThreads.contains { $0.id == starred }, "スターを付け直しても、一覧に戻らない")
                model.open(box)
                await until { model.visibleThreads.contains { $0.threadID == "meeting" } }
                // ⌘A で、一覧に出ているメールを全部選ぶ。開いていないので、既読にはならない。検索の欄では、文字の全選択のまま。
                model.select(wallpaper)
                await until { model.selected?.id == wallpaper }
                main?.makeKeyAndOrderFront(nil)
                main?.makeFirstResponder(nil)
                await pause(1)
                pressAll()
                await until { Set(model.targets) == Set(model.visibleThreads.map(\.id)) && model.targets.count > 2 }
                await until { model.visibleThreads.allSatisfy { rows[$0.threadID]?[0] != false } }
                precondition(rows["meeting"]?[1] == true, "選んだだけで既読になった")
                await pause(1)
                shoot("pick-all")
                model.select(wallpaper)
                await until { model.selected?.id == wallpaper && model.picked.isEmpty }
                model.focusSearch()
                await until { main?.firstResponder is NSText }
                pressAll()
                await pause(1)
                precondition(model.picked.isEmpty, "検索の欄で ⌘A を押したら、メールが選ばれた")
                main?.makeFirstResponder(nil)
                // 迷惑メールを、一覧を開かないまま全部ゴミ箱へ移し、元に戻す。
                let junk = ThreadKey(account: "hana@example.com", id: "spam")
                model.trashSpam()
                await until { model.clearing == nil && model.toast?.text == "迷惑メール 1 件をゴミ箱に移しました" }
                model.open(.system("TRASH"))
                await until { !model.loading && model.visibleThreads.contains { $0.id == junk } }
                precondition(model.thread(junk)?.labels.contains("SPAM") == false)
                model.lastUndo?()
                await until { !model.visibleThreads.contains { $0.id == junk } }
                await pause(2)
                model.open(.system("SPAM"))
                await until { !model.loading && model.visibleThreads.map(\.id) == [junk] }
                precondition(model.thread(junk)?.labels.contains("TRASH") == false)
                // 一覧を開いているときは、行がすぐ消える。
                model.trashSpam()
                await until { model.clearing == nil && model.visibleThreads.isEmpty && model.lastUndo != nil }
                model.lastUndo?()
                await until { model.visibleThreads.map(\.id) == [junk] }
                await pause(2)
                model.open(box)
                await until { model.visibleThreads.contains { $0.threadID == "meeting" } }
                // 左の欄：開いている項目を隠すと受信トレイに戻る。順番も変わり、覚える。
                let all = AppModel.mainKeys
                model.open(.system("SENT"))
                model.hideSide("SENT", true)
                await until { model.folder == box }
                model.hideSide(Folder.all.sideKey, true)
                model.stepSide("TRASH", -1, in: all)
                let shown = model.side.shown(all)
                precondition(!shown.contains("SENT") && !shown.contains(Folder.all.sideKey) && shown.count == all.count - 2, "隠した項目が残っている")
                precondition(UserDefaults.standard.data(forKey: "side").flatMap { try? JSONDecoder().decode(SideOrder.self, from: $0) } == model.side, "並びを覚えていない")
                await pause(1)
                shoot("side")
                model.sideEditing = true
                await until { main?.attachedSheet != nil }
                await pause(1)
                shoot("side-editor", window: main?.attachedSheet)
                model.sideEditing = false
                await until { main?.attachedSheet == nil }
                model.side = SideOrder()
                await groupsAndFlags(model, wallpaper)
            }
            // どの区切りから始めても、この 2 通は読んである。
            for key in [news, wallpaper] {
                model.select(key)
                await until { model.selected?.id == key && model.full[key] != nil }
            }

            if on("calendar") {
                model.screen = .calendar
                await until { !model.calendar.events.isEmpty && !model.calendar.loading }
                await pause(1)
                shoot("week")
                // 予定を 1 時間下へ引きずる。
                if let old = model.calendar.events.first(where: { $0.title == "定例会議" }) {
                    await drag("event", from: "event:定例会議", to: "event:定例会議", down: 1)
                    await until { model.calendar.events.first { $0.title == "定例会議" }?.start == old.start.addingTimeInterval(3600) }
                    // 保存が終わって読み直した後も、元に戻せる。戻すと、保存し直される。
                    await until { !model.calendar.busy && !model.calendar.loading }
                    precondition(model.toast?.button == "元に戻す", "\(String(describing: model.toast))")
                    model.toast?.action()
                    await until { model.calendar.events.first { $0.title == "定例会議" }?.start == old.start }
                    await pause(1)
                    await until { !model.calendar.busy && !model.calendar.loading }
                    precondition(model.calendar.events.first { $0.title == "定例会議" }?.start == old.start)
                }
                model.calendar.mode = .day
                await pause(1)
                shoot("day")
                model.calendar.mode = .week
                // 予定を押すと吹き出し。添付の写真もその場に出る。
                let meeting = model.calendar.events.first { $0.title == "面談" }!
                model.calendar.day = meeting.start
                await pause(1)
                let spot = "\(meeting.id)|\(model.calendar.math.startOfDay(for: meeting.start).timeIntervalSince1970)"
                model.calendar.opened = spot
                await until { popover != nil }
                await pause(1)
                shoot("card", window: popover)
                model.addAccount(hint: "hana@example.com", drive: true)
                await until { model.driveAccounts.contains("hana@example.com") && !model.signingIn && !model.calendar.loading }
                model.calendar.opened = spot
                await until { model.driveFiles.count == 3 }
                await pause(1)
                shoot("card-files", window: popover)
                PreviewWindow.show(model.driveFiles["drive-map-1"]!, title: "地図.png")
                await pause(2)
                shoot("file", window: PreviewWindow.window)
                PreviewWindow.window?.close()
                // 長いメモと添付のある予定を、編集の画面で開く。
                model.calendar.edit(meeting)
                await until { main?.attachedSheet != nil }
                await pause(2)
                shoot("editor", window: main?.attachedSheet)
                model.calendar.form = nil
                await until { main?.attachedSheet == nil }
                // 空いた所を押すと、小さな入力欄。
                await drag("slot", from: "event:面談", to: "event:面談", down: 5, start: 4)
                await until { model.calendar.quick != nil && popover != nil }
                await pause(1)
                shoot("quick", window: popover)
                shoot("quick-week")
                model.calendar.quick = nil
                model.calendar.day = Date()
                // カレンダーだけの窓を開き、元の窓はメールに戻る。
                model.openCalendarWindow()
                await until { model.calendarWindow != nil && model.screen == .mail && !model.calendar.loading }
                await pause(1)
                shoot("calendar-window", window: model.calendarWindow)
                model.showCalendar()
                precondition(model.screen == .mail)
                model.calendarWindow?.close()
                await until { model.calendarWindow == nil }
                model.showCalendar()
                await until { model.screen == .calendar }
                model.calendar.mode = .month
                await pause(2)
                shoot("month")
                // ホイールで 1 週ずつ送る。
                let top = model.calendar.days[0]
                await drag("wheel", from: "month:ピアノ", to: "month:ピアノ", scroll: true)
                await until { model.calendar.days[0] > top }
                await pause(1)
                shoot("month-rolled")
                model.calendar.day = Date()
                await pause(1)
                if let e = model.calendar.events.first(where: { $0.title == "ピアノ" }) { model.calendar.edit(e) }
                await until { main?.attachedSheet != nil }
                await pause(2)
                shoot("event", window: main?.attachedSheet)
                // 予定を作って保存する。
                var form = CalendarModel.Form(start: Date(), end: Date().addingTimeInterval(3600), calendar: "hana@example.com/hana@example.com")
                form.title = "試験の予定"
                form.rule = Recurrence(.weekly([Calendar.current.component(.weekday, from: Date())]), end: .count(4))
                model.calendar.save(form, scope: .one)
                await until { model.calendar.events.contains { $0.title == "試験の予定" } && main?.attachedSheet == nil }
                model.screen = .mail
            }

            if on("mail") {
                // 招待に返事をする。
                let invited = ThreadKey(account: "hana@work.example", id: "invite")
                model.open(.archive)
                await until { model.visibleThreads.contains { $0.id == invited } }
                model.select(invited)
                await until { model.selected?.messages[0].invite != nil }
                await model.answer(.accepted, model.selected!.messages[0].invite!, account: invited.account)
                await until { model.answers["hana@work.example/invite-1@example.net"] == .accepted }
                await pause(1)
                shoot("invite")
                model.open(.system("INBOX"))

                // ラベルを作る。届いたメールを知らせる。
                model.makeLabel("家/学校", "hana@example.com")
                await until { model.labels["hana@example.com"]?.contains { $0.name == "家/学校" } == true }
                let google = ProcessInfo.processInfo.environment["CLAUDEMAIL_FAKE_GOOGLE"] ?? "0"
                _ = try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(google)/debug/arrive")!)
                model.refresh(quiet: true)
                await until { Notifier.shared.told == ["今とどいたメール"] && model.visibleThreads.contains { $0.threadID == "arrived" } }

                // 添付をその場で見るファイルと、印刷の中身。
                let paper = model.full[wallpaper]!.messages[0]
                let looked = await model.preview(paper.attachments[0], account: wallpaper.account)
                precondition(looked?.lastPathComponent == "見積書.pdf" && FileManager.default.fileExists(atPath: looked!.path))
                let pdf = folder!.appendingPathComponent("print.pdf")
                model.printMail(paper, account: wallpaper.account, in: main, to: pdf)
                await until { FileManager.default.fileExists(atPath: pdf.path) }
                await pause(1)

                // 振り分けの設定は、許可を足してから開く。
                model.addAccount(hint: "hana@example.com", settings: true)
                await until { model.settingsAccounts.contains("hana@example.com") && !model.signingIn }
                model.setRule("@example.ac.jp", .check)
                model.setByTask(true)
                model.setRulesOn(true)
                for name in ["accounts", "mail", "groups", "automatic", "claude"] {
                    model.settingsTab = name
                    if name == "automatic" { model.filterFrom = ThreadKey(account: "hana@example.com", id: "midori@example.net") }
                    let view = SettingsView()
                    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 680), styleMask: [.titled], backing: .buffered, defer: false)
                    window.isReleasedWhenClosed = false
                    window.contentView = NSHostingView(rootView: view.environmentObject(model))
                    window.orderFront(nil)
                    await pause(2)
                    shoot("settings-\(name)", window: window)
                    window.close()
                }
                model.setRule("@example.ac.jp", nil)
                model.setByTask(false)
                model.setRulesOn(false)

                model.select(wallpaper)
                await until { model.selected?.id == wallpaper }
                // 控えが Mac に残り、開き直しても、本文も一覧も取り寄せ直さない。
                await until { model.cache.mail("hana@example.com")?.list(.system("INBOX"))?.threads.contains { $0.threadID == "arrived" } == true }
                await until { model.cache.body(wallpaper) != nil && !model.loading }
                await pause(2)
                _ = await calls()
                model.select(news)
                await until { model.selected?.id == news }
                model.select(wallpaper)
                await until { model.selected?.id == wallpaper }
                model.open(.archive)
                model.open(.system("INBOX"))
                precondition(!model.allThreads.isEmpty)
                await until { !model.loading }
                await pause(1)
                let used = await calls()
                precondition(!used.contains { $0.hasPrefix("GET threads") }, "控えがあるのに読み直した：\(used)")
                // 開いたままのメールを未読に戻すと、一覧に戻り、確認しても既読にならない。
                model.select(wallpaper)
                await until { model.selected?.id == wallpaper }
                model.change([wallpaper], add: ["UNREAD"])
                precondition(model.selectedID == nil)
                await pause(1)
                model.refresh(quiet: true)
                await pause(2)
                precondition(model.thread(wallpaper)?.unread == true)
                // 返信を開くと、すぐ打てる。ほかの相手がいれば、全員に切り替えられる。
                let meet = ThreadKey(account: "hana@work.example", id: "meeting")
                model.select(meet)
                await until { model.selected?.id == meet }
                model.startReply()
                await until { main?.firstResponder is NSTextView }
                precondition(model.others(meet) == 1)
                model.turnReply(meet, .replyAll)
                precondition(model.outgoing[meet]?.cc.contains("sato@example.net") == true)
                await pause(1)
                shoot("reply-all")
                model.discard(meet)
                // 本文を書かずに転送できる。元の添付が付く。
                model.select(wallpaper)
                await until { model.selected?.id == wallpaper }
                model.startReply(.forward)
                await until { model.outgoing[wallpaper]?.files.count == 1 && !model.attaching.contains(wallpaper) }
                precondition(model.outgoing[wallpaper]?.isEmpty == false)
                await pause(1)
                shoot("forward")
                // 添付を読んでいる途中で破棄しても、次の返信には混ざらない。元に戻せば、付け直す。
                model.discard(wallpaper)
                model.startReply(.forward)
                model.discard(wallpaper)
                let undo = model.lastUndo
                model.startReply(.reply)
                await pause(2)
                precondition(model.outgoing[wallpaper]?.files.isEmpty == true)
                model.discard(wallpaper)
                undo?()
                await until { model.outgoing[wallpaper]?.files.count == 1 && !model.attaching.contains(wallpaper) }
                model.discard(wallpaper)
                // メールの日時から予定を作る。
                model.makeEvent(wallpaper)
                await until { model.calendar.form != nil && main?.attachedSheet != nil }
                precondition(Calendar.current.dateComponents([.month, .day], from: model.calendar.form!.start) == DateComponents(month: 1, day: 15))
                await pause(1)
                shoot("make-event", window: main?.attachedSheet)
                model.calendar.form = nil
                await until { main?.attachedSheet == nil }
                model.showMail()
                // 狭い窓では、左の欄が自動でしまわれ、広げると戻る。
                main?.setContentSize(NSSize(width: 720, height: 780))
                await pause(1)
                precondition(!model.sidebar)
                shoot("small")
                main?.setContentSize(NSSize(width: 1280, height: 800))
                await until { model.sidebar }
            }
            if on("write") {
                model.activity = [:]
                await pause(1)
                model.select(wallpaper)
                await until { model.selected?.id == wallpaper }
                _ = model.handOff(wallpaper, id: "TESTTEST")
                // 拡張機能がまだ動いていなければ、自動連携は選べない。動いたら選べる。
                precondition(!model.canFill)
                await pause(1)
                shoot("fill-disabled")
                mark("ready")
                await until { model.outgoing[wallpaper] != nil && model.canFill }
                model.fillsDraft = false
                model.ask(.rewrite, wish: "短く", about: wallpaper)
                precondition(asked.last?.contains("返信欄に入れず") == true, "切っても返信欄に入る：\(asked)")
                await pause(1)
                shoot("fill-off")
                model.fillsDraft = true
                precondition(heard.isEmpty, "切ってあるのに送った")
                // 自動連携：さっきのチャットが出ていなければ新しいチャットで、出ていれば続きで、Enter まで押す。
                let board = NSPasteboard.general
                board.clearContents()
                board.setString("控えておいた文", forType: .string)
                model.ask(.rewrite, wish: "短く", about: wallpaper)
                await until { heard.count == 1 && !model.delivering }
                precondition(heard[0]["chat"] == "new" && heard[0]["text"]?.hasSuffix("直したい点：短く") == true && heard[0]["text"]?.contains("この画面に見せてから入れて") == true, "\(heard)")
                precondition(model.courierAllowed == true && model.activity[wallpaper]?.contains("送りました") == true, "\(model.activity)")
                model.ask(.rewrite, wish: "丁寧に", about: wallpaper)
                await until { heard.count == 2 && !model.delivering }
                precondition(heard[1]["chat"] == "same" && heard[1]["text"]?.hasSuffix("直したい点：丁寧に") == true, "\(heard)")
                precondition(board.string(forType: .string) == "控えておいた文", "コピーしてあった文が消えた")
                // Claude に書きかけがあれば、それには触らず、新しいチャットで頼む。
                tellClaude(["do": "type", "text": "書きかけ"])
                await pause(1)
                model.ask(.rewrite, wish: "やわらかく", about: wallpaper)
                await until { heard.count == 3 && !model.delivering }
                precondition(heard[2]["chat"] == "new" && heard[2]["text"]?.contains("書きかけ") == false, "\(heard)")
                tellClaude(["do": "quit"])
                // 本番と同じ開き方でも、部品が動いて返事をする。
                let alone = await Courier.run("check", alone: true)
                precondition([.sent, .denied].contains(alone), "部品が動かない：\(alone)")
                NSApp.activate(ignoringOtherApps: true)
                main?.makeKeyAndOrderFront(nil)
                await pause(1)
                shoot("draft")
                // 人が 1 行を打ち直したのと同じ操作をする。
                if let view = find(in: main?.contentView) {
                    let range = (view.string as NSString).range(of: "家具の移動は、こちらで済ませておきます。")
                    view.insertText("家具は前日までに、こちらで動かしておきます。", replacementRange: range)
                }
                main?.setContentSize(NSSize(width: 1920, height: 1080))
                await pause(1)
                shoot("display")
                main?.setContentSize(NSSize(width: 900, height: 780))
                await pause(1)
                shoot("narrow")
                mark("edited")
                await until { model.pending[wallpaper] != nil }
                model.pending[wallpaper] = nil
                await until { model.saved[wallpaper] != nil }
                model.send(wallpaper)
                await until { model.sending.isEmpty && model.outgoing[wallpaper] == nil }
                main?.setContentSize(NSSize(width: 1280, height: 800))
                model.composeNew()
                await pause(1)
                shoot("new")
                // 宛先の候補を出し、Enter で選ぶ。
                if let field = addressField("宛先", in: main?.contentView) {
                    main?.makeFirstResponder(field)
                    (field.currentEditor() as? NSTextView)?.insertText("写真", replacementRange: NSRange(location: 0, length: 0))
                    await pause(1)
                    shoot("suggest")
                    (field.currentEditor() as? NSTextView)?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
                }
                await until { model.newKey.flatMap { model.outgoing[$0]?.to } == "写真クラブ <club@example.org>, " }
                // 書きかけを保存し、下書きの一覧から開くと、すぐ続きを書ける。
                let new = model.newKey!
                model.edit(new) { $0.subject = "新年会"; $0.draft = Draft(text: "少し遅れて行きます。\n場所はここです：地図\n") }
                await pause(1)
                // 太字、色、リンク、画像。
                if let view = find(in: main?.contentView), let editor = view.delegate as? DraftEditor.Coordinator {
                    let text = view.string as NSString
                    view.setSelectedRange(text.range(of: "少し遅れて"))
                    editor.toggleBold()
                    editor.apply { $0.color = "#B3261E" }
                    view.setSelectedRange(text.range(of: "地図"))
                    editor.apply { $0.link = "https://example.org/map" }
                    view.setSelectedRange(NSRange(location: text.length, length: 0))
                    editor.add(NSImage(size: NSSize(width: 240, height: 120), flipped: false) { NSColor.systemTeal.setFill(); $0.fill(); return true })
                    view.insertText("\n以上です。", replacementRange: view.selectedRange())
                    // 行を消しても跡が残らないよう、入力部分は欄の下まである。
                    let end = (view.string as NSString).length
                    view.insertText("\n\n消す行", replacementRange: NSRange(location: end, length: 0))
                    await pause(0.5)
                    view.insertText("", replacementRange: NSRange(location: end, length: (view.string as NSString).length - end))
                    await pause(0.5)
                    precondition(view.frame.height >= view.enclosingScrollView!.contentSize.height)
                }
                await pause(1)
                shoot("rich")
                let draft = model.outgoing[new]!.draft
                // 送り主は、押したらすぐ変わる。前のアカウントに下書きを残さない。
                await until { model.saved[new] != nil }
                model.changeSender(new, to: "hana@work.example")
                precondition(model.outgoing[new]?.account == "hana@work.example")
                await until { model.saved[new] != nil }
                await pause(1)
                let left = try? await model.gmail("hana@example.com").list(.system("DRAFT"), query: "", page: nil, known: [:]).threads.filter { $0.subject == "新年会" }
                precondition(left?.isEmpty == true, "前のアカウントに下書きが残った")
                model.changeSender(new, to: "hana@example.com")
                precondition(draft.images.count == 1 && draft.styles.count == 3 && draft.styles[0].bold && draft.styles[0].color != nil, "\(draft.styles)")
                await until { model.saved[new] != nil }
                model.open(.system("DRAFT"))
                await until { model.visibleThreads.count == 1 }
                model.select(model.visibleThreads[0].id)
                await until { model.newKey == new }
                // ファイルを引っぱってきて離すと、本文の上でも、宛先のあたりでも添付になる。
                await until { find(in: main?.contentView) != nil }
                await pause(1)
                if let body = find(in: main?.contentView), let to = addressField("宛先", in: main?.contentView), let window = main {
                    if let screen = NSScreen.screens.first { window.setFrameOrigin(NSPoint(x: screen.frame.minX, y: window.frame.minY)) }
                    let low = window.convertPoint(toScreen: body.convert(NSPoint(x: body.visibleRect.midX, y: body.visibleRect.maxY - 20), to: nil))
                    let row = window.convertPoint(toScreen: to.convert(NSPoint(x: -20, y: to.bounds.midY), to: nil))
                    await dropFile("写真.png", at: low)
                    await until { model.outgoing[new]?.files.map(\.name) == ["写真.png"] }
                    await dropFile("メモ.txt", at: row)
                    await until { model.outgoing[new]?.files.map(\.name) == ["写真.png", "メモ.txt"] }
                    await pause(1)
                    shoot("dropped")
                }
                // 保存し直した下書きも、一覧から捨てられる。書く画面にも残らない。
                await until { model.saved[new] != nil }
                model.move([model.visibleThreads[0].id], to: .trash)
                await until { model.outgoing[new] == nil && model.visibleThreads.isEmpty }
                await pause(2)
                precondition(model.visibleThreads.isEmpty && model.notice == nil, "\(String(describing: model.notice))")
                await pause(1)
                // 残った下書きを 3 つに分け、下書きだけを片づける。受け取ったメールは残る。
                if let api = try? model.gmail("hana@example.com") {
                    func left(_ text: String, thread: String?) async -> String? {
                        var mail = Outgoing(account: "hana@example.com")
                        (mail.to, mail.subject, mail.threadID, mail.draft) = ("yado@example.net", "下書きの試験", thread, Draft(text: text))
                        return try? await api.saveDraft(mail.mime(senderName: "はな", final: false), thread: thread, id: nil)
                    }
                    _ = await left("前に書いた返信", thread: "trip")
                    var sent = Outgoing(account: "hana@example.com")
                    (sent.to, sent.subject, sent.draft) = ("yado@example.net", "下書きの試験", Draft(text: "返信しました"))
                    try? await api.send(sent.mime(senderName: "はな", final: true), thread: "trip")
                    _ = await left("", thread: nil)
                    let writing = await left("まだ途中です", thread: nil)
                    model.open(.system("DRAFT"))
                    model.beginSweep()
                    await until { model.leftDrafts?.count == 3 }
                    precondition(Set(model.leftDrafts!.map(\.kind)) == Set(LeftDraft.Kind.allCases))
                    await pause(1)
                    shoot("sweep", window: main?.attachedSheet)
                    let drop = model.leftDrafts!.filter { $0.kind != .unfinished }.map { (thread: $0.thread, message: $0.message.id) }
                    model.endSweep()
                    model.trashDrafts(drop)
                    await until { !model.loading && model.visibleThreads.count == 1 }
                    await pause(2)
                    precondition(model.visibleThreads.count == 1)
                    if let writing { try? await api.deleteDraft(writing) }
                    await pause(1)
                }
            }
            mark("done")
        }
    }

    /// 更新の通し試験。試験用の名前でキーチェーンに書き、入れ替えた版に引き継ぐ。
    private static func update(_ model: AppModel, _ port: String) {
        // 入れ替わって開き直した新しい版。ここで書き直すと、引き継げたかを確かめられず、読むのとぶつかる。
        guard Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String != "99.0.0" else { return }
        let updater = model.updater
        updater.feed = URL(string: "http://127.0.0.1:\(port)/latest.json")!
        updater.origin = "http://127.0.0.1:\(port)/"
        updater.keychain = KeychainStore(service: "io.github.barista9409.mailer.test")
        let vault = Vault(client: OAuthClient(id: "test-id", secret: "test-secret"))
        updater.vault = { vault }
        Task {
            try? updater.keychain.replace(vault)
            updater.check(quiet: true)
            await until { updater.found != nil }
            shoot("update")
            updater.install()
            await until { updater.problem != nil }
            FileHandle.standardError.write(Data("更新の失敗：\(updater.problem ?? "")\n".utf8))
            exit(4)
        }
    }

    /// ⌘A を押す。
    /// 「すること」での分け方、差出人の決まり、旗（0.6.14）。終わったら、初めの設定に戻す。
    private static func groupsAndFlags(_ model: AppModel, _ wallpaper: ThreadKey) async {
        @MainActor func names(_ g: MailGroup) -> Set<String> { Set(model.sections.first { $0.group == g }?.threads.map(\.threadID) ?? []) }
        precondition(!model.groups.byTask && !model.groups.rulesOn && !model.groups.flagsOn, "初めから入っている設定がある")
        await until { names(.reply) == ["wallpaper", "meeting", "expense"] }
        model.setByTask(true)
        await until { names(.attend) == ["wallpaper", "meeting"] && names(.submit) == ["expense"] && names(.reply).isEmpty && names(.notice) == ["news", "trip"] && names(.broadcast) == ["sale"] }
        await pause(1)
        shoot("tasks")
        // 引きずって直し、元に戻す。
        await drag("task", from: "row:expense", to: "group:返事を書く")
        await until { names(.reply) == ["expense"] && names(.submit).isEmpty }
        precondition(model.groups.rules.isEmpty, "そのメールだけのはずが、差出人を覚えた")
        model.toast?.action()
        await until { names(.submit) == ["expense"] }
        model.setByTask(false)
        await until { names(.reply) == ["wallpaper", "meeting", "expense"] }
        // @ から後ろの決まり。
        model.setRulesOn(true)
        model.setRule("@stationery.example", .check, tell: true)
        await until { names(.broadcast).isEmpty && names(.reply).union(names(.check)).contains("sale") }
        model.lastUndo?()
        await until { names(.broadcast) == ["sale"] && model.groups.rules.isEmpty }
        model.setRulesOn(false)

        // 旗。ラベルはアカウントごとに作られる。
        let (home, trip, old) = (wallpaper.account, ThreadKey(account: wallpaper.account, id: "trip"), ThreadKey(account: wallpaper.account, id: "old"))
        let phone = try! model.gmail(home)
        @MainActor func remote(_ key: ThreadKey) async -> Set<String> { (try? await phone.thread(key.id))?.labels ?? [] }
        @MainActor func flags(_ key: ThreadKey) -> [MailFlag] { model.thread(key).map(model.flags) ?? [] }
        /// Gmail 側の様子がそろうまで待つ。
        @MainActor func settled(_ key: ThreadKey, has: Set<String> = [], lacks: Set<String> = [], line: Int = #line) async {
            for _ in 0..<50 {
                let now = await remote(key)
                if now.isSuperset(of: has), now.isDisjoint(with: lacks) { return }
                await pause(0.2)
            }
            await until({ false }, line: line)
        }
        model.setFlags(true)
        await until { model.accounts.allSatisfy { a in model.flagIDs(a.email).count == 2 && MailFlag.allCases.allSatisfy { f in model.labels[a.email]?.filter { $0.name == f.label }.count == 1 } } }
        let (todo, waiting) = (model.flagIDs(home)[.todo]!, model.flagIDs(home)[.waiting]!)
        let star = model.thread(wallpaper)!.starred
        model.toggleFlag(.todo, [wallpaper])
        model.toggleFlag(.waiting, [wallpaper])
        precondition(flags(wallpaper) == [.todo, .waiting])
        await settled(wallpaper, has: [todo, waiting])
        model.select(wallpaper)
        await until { model.selected?.id == wallpaper }
        await pause(1)
        shoot("flags")
        // 片づけると外れ、元に戻すと戻る。次の同期でも変わらない。
        model.move([wallpaper], to: .archive)
        precondition(flags(wallpaper).isEmpty)
        await settled(wallpaper, lacks: [todo, waiting, "INBOX"])
        model.lastUndo?()
        precondition(flags(wallpaper) == [.todo, .waiting])
        await settled(wallpaper, has: [todo, waiting, "INBOX"])
        model.refresh(quiet: true)
        await pause(2)
        precondition(flags(wallpaper) == [.todo, .waiting] && names(.reply).contains("wallpaper"), "元に戻した旗が、同期で外れた")
        await settled(wallpaper, has: [todo, waiting])
        // スマホで片づけたものは、次の同期で外れる。スマホで付けたものは出る。
        try! await phone.modify("wallpaper", remove: ["INBOX"])
        try! await phone.modify("trip", add: [todo])
        model.refresh(quiet: true)
        await until { flags(wallpaper).isEmpty && flags(trip) == [.todo] }
        await settled(wallpaper, lacks: [todo, waiting])
        try! await phone.modify("wallpaper", add: ["INBOX"])
        // 旗のラベルへ移しても、受信トレイに残る。
        model.toggleFlag(.todo, [trip])
        await settled(trip, lacks: [todo])
        model.move([trip], to: .label(account: home, id: todo, name: MailFlag.todo.label))
        precondition(flags(trip) == [.todo] && model.thread(trip)!.labels.contains("INBOX"))
        await settled(trip, has: [todo, "INBOX"])
        model.toggleFlag(.todo, [trip])
        await settled(trip, lacks: [todo])
        // ラベルの名前を変えても、同じ旗として使う。
        let count = model.labels[home]!.count
        try! await phone.renameLabel(waiting, to: "返事まち")
        await model.reloadLabels(home, changed: [])
        precondition(model.flagIDs(home)[.waiting] == waiting && model.labels[home]!.count == count && model.flagName(.waiting, home) == "返事まち", "名前を変えたら、別の旗になった")
        // 送信済みだけのメールに付けた返事待ちは、同期しても残り、返事が届くと外れる。
        model.open(.system("SENT"))
        await until { !model.loading && model.thread(old) != nil }
        try! await phone.modify("old", add: [waiting])
        model.refresh(quiet: true)
        await until { flags(old) == [.waiting] }
        try! await phone.modify("old", add: ["STARRED"])
        model.refresh(quiet: true)
        await until { model.thread(old)?.starred == true }
        precondition(flags(old) == [.waiting])
        let google = ProcessInfo.processInfo.environment["CLAUDEMAIL_FAKE_GOOGLE"] ?? "0"
        _ = try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(google)/debug/reply")!)
        model.refresh(quiet: true)
        await until { model.thread(old)?.messages.count == 2 && flags(old).isEmpty }
        await settled(old, lacks: [waiting])
        try! await phone.modify("old", remove: ["INBOX", "STARRED"])
        model.setFlags(false)
        model.open(.system("INBOX"))
        await until { !model.loading && model.visibleThreads.contains { $0.id == wallpaper } && !model.visibleThreads.contains { $0.id == old } }
        precondition(model.thread(wallpaper)!.starred == star, "旗でスターが変わった")
    }

    private static func pressAll() {
        guard let window = main, let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0) else { return }
        NSApp.postEvent(key, atStart: false)
    }

    private static func drag(_ name: String, from: String, to: String, down hours: CGFloat = 0, start: CGFloat = 0, scroll: Bool = false, press: CGSize? = nil) async {
        NSApp.activate(ignoringOtherApps: true)
        await until { spots[from] != nil && spots[to] != nil }
        await pause(0.5)
        guard let window = main, let screen = NSScreen.screens.first, let a = spots[from], let b = spots[to], let folder else { return }
        // 試験の Mac は画面が窓より狭いことがある。つかむ所と離す所が、画面に入るように寄せる。
        let (left, right) = (min(a.midX, b.midX), max(a.midX, b.midX))
        let origin = window.frame.minX
        let x0 = min(max(origin, screen.frame.minX + 20 - left), screen.frame.maxX - 20 - right)
        if x0 != origin {
            window.setFrameOrigin(NSPoint(x: x0, y: window.frame.minY))
            await pause(0.5)
        }
        FileHandle.standardError.write(Data("ドラッグ \(name)：画面の幅 \(Int(screen.frame.width))、窓の左端 \(Int(origin)) → \(Int(window.frame.minX))、つかむ所 \(Int(a.midX))\n".utf8))
        let content = window.contentRect(forFrameRect: window.frame)
        let (x, y) = (content.minX, screen.frame.height - content.maxY)
        var line = "\(x + a.midX) \(y + a.midY + start * a.height) \(x + b.midX) \(y + b.midY + hours * a.height)" + (scroll ? " scroll" : "")
        // 行に乗せてから、右下からの距離の所を 1 回押す。
        if let press { line = "\(x + a.midX) \(y + a.midY) \(x + a.maxX - press.width) \(y + a.maxY - press.height) press" }
        try? Data(line.utf8).write(to: folder.appendingPathComponent("drag-\(name)"), options: .atomic)
    }

    /// Finder の代わりの小さな窓から、本物のマウスでファイルを引っぱる。
    private static func dropFile(_ name: String, at end: NSPoint) async {
        guard let window = main, let screen = NSScreen.screens.first, let folder else { return }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try? Data("試験".utf8).write(to: file)
        let frame = NSRect(x: max(window.frame.minX, screen.frame.minX) + 40, y: window.frame.minY + 120, width: 60, height: 60)
        let finder = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        finder.isReleasedWhenClosed = false
        finder.level = .floating
        finder.backgroundColor = .systemOrange
        finder.contentView = FileSource(file)
        finder.orderFrontRegardless()
        await pause(0.5)
        let line = "\(frame.midX) \(screen.frame.height - frame.midY) \(end.x) \(screen.frame.height - end.y)"
        try? Data(line.utf8).write(to: folder.appendingPathComponent(name.hasSuffix("png") ? "drag-file-body" : "drag-file-head"), options: .atomic)
        await pause(3)
        finder.close()
    }

    private final class FileSource: NSView, NSDraggingSource {
        let file: URL
        init(_ file: URL) { self.file = file; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {}
        private var started = false
        override func mouseDragged(with event: NSEvent) {
            guard !started else { return }
            started = true
            let item = NSDraggingItem(pasteboardWriter: file as NSURL)
            item.setDraggingFrame(bounds, contents: NSWorkspace.shared.icon(forFile: file.path))
            beginDraggingSession(with: [item], event: event, source: self)
        }
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    }

    private static func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
    private static func until(_ ready: () -> Bool, line: Int = #line) async {
        for _ in 0..<100 { if ready() { return }; await pause(0.2) }
        FileHandle.standardError.write(Data("時間切れ：SelfTest.swift の \(line) 行目\n".utf8))
        shoot("timeout-\(line)")
        exit(3)
    }
    /// 開いているメールの中で、実際に出ている画像の数。
    private static func untilImages(_ count: Int, line: Int = #line) async {
        @MainActor func web(_ view: NSView?) -> WKWebView? { (view as? WKWebView) ?? view?.subviews.lazy.compactMap(web).first }
        var seen: Any?
        for _ in 0..<75 {
            seen = try? await web(main?.contentView)?.evaluateJavaScript("[...document.images].map(i => i.naturalWidth).join()")
            if let widths = seen as? String, widths.split(separator: ",").filter({ $0 != "0" }).count == count { return }
            await pause(0.2)
        }
        FileHandle.standardError.write(Data("画像が出ない（幅：\(String(describing: seen))）：SelfTest.swift の \(line) 行目\n".utf8))
        shoot("timeout-\(line)")
        exit(3)
    }
    private static func mark(_ name: String) { try? Data().write(to: folder!.appendingPathComponent(name)) }

    private static var main: NSWindow? { NSApp.windows.first { $0.identifier?.rawValue.contains("main") == true } }

    private static var popover: NSWindow? { NSApp.windows.first { $0.isVisible && String(describing: type(of: $0)).contains("Popover") } }

    private static func addressField(_ label: String, in view: NSView?) -> NSTextField? {
        guard let view else { return nil }
        if let hit = view as? NSTextField, hit.accessibilityLabel() == label { return hit }
        for child in view.subviews { if let hit = addressField(label, in: child) { return hit } }
        return nil
    }

    private static func find(in view: NSView?) -> NSTextView? {
        guard let view else { return nil }
        if let hit = view as? NSTextView, !hit.isFieldEditor { return hit }
        for child in view.subviews { if let hit = find(in: child) { return hit } }
        return nil
    }

    private static func shoot(_ name: String, window: NSWindow? = nil) {
        guard let window = window ?? main, let folder else { return }
        let url = folder.appendingPathComponent("\(name).png")
        // 画面そのものを撮る（メール本文の WebView も写る）。許可がなければ、アプリの中で描く。
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        tool.arguments = ["-x", "-o", "-l", "\(window.windowNumber)", url.path]
        try? tool.run()
        tool.waitUntilExit()
        if FileManager.default.fileExists(atPath: url.path) { return }
        guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}

extension View {
    /// 自動テストのときだけ、場所を控える。
    func testSpot(_ name: String) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { if SelfTest.isOn { SelfTest.spots[name] = $0 } }
    }
}
