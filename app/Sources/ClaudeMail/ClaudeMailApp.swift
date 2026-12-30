import ClaudeMailCore
import SwiftUI

@main
enum Main {
    static func main() {
        LoginHandover.runIfAsked()
        ClaudeMailApp.main()
    }
}

struct ClaudeMailApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("ClaudeMail", id: "main") {
            RootView().environmentObject(delegate.model).frame(minWidth: 700, minHeight: 600)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1360, height: 860)
        .commands {
            CommandGroup(after: .appInfo) { Button("更新を確かめる…") { delegate.model.updater.check(quiet: false) } }
            CommandGroup(replacing: .newItem) {
                Button("メールを書く") { delegate.model.composeNew() }.keyboardShortcut("n")
                Button("新しいメールを確かめる") { delegate.model.refresh(quiet: false, thorough: true) }.keyboardShortcut("r")
            }
            CommandGroup(replacing: .printItem) { Button("印刷…") { delegate.model.printCurrent() }.keyboardShortcut("p") }
            CommandGroup(before: .toolbar) {
                Button("メール") { delegate.model.showMail() }.keyboardShortcut("1")
                Button("カレンダー") { delegate.model.showCalendar() }.keyboardShortcut("2")
                Button("カレンダーを新しいウインドウで開く") { delegate.model.openCalendarWindow() }.keyboardShortcut("2", modifiers: [.command, .shift])
                Button("左の欄を隠す・出す") { delegate.model.sidebar.toggle() }.keyboardShortcut("s", modifiers: [.command, .control])
                Button("メールを検索") { delegate.model.focusSearch() }.keyboardShortcut("f")
            }
            CommandGroup(replacing: .help) { Button("キー操作の一覧") { delegate.model.notice = Keys.help } }
            CommandMenu("Claude") {
                Button("Claude に頼む") { delegate.model.focusClaude() }.keyboardShortcut("j")
                Divider()
                Button(ClaudeRequest.reply.title) { delegate.model.ask(.reply) }.keyboardShortcut("r", modifiers: [.command, .shift])
                ForEach(ClaudeRequest.buttons.filter { $0 != .reply }, id: \.self) { r in Button(r.title) { delegate.model.ask(r) } }
            }
        }
        WindowGroup("メール", id: "mail", for: ThreadKey.self) { $key in
            if let key { MailWindow(key: key).environmentObject(delegate.model) }
        }
        .defaultSize(width: 900, height: 760)
        .restorationBehavior(.disabled)
        Window("カレンダー", id: "calendar") { CalendarWindow().environmentObject(delegate.model) }
            .defaultSize(width: 1100, height: 780)
            .restorationBehavior(.disabled)
            .defaultLaunchBehavior(.suppressed)
        Settings { SettingsView().environmentObject(delegate.model) }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        SelfTest.prepare(model)
        model.start()
        Keys.watch(model)
        if !SelfTest.isOn { model.updater.start() }
        SelfTest.run(model)
    }
    func applicationWillTerminate(_ notification: Notification) { model.stop() }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.hasUnfinished else { return .terminateNow }
        Task {
            let done = await withTaskGroup(of: Bool.self) { group in
                group.addTask { await self.model.finish() }
                group.addTask { try? await Task.sleep(for: .seconds(15)); return false }
                let first = await group.next() ?? false
                group.cancelAll()
                return first
            }
            sender.reply(toApplicationShouldTerminate: done || SelfTest.isOn || AppModel.leaveAnyway())
        }
        return .terminateLater
    }
    /// 新着を知らせるときは、窓を閉じても動かしておく。Dock の絵を押すと、また開く。
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !model.notifies }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { model.showMain() }
        return hasVisibleWindows
    }
}
