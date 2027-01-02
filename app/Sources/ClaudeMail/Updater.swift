import AppKit
import ClaudeMailCore
import CryptoKit

/// 新しい版を GitHub で確かめ、ダウンロードして自分自身と入れ替える。
@MainActor
final class Updater: ObservableObject {
    enum State: Equatable { case idle, checking, latest, working(String) }

    @Published private(set) var found: Release?
    @Published private(set) var state = State.idle
    @Published var asking = false
    @Published var problem: String?

    var feed = Release.feed
    var origin: String?
    var keychain = KeychainStore()
    /// 書きかけを保存する。
    var prepare: () async -> Bool = { true }
    /// 新しい版に渡すログイン情報。読めていなければ nil で、何も渡さない。
    var vault: () -> Vault? = { nil }
    private var timer: Timer?

    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    func start() {
        check(quiet: true)
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check(quiet: true) }
        }
    }

    func check(quiet: Bool) {
        guard state == .idle || state == .latest else { return }
        state = .checking
        Task {
            do {
                var request = URLRequest(url: feed)
                request.cachePolicy = .reloadIgnoringLocalCacheData
                request.timeoutInterval = 20
                let (data, response) = try await sendOverNetwork(request)
                guard response.statusCode == 200 else { throw GoogleError("更新を確かめられませんでした（\(response.statusCode)）。") }
                let release = try Release(json: data, origin: origin)
                found = Release.isNewer(release.version, than: Self.version) ? release : nil
                state = found == nil ? .latest : .idle
                if !quiet { if found != nil { asking = true } else { problem = "いちばん新しい版です（\(Self.version)）。" } }
            } catch {
                state = .idle
                if !quiet { problem = error.localizedDescription }
            }
        }
    }

    func install() {
        guard let release = found, state == .idle else { return }
        state = .working("ダウンロードしています…")
        Task {
            do {
                try await replace(with: release)
                NSApp.terminate(nil)
            } catch {
                state = .idle
                problem = "更新できませんでした。\n\(error.localizedDescription)"
            }
        }
    }

    private func replace(with release: Release) async throws {
        let files = FileManager.default
        let current = Bundle.main.bundleURL
        guard current.pathExtension == "app", !current.path.contains("/AppTranslocation/") else {
            throw GoogleError("ClaudeMail を「アプリケーション」に入れてから、開き直してください。")
        }
        let work = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: current, create: true)
        var keepsOld = false
        defer { if !keepsOld { try? files.removeItem(at: work) } }

        let (downloaded, response) = try await URLSession.shared.download(from: release.download)
        let zip = work.appendingPathComponent("new.zip")
        try files.moveItem(at: downloaded, to: zip)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw GoogleError("ダウンロードできませんでした。") }
        let hash = SHA256.hash(data: try Data(contentsOf: zip)).map { String(format: "%02x", $0) }.joined()
        guard hash == release.sha256 else { throw GoogleError("ダウンロードしたファイルが壊れています。もう一度お試しください。") }

        state = .working("入れ替えています…")
        let folder = work.appendingPathComponent("new")
        try await Self.run("/usr/bin/ditto", ["-x", "-k", zip.path, folder.path])
        let new = folder.appendingPathComponent("ClaudeMail.app")
        try await Self.run("/usr/bin/codesign", ["--verify", "--strict", "--deep", new.path])
        let info = NSDictionary(contentsOf: new.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              info?["CFBundleShortVersionString"] as? String == release.version
        else { throw GoogleError("ダウンロードした中身が、知らせのあった版と違います。") }

        guard await prepare() else { throw GoogleError("更新をやめました。書きかけを保存してから、もう一度試してください。") }
        let old = work.appendingPathComponent("old.app")
        do {
            try files.moveItem(at: current, to: old)
        } catch {
            throw GoogleError("今の版を入れ替える許可がありません。「システム設定」→「プライバシーとセキュリティ」→「アプリの管理」で ClaudeMail を許可してください。")
        }
        do {
            try files.moveItem(at: new, to: current)
        } catch {
            // 元に戻せなければ、古い版を消さずに残し、場所を知らせる。
            do { try files.moveItem(at: old, to: current) } catch {
                keepsOld = true
                NSWorkspace.shared.activateFileViewerSelecting([old])
                throw GoogleError("入れ替えに失敗しました。Finder に出した「old.app」の名前を「ClaudeMail」に変えて、「アプリケーション」に入れてください。")
            }
            throw error
        }
        // キーチェーンの項目は、書いた版しか黙って読めない。新しい版に書き直させ、確認が出ないようにする。
        // 書き直しに失敗したら、消えたままにならないよう、この版で書き戻す。次に開いたときに確認が 1 回出る。
        let program = current.appendingPathComponent("Contents/MacOS/ClaudeMail").path
        if let vault = vault(), let data = try? JSONEncoder().encode(vault) {
            do { try await Self.run(program, [LoginHandover.flag, keychain.service], input: data) } catch { try? keychain.save(vault) }
        }
        let opener = Process()
        opener.executableURL = URL(fileURLWithPath: "/bin/sh")
        opener.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$2\"", "sh", "\(ProcessInfo.processInfo.processIdentifier)", current.path]
        try opener.run()
    }

    /// 終わるまで最大 60 秒待つ。
    nonisolated private static func run(_ tool: String, _ arguments: [String], input: Data? = nil) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            DispatchQueue.global().async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: tool)
                process.arguments = arguments
                let pipe = Pipe()
                if input != nil { process.standardInput = pipe }
                do {
                    try process.run()
                    if let input {
                        try? pipe.fileHandleForWriting.write(contentsOf: input)
                        try? pipe.fileHandleForWriting.close()
                    }
                    let limit = DispatchWorkItem { process.terminate() }
                    DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: limit)
                    process.waitUntilExit()
                    limit.cancel()
                    guard process.terminationStatus == 0 else { throw GoogleError("\((tool as NSString).lastPathComponent) が失敗しました（\(process.terminationStatus)）。") }
                    done.resume()
                } catch { done.resume(throwing: error) }
            }
        }
    }
}

/// 更新のときに、前の版から標準入力でログイン情報を受け取り、この版の名義でキーチェーンに書く。画面は出さない。
enum LoginHandover {
    static let flag = "--take-over-login"

    static func runIfAsked() {
        let arguments = CommandLine.arguments
        // 自動テスト用：この版が読めるかだけを返す。中身は出さない。
        if arguments.count == 3, arguments[1] == "--check-login" {
            exit((try? KeychainStore(service: arguments[2]).load())?.client == nil ? 1 : 0)
        }
        guard arguments.count == 3, arguments[1] == flag else { return }
        do {
            let vault = try JSONDecoder().decode(Vault.self, from: FileHandle.standardInput.readDataToEndOfFile())
            try KeychainStore(service: arguments[2]).replace(vault)
            exit(0)
        } catch { exit(1) }
    }
}
