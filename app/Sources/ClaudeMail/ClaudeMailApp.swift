import SwiftUI

@main
struct ClaudeMailApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("ClaudeMail", id: "main") {
            RootView().environmentObject(delegate.model).frame(minWidth: 800, minHeight: 640)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 800)
        .commands {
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
        model.start()
        SelfTest.startIfAsked(model)
    }
    func applicationWillTerminate(_ notification: Notification) { model.stop() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
