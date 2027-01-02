import ClaudeMailCore
import SwiftUI

/// フォルダーの未読を、まとめて既読にする。
extension AppModel {
    /// 下書きには未読がない。
    func canReadAll(_ folder: Folder) -> Bool { folder != .system("DRAFT") && clearing == nil && count(folder) > 0 }

    func askReadAll(_ folder: Folder) {
        guard canReadAll(folder) else { return }
        let names = readers(folder).map { label($0) }.joined(separator: "、")
        guard Ask.sure("「\(folder.name)」をすべて既読にしますか？", "未読\(countText(folder))。まだ一覧に出ていない古いメールも既読にします。\n対象：\(names)", button: "すべて既読にする") else { return }
        readAll(folder)
    }

    private func readers(_ folder: Folder) -> [String] {
        if case .label(let account, _, _) = folder { return [account] }
        return shownAccounts.map(\.email)
    }

    func readAll(_ folder: Folder) {
        guard clearing == nil else { return }
        clearing = folder
        let owners = readers(folder)
        Task {
            var done: [(account: String, messages: [String])] = []
            for email in owners {
                do {
                    let api = try gmail(email)
                    var found: [String] = [], page: String?
                    repeat {
                        let part = try await api.unread(folder, page: page)
                        found += part.found.map(\.id)
                        page = part.next
                    } while page != nil
                    for start in stride(from: 0, to: found.count, by: 1000) {
                        let some = Array(found[start..<min(start + 1000, found.count)])
                        try await api.setUnread(some, false)
                        done.append((email, some))
                        setUnread(Set(some), email, false)
                    }
                } catch { fail("既読にできなかったメールがあります", error) }
            }
            clearing = nil
            let total = done.reduce(0) { $0 + $1.messages.count }
            if total > 0 {
                let undo = { [weak self] in
                    guard let self else { return }
                    self.lastUndo = nil
                    self.unread(done)
                }
                lastUndo = undo
                toast = Toast(text: "「\(folder.name)」の \(total) 通を既読にしました", button: "元に戻す", action: undo)
            }
            for email in owners { await reloadLabels(email) }
        }
    }

    private func unread(_ done: [(account: String, messages: [String])]) {
        Task {
            for (email, messages) in done {
                do {
                    try await gmail(email).setUnread(messages, true)
                    setUnread(Set(messages), email, true)
                } catch { fail("元に戻せませんでした", error) }
            }
            for email in Set(done.map(\.account)) { await reloadLabels(email) }
        }
    }
}

/// 一覧の下端に近づいたら、続きを読み込む。
struct LoadsMore: ViewModifier {
    @EnvironmentObject var model: AppModel
    /// 下端の近くにいたまま続けて読んだ回数。たたんだグループにばかり入るときに、際限なく読まないようにする。
    @Binding var rounds: Int
    @State private var near = false
    static let most = 5

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { $0.contentSize.height - $0.visibleRect.maxY < 500 } action: { _, on in
                near = on
                if on { next() } else { rounds = 0 }
            }
            .onChange(of: model.loading) { next() }
            .onChange(of: "\(model.folder)/\(model.searched)/\(model.filter ?? "")") { rounds = 0 }
    }

    private func next() {
        guard near, !model.loading, model.hasMore, !model.moreFailed, rounds < Self.most else { return }
        rounds += 1
        model.loadMore()
    }
}

/// 一覧のいちばん下。読み込み中の印か、自動で読むのをやめたときのボタン。
struct MoreRow: View {
    @EnvironmentObject var model: AppModel
    @Binding var rounds: Int

    var body: some View {
        Group {
            if !model.loading, model.moreFailed || rounds >= LoadsMore.most {
                Button("さらに古いメールを読み込む") { rounds = 0; model.loadMore() }.buttonStyle(ActionStyle(small: true))
            } else { ProgressView().controlSize(.small) }
        }
        .frame(maxWidth: .infinity, minHeight: 48)
    }
}
