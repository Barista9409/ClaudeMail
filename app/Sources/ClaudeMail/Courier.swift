import AppKit
import ClaudeMailCore

/// Claude Desktop で Enter を押す部品（ClaudeMailHelper）とのやり取り。
/// 部品は 1 度だけ写しておき、番号が上がるまで入れ替えない。中身が変わると、macOS の許可が無効になるため。
@MainActor
enum Courier {
    enum Outcome: String { case sent, denied, elsewhere, busy, failed, unsure }
    private static let name = "ClaudeMail Helper.app"
    private static var bundled: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/\(name)") }

    private static func number(_ app: URL) -> Int {
        Int(NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleVersion"] as? String ?? "") ?? 0
    }

    static func installed() throws -> URL {
        let place = AppModel.folderURL.appendingPathComponent(name)
        guard number(place) < number(bundled) else { return place }
        let files = FileManager.default
        try files.createDirectory(at: AppModel.folderURL, withIntermediateDirectories: true)
        if files.fileExists(atPath: place.path) { try files.removeItem(at: place) }
        try files.copyItem(at: bundled, to: place)
        // ダウンロードの印が付いたままだと、macOS が起動を止める。ClaudeMail を開くときに、もう許可されている。
        for item in [place] + (files.enumerator(at: place, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []) {
            removexattr(item.path, "com.apple.quarantine", XATTR_NOFOLLOW)
        }
        return place
    }

    /// `alone` なら、部品を 1 つのアプリとして開く。許可が ClaudeMail ではなく部品に付く。
    static func run(_ mode: String, token: String = "", prompt: String = "", alone: Bool? = nil) async -> Outcome {
        let file = AppModel.folderURL.appendingPathComponent("ask-\(UUID().uuidString).json"), result = URL(fileURLWithPath: file.path + ".result")
        defer { for f in [file, result] { try? FileManager.default.removeItem(at: f) } }
        do {
            let app = try installed()
            let body = try JSONSerialization.data(withJSONObject: ["mode": mode, "token": token, "prompt": prompt])
            guard FileManager.default.createFile(atPath: file.path, contents: body, attributes: [.posixPermissions: 0o600]) else { return .failed }
            if alone ?? !SelfTest.isOn {
                let how = NSWorkspace.OpenConfiguration()
                (how.arguments, how.activates, how.createsNewApplicationInstance, how.addsToRecentItems) = ([file.path], false, true, false)
                _ = try await NSWorkspace.shared.openApplication(at: app, configuration: how)
            } else {
                let process = Process()
                // 試験では、身代わりの Claude に送るように組み立てた部品を使う。
                process.executableURL = ProcessInfo.processInfo.environment["CLAUDEMAIL_TEST_HELPER"].map { URL(fileURLWithPath: $0) } ?? app.appendingPathComponent("Contents/MacOS/ClaudeMailHelper")
                process.arguments = [file.path]
                try process.run()
            }
        } catch { return note(mode, .failed, error.localizedDescription) }
        for _ in 0..<200 {
            try? await Task.sleep(for: .milliseconds(200))
            guard let data = try? Data(contentsOf: result), let reply = try? JSONDecoder().decode([String: String].self, from: data) else { continue }
            return note(mode, Outcome(rawValue: reply["outcome"] ?? "") ?? .failed, reply["why"] ?? "")
        }
        return note(mode, .unsure, "返事がない")
    }

    /// うまくいかないときに調べるための記録。メールや指示の中身は書かない。
    private static func note(_ mode: String, _ outcome: Outcome, _ why: String) -> Outcome {
        let log = AppModel.folderURL.appendingPathComponent("helper.log")
        let old = (try? String(contentsOf: log, encoding: .utf8))?.split(separator: "\n").suffix(99).joined(separator: "\n") ?? ""
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(mode) \(outcome.rawValue) \(why)"
        try? (old + (old.isEmpty ? "" : "\n") + line + "\n").write(to: log, atomically: true, encoding: .utf8)
        return outcome
    }
}

extension AppModel {
    /// 下書きを返信欄に入れてもらい、Enter も代わりに押す。
    var linked: Bool { canFill && fillsDraft }

    func setLinked(_ on: Bool) {
        fillsDraft = on
        if on { allowCourier() }
    }
    /// 許可がなければ、macOS の画面で尋ねる。
    func allowCourier() {
        Task {
            if await Courier.run("check") == .sent { courierAllowed = true; return }
            courierAllowed = await Courier.run("permit") == .sent
        }
    }
    /// 設定を開いたときや、許可を出して戻ってきたときに、表示を今の状態に合わせる。
    func recheckCourier(always: Bool = false) {
        guard linked, courierAllowed == false || always && courierAllowed == nil else { return }
        Task { if await Courier.run("check") == .sent { courierAllowed = true } }
    }

    /// 指示を渡して、送るところまでやる。できなければ、Enter を押してもらう。
    func deliver(_ prompt: String, token: String, for key: ThreadKey, sameChat: Bool) {
        guard !delivering else { activity[key] = "前の頼みを渡しています。少し待ってから、もう一度頼んでください"; return }
        delivering = true
        let waiting = "Claude に渡しています…"
        activity[key] = waiting
        Task {
            defer { delivering = false }
            var outcome = Courier.Outcome.elsewhere
            // 許可がまだなら、貼り付けはできない。初めから新しいチャットで開く。
            if sameChat, courierAllowed != false {
                openClaude(nil)
                outcome = await Courier.run("paste", token: token, prompt: prompt)
            }
            // そのチャットが出ていない、入力欄に別の文がある、など。何も送っていないので、新しいチャットで頼む。
            if [.elsewhere, .busy, .failed, .denied].contains(outcome) {
                openClaude(prompt)
                outcome = await Courier.run("submit", token: token)
            }
            courierAllowed = outcome != .denied
            // 先に Claude が読み始めていれば、その表示を残す。
            guard activity[key] == waiting else { return }
            activity[key] = switch outcome {
            case .sent: "Claude に送りました。下書きを待っています"
            case .unsure: "Claude の画面を見て、送られていなければ Enter を押してください"
            default: "Claude で Enter を押してください"
            }
        }
    }

    /// `prompt` があれば、それを入れた新しいチャットを開く。なければ、Claude を前に出すだけ。
    func openClaude(_ prompt: String?) {
        if SelfTest.isOn { return SelfTest.openClaude(prompt) }
        if let prompt { NSWorkspace.shared.open(ClaudeRequest.link(prompt: prompt)) }
        else if let app = Self.claudeApp { NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration()) }
    }
}
