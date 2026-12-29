import AppKit
import ClaudeMailCore
import SwiftUI

/// 自動テスト用。環境変数があるときだけ、手元の偽 Google につなぎ、決まった操作をして画面を画像に残す。
/// 本物の Google と Keychain には触らない。
@MainActor
enum SelfTest {
    private static var folder: URL? { ProcessInfo.processInfo.environment["CLAUDEMAIL_SELFTEST"].map { URL(fileURLWithPath: $0) } }

    static var isOn: Bool { folder != nil }

    static func prepare(_ model: AppModel) {
        guard folder != nil else { return }
        let port = ProcessInfo.processInfo.environment["CLAUDEMAIL_FAKE_GOOGLE"] ?? "0"
        model.useTestServer(URL(string: "http://127.0.0.1:\(port)")!)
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
            await until { model.visibleThreads.count >= 5 }
            model.select(news)
            await pause(3)
            shoot("html")
            model.select(wallpaper)
            await until { model.selected?.id == wallpaper && model.selected?.unread == false }
            await pause(1)
            shoot("read")

            model.screen = .calendar
            await until { !model.calendar.events.isEmpty && !model.calendar.loading }
            await pause(1)
            shoot("week")
            model.calendar.mode = .month
            await pause(2)
            shoot("month")
            if let e = model.calendar.events.first(where: { $0.title == "ピアノ" }) { model.calendar.edit(e) }
            await pause(1)
            shoot("event", window: main?.attachedSheet)
            // 予定を作って保存する。
            var form = CalendarModel.Form(start: Date(), end: Date().addingTimeInterval(3600), calendar: "hana@example.com/hana@example.com")
            form.title = "試験の予定"
            model.calendar.save(form)
            await until { model.calendar.events.contains { $0.title == "試験の予定" } }
            model.screen = .mail

            for (name, view) in [("accounts", AnyView(SettingsView()))] {
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = NSHostingView(rootView: view.environmentObject(model))
                window.orderFront(nil)
                await pause(1)
                shoot(name, window: window)
                window.close()
            }

            _ = model.handOff(wallpaper, id: "TESTTEST")
            mark("ready")
            await until { model.outgoing[wallpaper] != nil }
            await pause(1)
            shoot("draft")
            // 人が 1 行を打ち直したのと同じ操作をする。
            if let view = find(in: main?.contentView) {
                let range = (view.string as NSString).range(of: "家具の移動は、こちらで済ませておきます。")
                view.insertText("家具は前日までに、こちらで動かしておきます。", replacementRange: range)
            }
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
            mark("done")
        }
    }

    /// 更新の通し試験。試験用の名前でキーチェーンに書き、入れ替えた版に引き継ぐ。
    private static func update(_ model: AppModel, _ port: String) {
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

    private static func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
    private static func until(_ ready: () -> Bool, line: Int = #line) async {
        for _ in 0..<100 { if ready() { return }; await pause(0.2) }
        FileHandle.standardError.write(Data("時間切れ：SelfTest.swift の \(line) 行目\n".utf8))
        shoot("timeout-\(line)")
        exit(3)
    }
    private static func mark(_ name: String) { try? Data().write(to: folder!.appendingPathComponent(name)) }

    private static var main: NSWindow? { NSApp.windows.first { $0.identifier?.rawValue.contains("main") == true } }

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
