import ClaudeMailCore
import SwiftUI
import UniformTypeIdentifiers

struct Composer: View {
    @EnvironmentObject var model: AppModel
    var key: ThreadKey
    /// 新規のときは、画面いっぱいに広げる。
    var tall: Bool
    @State private var showCopies = false

    private var mail: Outgoing { model.outgoing[key] ?? Outgoing(account: "") }
    private func field(_ path: WritableKeyPath<Outgoing, String>) -> Binding<String> {
        Binding(get: { mail[keyPath: path] }, set: { value in model.edit(key) { $0[keyPath: path] = value } })
    }

    var body: some View {
        VStack(spacing: 0) {
            head
            if model.pending[key] != nil {
                HStack(spacing: 8) {
                    Text("Claude の下書きが届きました。書きかけの文と置き換えますか？").font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("今の文を残す") { model.pending[key] = nil }.buttonStyle(ActionStyle())
                    Button("置き換える") { model.acceptPending(key) }.buttonStyle(ActionStyle(primary: true))
                }
                .padding(10).background(Theme.marker.opacity(0.5))
            }
            DraftEditor(draft: Binding(get: { mail.draft }, set: { value in model.edit(key) { $0.draft = value } }))
                .frame(minHeight: 120, maxHeight: tall ? .infinity : 200)
            extras
            line
            foot
        }
        .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(hex: 0xAEBBC5)))
        .padding(EdgeInsets(top: 4, leading: 20, bottom: 20, trailing: 20))
    }

    private var line: some View { Rectangle().fill(Theme.line).frame(height: 1) }

    private func input(_ title: String, _ path: WritableKeyPath<Outgoing, String>, @ViewBuilder end: () -> some View) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(title).foregroundStyle(Theme.sub).frame(width: 34, alignment: .leading)
                TextField(title, text: field(path), prompt: Text("")).textFieldStyle(.plain)
                end()
            }
            .font(.system(size: 13)).padding(.horizontal, 16).frame(height: 36)
            line
        }
    }

    @ViewBuilder private var head: some View {
        input("宛先", \.to) {
            if !copies { Button("Cc / Bcc") { showCopies = true }.buttonStyle(.plain).foregroundStyle(Theme.accent) }
            sender
            if !tall { IconButton(title: "返信欄をたたむ（文は残ります）", icon: "chevron.down") { model.composing.remove(key) } }
        }
        if copies {
            input("Cc", \.cc) { EmptyView() }
            input("Bcc", \.bcc) { EmptyView() }
        }
        input("件名", \.subject) { EmptyView() }
    }
    private var copies: Bool { showCopies || !mail.cc.isEmpty || !mail.bcc.isEmpty }

    @ViewBuilder private var sender: some View {
        if tall, model.accounts.count > 1 {
            Menu("\(model.label(mail.account)) から") {
                ForEach(model.accounts) { a in Button(a.email) { model.changeSender(key, to: a.email) } }
            }
            .menuStyle(.borderlessButton).fixedSize()
        } else {
            AccountDot(account: model.account(mail.account))
            Text("\(model.label(mail.account)) から").lineLimit(1).frame(maxWidth: 170).fixedSize()
        }
    }

    @ViewBuilder private var extras: some View {
        if !mail.files.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(mail.files) { file in
                        HStack(spacing: 6) {
                            Label(file.name, systemImage: "paperclip")
                            Button { model.edit(key) { $0.files.removeAll { $0.id == file.id } } } label: { Image(systemName: "xmark") }
                                .buttonStyle(.plain).accessibilityLabel("\(file.name) を外す")
                        }
                        .font(.system(size: 12)).padding(.horizontal, 10).frame(height: 28).background(Theme.ground, in: RoundedRectangle(cornerRadius: 6))
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 8)
            }
        }
        if !mail.quote.isEmpty {
            Toggle("元のメールを下に付ける", isOn: Binding(get: { mail.includeQuote }, set: { on in model.edit(key) { $0.includeQuote = on } }))
                .font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.bottom, 8)
        }
    }

    private var foot: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                if !mail.draft.claudeRanges.isEmpty {
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 3).fill(Theme.marker).frame(width: 12, height: 12)
                            .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color(hex: 0xC9AE33)))
                        Text("黄色は Claude が書いたまま")
                    }
                }
                if let saved = model.saved[key] { Text(saved) }
            }
            .font(.system(size: 12)).foregroundStyle(Theme.sub).lineLimit(2)
            Spacer(minLength: 0)
            IconButton(title: "破棄する", icon: "trash") { model.discard(key) }
            IconButton(title: "ファイルを添付", icon: "paperclip", action: attach)
            if mail.draft.canRestore {
                IconButton(title: "Claude の下書きが入る前に戻す", icon: "arrow.uturn.backward") { model.edit(key) { $0.draft.restore() } }
            }
            Button { model.send(key) } label: { ActionLabel(title: "送信", icon: "paperplane", key: "⌘↩") }
                .buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.return, modifiers: .command)
                .disabled(mail.isEmpty)
        }
        .padding(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 12))
    }

    private func attach() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        do {
            let files = try panel.urls.map { url in
                OutgoingFile(name: url.lastPathComponent, type: UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream", data: try Data(contentsOf: url))
            }
            model.edit(key) { $0.files += files }
        } catch { model.fail("添付できませんでした", error) }
    }
}
