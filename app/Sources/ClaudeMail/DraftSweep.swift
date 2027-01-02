import ClaudeMailCore
import SwiftUI

/// たまった下書きを 3 つに分けて見せ、選んだものをゴミ箱へ移す。
struct DraftSweep: View {
    @EnvironmentObject var model: AppModel
    @State private var chosen: Set<String> = []

    private static func title(_ k: LeftDraft.Kind) -> String {
        switch k { case .answered: "返信が終わっている"; case .blank: "本文がない"; case .unfinished: "書きかけ" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("下書きを片づける").font(.system(size: 20, weight: .bold))
                Text("選んだ下書きだけを、ゴミ箱へ移します。受け取ったメールは動かしません。").font(.system(size: 13)).foregroundStyle(Theme.sub)
            }
            .padding(24)
            Rectangle().fill(Theme.line).frame(height: 1)
            if let left = model.leftDrafts {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if left.isEmpty { Text("下書きはありません").font(.system(size: 13)).foregroundStyle(Theme.sub).padding(24) }
                        ForEach(LeftDraft.Kind.allCases, id: \.self) { kind in
                            let mine = left.filter { $0.kind == kind }
                            if !mine.isEmpty { group(kind, mine) }
                        }
                    }
                }
            } else {
                HStack(spacing: 10) { ProgressView().controlSize(.small); Text(model.sweepNote).font(.system(size: 13)) }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Rectangle().fill(Theme.line).frame(height: 1)
            HStack(spacing: 10) {
                Spacer()
                Button("キャンセル") { model.endSweep() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Button("\(chosen.count) 件をゴミ箱へ…") {
                    let drafts = (model.leftDrafts ?? []).filter { chosen.contains($0.id) }
                    guard AppModel.sureToTrash(drafts.count) else { return }
                    model.endSweep()
                    model.trashDrafts(drafts.map { ($0.thread, $0.message.id) })
                }
                .buttonStyle(ActionStyle(primary: true)).disabled(chosen.isEmpty)
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
        .frame(width: 640, height: 600).foregroundStyle(Theme.ink).background(Color.white)
        // 書きかけは、自分で選んだときだけ片づける。
        .onChange(of: model.leftDrafts, initial: true) { chosen = Set((model.leftDrafts ?? []).filter { $0.kind != .unfinished }.map(\.id)) }
    }

    @ViewBuilder private func group(_ kind: LeftDraft.Kind, _ mine: [LeftDraft]) -> some View {
        let ids = Set(mine.map(\.id))
        Toggle(isOn: Binding(get: { ids.isSubset(of: chosen) }, set: { on in if on { chosen.formUnion(ids) } else { chosen.subtract(ids) } })) {
            Text("\(Self.title(kind))　\(mine.count) 件").font(.system(size: 13, weight: .bold))
        }
        .toggleStyle(.checkbox).padding(.horizontal, 24).frame(maxWidth: .infinity, minHeight: 34, alignment: .leading).background(Theme.side)
        ForEach(mine) { d in
            Toggle(isOn: Binding(get: { chosen.contains(d.id) }, set: { on in if on { chosen.insert(d.id) } else { chosen.remove(d.id) } })) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(d.message.to.isEmpty ? "（宛先なし）" : d.message.to).fontWeight(.semibold)
                        Spacer()
                        Text(Dates.day(d.message.date)).foregroundStyle(Theme.sub)
                    }
                    Text(d.message.subject.isEmpty ? "（件名なし）" : d.message.subject)
                    if !d.snippet.isEmpty { Text(d.snippet.replacingOccurrences(of: "\n", with: " ")).foregroundStyle(Theme.sub) }
                }
                .font(.system(size: 13)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 6)
            }
            .toggleStyle(.checkbox).padding(.horizontal, 24).padding(.vertical, 9)
            Rectangle().fill(Theme.line).frame(height: 1)
        }
    }
}

extension AppModel {
    static func sureToTrash(_ count: Int) -> Bool {
        Ask.sure("下書き \(count) 件をゴミ箱へ移しますか？", "受け取ったメールは残ります。", button: "移す")
    }

    func beginSweep() {
        guard sweeping == nil else { return }
        leftDrafts = nil
        sweepNote = "下書きを確かめています…"
        sweepOpen = true
        sweeping = Task {
            do {
                var found: [LeftDraft] = []
                for a in shownAccounts {
                    let api = try gmail(a.email)
                    // いま書いているものは出さない。
                    let writing = try await writingMessages(api, a.email)
                    var page: String?, keys: [ThreadKey] = []
                    repeat {
                        let part = try await api.list(.system("DRAFT"), query: "", page: page)
                        keys += part.threads.map(\.id)
                        page = part.next
                    } while page != nil && keys.count < 1000
                    for (i, key) in keys.enumerated() {
                        try Task.checkCancellation()
                        if keys.count > 10 { sweepNote = "下書きを確かめています…（\(i + 1) / \(keys.count)）" }
                        found += LeftDraft.all(in: try await api.thread(key.id)).filter { !writing.contains($0.id) }
                    }
                }
                try Task.checkCancellation()
                leftDrafts = found.sorted { $0.message.date > $1.message.date }
            } catch {
                guard !Task.isCancelled else { return }
                endSweep()
                fail("下書きを確かめられませんでした", error)
            }
        }
    }
    func endSweep() {
        sweeping?.cancel()
        sweeping = nil
        sweepOpen = false
    }

    /// やり取りの中の、下書きだけをゴミ箱へ移す。
    /// `open` は、書いていた下書きの番号。保存し直した後は、一覧にあるメールの番号が古くなっている。
    func trashDrafts(_ drafts: [(thread: ThreadKey, message: String)], open: [ThreadKey: String] = [:]) {
        guard !drafts.isEmpty else { return }
        mark(drafts, trashed: true)
        let accounts = Set(drafts.map(\.thread.account))
        let work = Task { () -> [(thread: ThreadKey, message: String)] in
            var now: [(key: ThreadKey, account: String, id: String, thread: String, past: Set<String>)] = []
            for (key, id) in open {
                let account = key.account.isEmpty ? outgoing[key]?.account ?? "" : key.account
                guard accounts.contains(account) else { continue }
                await saveTasks[key]?.value
                if let place = try await gmail(account).draftPlace(id) { now.append((key, account, place.id, place.threadId, draftPast[id] ?? [])) }
            }
            var real: [(thread: ThreadKey, message: String)] = []
            for d in drafts {
                let mine = now.first { $0.account == d.thread.account && $0.id == d.message }
                    ?? now.first { $0.account == d.thread.account && $0.past.contains(d.message) }
                    ?? now.first { n in n.account == d.thread.account && n.thread == d.thread.id && !drafts.contains { $0.message == n.id } && drafts.filter { $0.thread == d.thread }.count == 1 }
                real.append((d.thread, mine?.id ?? d.message))
                // 新規メールを捨てたら、書く画面にも残さない。
                if let mine { if mine.key.account.isEmpty { close(mine.key) }; if draftIDs[mine.key] == open[mine.key] { draftIDs[mine.key] = nil } }
            }
            _ = try await inOrder(real) { d in try await self.gmail(d.thread.account).trash(message: d.message) }
            return real
        }
        let undo = { [weak self] in
            guard let self else { return }
            self.lastUndo = nil
            Task {
                let real = (try? await work.value) ?? drafts
                do { _ = try await inOrder(real) { d in try await self.gmail(d.thread.account).untrash(message: d.message) } } catch { self.fail("元に戻せませんでした", error) }
                self.mark(drafts, trashed: false)
                self.refresh(quiet: true)
            }
            return
        }
        lastUndo = undo
        toast = Toast(text: "下書き \(drafts.count) 件をゴミ箱に移しました", button: "元に戻す", action: undo)
        Task {
            do { _ = try await work.value } catch {
                fail("片づけられなかった下書きがあります", error)
                for a in accounts { distrust(a) }
            }
            for a in accounts { await reloadLabels(a) }
            refresh(quiet: true)
        }
    }
}
