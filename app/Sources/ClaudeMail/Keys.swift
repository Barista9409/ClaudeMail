import AppKit
import WebKit

/// 文字を打っていないときに効く、1 文字のキー操作。Gmail と同じにしてある。
@MainActor
enum Keys {
    static let help = AppModel.Notice(title: "キー操作の一覧", detail: """
    ↑ ↓（K J）　前・次のメール
    E　アーカイブ
    delete（#）　ゴミ箱に入れる
    S　スターを付ける・外す
    R　返信　　A　全員に返信　　F　転送
    Shift+U　未読にする　　!　迷惑メールにする
    Esc　本文の欄から抜ける・検索をやめる
    C　メールを書く　　/　検索
    ⌘Z　送信の取り消し・移動を元に戻す
    ⌘J　Claude に頼む
    ⌘⇧R　Claude に返信案を頼む
    ⌘↩　送信　　⌘B　太字　　⌘K　リンク
    ⌘P　印刷　　⌃⌘S　左の欄を隠す・出す
    ⌘A　一覧のメールをすべて選ぶ（本文を押した後は、本文の文字）
    Shift や ⌘ を押しながらクリック　まとめて選ぶ
    ダブルクリック　新しいウインドウで開く
    カレンダー　D・W・M　日・週・月　　T　今日　　J K　次・前　　C　予定を追加
    ⌘⇧2　カレンダーを新しいウインドウで開く
    """)

    static func watch(_ model: AppModel) {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { handle(event, model) } ? nil : event
        }
    }

    private static func handle(_ event: NSEvent, _ model: AppModel) -> Bool {
        if let window = event.window, window.isKeyWindow, window.attachedSheet == nil, !(window.firstResponder is NSText),
           window === model.calendarWindow || (window.identifier?.rawValue.contains("main") == true && model.screen == .calendar && !model.accounts.isEmpty) {
            return calendar(event, model.calendar)
        }
        let alone = model.frontMail
        guard let window = event.window, window.isKeyWindow, window.attachedSheet == nil,
              alone != nil || window.identifier?.rawValue.contains("main") == true && model.screen == .mail, !(window.firstResponder is NSText) else { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .control])
        let letter = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if flags == .command, letter == "z", !event.modifierFlags.contains(.shift), let out = model.outbox, out.button != nil { out.action(); return true }
        if flags == .command, letter == "z", !event.modifierFlags.contains(.shift), let undo = model.lastUndo { undo(); model.toast = nil; return true }
        if flags == .command, letter == "a", !event.modifierFlags.contains(.shift), alone == nil, !inBody(window) { model.pickAll(); return true }
        guard flags.isEmpty else { return false }
        let targets = alone.map { [$0] } ?? model.targets
        // 書いている途中は、打ち間違いで片づけない。
        let writing = targets.contains { model.composing.contains($0) && model.outgoing[$0] != nil } || alone == nil && model.newKey != nil
        if writing, [51, 117].contains(event.keyCode) || ["#", "e", "!"].contains(letter) { return true }
        switch (event.keyCode, letter) {
        case (53, _) where alone == nil && !model.searched.isEmpty: model.query = ""; model.search()
        case (_, "u") where event.modifierFlags.contains(.shift): if !targets.isEmpty { model.change(targets, add: ["UNREAD"]) }
        case (_, "!"): model.move(targets, to: .spam)
        case (126, _) where alone == nil, (_, "k") where alone == nil: model.step(-1)
        case (125, _) where alone == nil, (_, "j") where alone == nil: model.step(1)
        case (51, _), (117, _), (_, "#"): model.move(targets, to: .trash)
        case (_, "e"): model.move(targets, to: .archive)
        case (_, "s"): if !targets.isEmpty { model.toggleStar(targets) }
        case (_, "r"): model.startReply()
        case (_, "a"): model.startReply(.replyAll)
        case (_, "f"): model.startReply(.forward)
        case (_, "c"): model.composeNew()
        case (_, "/"): model.focusSearch()
        default: return false
        }
        return true
    }

    /// メールの本文を押した後か。
    private static func inBody(_ window: NSWindow) -> Bool {
        var view = window.firstResponder as? NSView
        while let v = view { if v is WKWebView { return true }; view = v.superview }
        return false
    }

    private static func calendar(_ event: NSEvent, _ calendar: CalendarModel) -> Bool {
        guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "d": calendar.mode = .day
        case "w": calendar.mode = .week
        case "m": calendar.mode = .month
        case "t": calendar.day = Date()
        case "j", "n": calendar.move(1)
        case "k", "p": calendar.move(-1)
        case "c": calendar.new()
        default: return false
        }
        return true
    }
}
