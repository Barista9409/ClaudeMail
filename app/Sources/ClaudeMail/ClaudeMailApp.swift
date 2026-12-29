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
            RootView().environmentObject(delegate.model).frame(minWidth: 860, minHeight: 640)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(after: .appInfo) { Button("更新を確かめる…") { delegate.model.updater.check(quiet: false) } }
            CommandGroup(replacing: .newItem) {
                Button("メールを書く") { delegate.model.composeNew() }.keyboardShortcut("n")
                Button("新しいメールを確かめる") { delegate.model.refresh(quiet: false) }.keyboardShortcut("r")
            }
            CommandGroup(before: .toolbar) {
                Button("メール") { delegate.model.screen = .mail }.keyboardShortcut("1")
                Button("カレンダー") { delegate.model.screen = .calendar }.keyboardShortcut("2")
            }
            CommandMenu("Claude") {
                Button("Claude に聞く／書き直しを頼む") {
                    let model = delegate.model
                    model.ask(model.selectedID.map(model.composing.contains) == true ? .rewrite : .summary)
                }
                .keyboardShortcut("j")
                Button("返信を下書き") { delegate.model.ask(.reply) }.keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }
        Settings { SettingsView().environmentObject(delegate.model) }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        SelfTest.prepare(model)
        model.start()
        if !SelfTest.isOn { model.updater.start() }
        SelfTest.run(model)
    }
    func applicationWillTerminate(_ notification: Notification) { model.stop() }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.hasUnfinished else { return .terminateNow }
        Task {
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await self.model.finish() }
                group.addTask { try? await Task.sleep(for: .seconds(15)) }
                await group.next()
                group.cancelAll()
            }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
