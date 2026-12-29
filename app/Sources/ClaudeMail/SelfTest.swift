import AppKit
import SwiftUI

/// 自動テスト用。環境変数があるときだけ、決まった番号でメールを渡し、画面を画像に残す。
@MainActor
enum SelfTest {
    static func startIfAsked(_ model: AppModel) {
        guard let folder = ProcessInfo.processInfo.environment["CLAUDEMAIL_SELFTEST"] else { return }
        let dir = URL(fileURLWithPath: folder)
        _ = model.handOff("wallpaper", id: "TESTTEST")
        Task {
            try? await Task.sleep(for: .seconds(2))
            main?.setContentSize(NSSize(width: 1280, height: 800))
            try? await Task.sleep(for: .seconds(1))
            save(main, to: dir.appendingPathComponent("read.png"))
            let settings = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
            settings.isReleasedWhenClosed = false
            settings.contentView = NSHostingView(rootView: SettingsView().environmentObject(model))
            settings.orderFront(nil)
            try? await Task.sleep(for: .seconds(1))
            save(settings, to: dir.appendingPathComponent("settings.png"))
            settings.close()
            while model.draft("wallpaper").text.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }
            try? await Task.sleep(for: .seconds(1))
            save(main, to: dir.appendingPathComponent("draft.png"))
            // 人が 3 行目を打ち直したのと同じ操作をする。
            if let view = find(NSTextView.self, in: main?.contentView) {
                let range = (view.string as NSString).range(of: "家具の移動は、こちらで済ませておきます。")
                view.insertText("家具は前日までに、こちらで動かしておきます。", replacementRange: range)
            }
            main?.setContentSize(NSSize(width: 900, height: 780))
            try? await Task.sleep(for: .seconds(1))
            save(main, to: dir.appendingPathComponent("edited-narrow.png"))
        }
    }

    private static var main: NSWindow? { NSApp.windows.first { $0.identifier?.rawValue.contains("main") == true } }

    private static func find<T: NSView>(_ type: T.Type, in view: NSView?) -> T? {
        guard let view else { return nil }
        if let hit = view as? T, (hit as? NSTextView)?.isFieldEditor != true { return hit }
        for child in view.subviews { if let hit = find(type, in: child) { return hit } }
        return nil
    }

    private static func save(_ window: NSWindow?, to url: URL) {
        guard let view = window?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
