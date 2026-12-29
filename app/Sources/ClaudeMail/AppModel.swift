import AppKit
import ClaudeMailCore

@MainActor
final class AppModel: ObservableObject {
    struct Notice: Identifiable {
        let id = UUID()
        var title: String
        var detail: String
    }

    let threads = SampleMail.threads
    @Published var selectedID: String? = SampleMail.threads.first?.id
    @Published var query = ""
    @Published var account: String?
    @Published var drafts: [String: Draft] = [:]
    @Published var composing: Set<String> = []
    @Published var pending: [String: String] = [:]
    @Published var activity: [String: String] = [:]
    @Published var notice: Notice?
    @Published var knowledgeFile: URL { didSet { UserDefaults.standard.set(knowledgeFile.path, forKey: "knowledgeFile") } }
    @Published var alwaysInline: Bool { didSet { UserDefaults.standard.set(alwaysInline, forKey: "alwaysInline") } }

    private(set) var handoffs = Handoffs()
    private var server: BridgeServer?

    static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("ClaudeMail", isDirectory: true)

    init() {
        let saved = UserDefaults.standard.string(forKey: "knowledgeFile")
        knowledgeFile = saved.map { URL(fileURLWithPath: $0) } ?? Self.folder.appendingPathComponent("mail-knowledge.md")
        alwaysInline = UserDefaults.standard.bool(forKey: "alwaysInline")
    }

    func start() {
        do {
            server = try BridgeServer(directory: Self.folder) { [weak self] data, token in
                DispatchQueue.main.sync {
                    MainActor.assumeIsolated {
                        guard let self else { return Data() }
                        return BridgeRouter.reply(to: data, token: token, backend: Backend(model: self))
                    }
                }
            }
            if !FileManager.default.fileExists(atPath: knowledgeFile.path), knowledgeFile.path.hasPrefix(Self.folder.path) {
                try Data(Self.knowledgeTemplate.utf8).write(to: knowledgeFile)
            }
        } catch {
            notice = Notice(title: "Claude とつなぐ準備ができませんでした",
                            detail: (error as? BridgeError)?.message ?? error.localizedDescription)
        }
    }

    func stop() { server?.stop() }

    // MARK: 一覧

    var visibleThreads: [MailThread] {
        threads.filter { (account == nil || $0.account == account) && (query.isEmpty || $0.matches(query)) }
    }
    var selected: MailThread? { threads.first { $0.id == selectedID } }
    func unreadCount(_ account: String? = nil) -> Int {
        threads.filter { $0.unread && (account == nil || $0.account == account) }.count
    }

    // MARK: 返信欄

    func draft(_ id: String) -> Draft { drafts[id] ?? Draft() }

    func startReply() {
        if let selectedID { composing.insert(selectedID) }
    }

    func acceptPending(_ id: String) {
        guard let body = pending.removeValue(forKey: id) else { return }
        insert(body, into: id)
    }

    fileprivate func insert(_ body: String, into id: String) {
        var draft = draft(id)
        draft.insertFromClaude(body)
        drafts[id] = draft
        composing.insert(id)
        activity[id] = "Claude が下書きを入れました"
    }

    // MARK: Claude

    static var claudeApp: URL? { NSWorkspace.shared.urlForApplication(toOpen: URL(string: "claude://claude.ai/new")!) }

    /// 拡張機能が最後に動いた日時。
    static var extensionSeen: Date? {
        let file = folder.appendingPathComponent("extension-seen").path
        return (try? FileManager.default.attributesOfItem(atPath: file))?[.modificationDate] as? Date
    }

    func handOff(_ threadID: String, id: String? = nil) -> String {
        handoffs.issue(threadID: threadID, id: id)
    }

    func ask(_ request: ClaudeRequest) {
        guard let thread = selected else { return }
        guard Self.claudeApp != nil else {
            notice = Notice(title: "Claude Desktop が見つかりません",
                            detail: "claude.com/download から Mac 版を入れて、ログインしてください。")
            return
        }
        let prompt: String
        if alwaysInline || Self.extensionSeen == nil {
            let inline = request.inlinePrompt(thread: thread, draft: draft(thread.id).text)
            prompt = inline.text
            activity[thread.id] = inline.truncated
                ? "長いため、古い部分を省いて Claude に渡しました" : "本文を入れて Claude を開きました（拡張機能は使っていません）"
        } else {
            prompt = request.prompt(handoffID: handOff(thread.id))
            activity[thread.id] = "Claude を開きました。Enter を押すと始まります"
        }
        NSWorkspace.shared.open(ClaudeRequest.link(prompt: prompt))
    }

    func installExtension() {
        guard let file = Bundle.main.url(forResource: "ClaudeMail", withExtension: "mcpb"), let app = Self.claudeApp else {
            notice = Notice(title: "拡張機能を入れられません", detail: "Claude Desktop が入っているか確認してください。")
            return
        }
        NSWorkspace.shared.open([file], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    fileprivate func knowledge() -> String {
        (try? String(contentsOf: knowledgeFile, encoding: .utf8)) ?? ""
    }

    private static let knowledgeTemplate = """
    # メールの書き方のメモ
    （ここに書いたことを、Claude が返信の下書きに使います。自由に書き換えてください）

    - 結論を先に書く
    - 短く、丁寧に
    """
}

private struct Backend: BridgeBackend {
    let model: AppModel

    func readMail(handoffID: String) throws -> ReadMailResult {
        try MainActor.assumeIsolated {
            let thread = try find(handoffID)
            model.activity[thread.id] = "Claude がこのメールを読みました"
            return ReadMailResult(thread: thread, knowledge: model.knowledge(), draft: model.draft(thread.id).text)
        }
    }

    func writeReplyDraft(handoffID: String, body: String) throws -> WriteStatus {
        try MainActor.assumeIsolated {
            let id = try find(handoffID).id
            if model.draft(id).hasHumanText {
                model.pending[id] = body
                model.composing.insert(id)
                return .waiting
            }
            model.insert(body, into: id)
            return .inserted
        }
    }

    @MainActor private func find(_ handoffID: String) throws -> MailThread {
        guard let id = model.handoffs.threadID(for: handoffID), let thread = model.threads.first(where: { $0.id == id })
        else { throw BridgeError.unknownHandoff }
        return thread
    }
}
