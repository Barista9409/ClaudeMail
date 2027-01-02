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
                toast = Toast(text: "「\(folder.name)」の \(total) 通を既読にしました", button: "元に戻す") { [weak self] in self?.unread(done) }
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

/// 一覧のいちばん下。見えたら続きを読み込む。
struct MoreRow: View {
    @EnvironmentObject var model: AppModel
    @State private var visible = false
    /// 下まで見えたまま続けて読んだ回数。たたんだグループにばかり入るときに、際限なく読まないようにする。
    @State private var rounds = 0
    private static let most = 5

    var body: some View {
        Group {
            if !model.loading, model.moreFailed || rounds >= Self.most {
                Button("さらに古いメールを読み込む") { rounds = 0; model.loadMore() }.buttonStyle(ActionStyle(small: true))
            } else { ProgressView().controlSize(.small) }
        }
        .frame(maxWidth: .infinity, minHeight: 48)
        .onScrollVisibilityChange(threshold: 0.01) { on in
            visible = on
            if on { next() } else { rounds = 0 }
        }
        .onDisappear { visible = false; rounds = 0 }
        .onChange(of: model.loading) { next() }
    }

    private func next() {
        guard visible, !model.loading, model.hasMore, !model.moreFailed, rounds < Self.most else { return }
        rounds += 1
        model.loadMore()
    }
}
