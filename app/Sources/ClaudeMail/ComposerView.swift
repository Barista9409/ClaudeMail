import ClaudeMailCore
import SwiftUI
import UniformTypeIdentifiers

struct Composer: View {
    @EnvironmentObject var model: AppModel
    var key: ThreadKey
    var isNew = false
    /// メールの下に置くときの、本文の高さ。なければ、空いている所いっぱいに広げる。
    var editorHeight: CGFloat?
    @State private var showCopies = false
    @State private var showSubject = false

    private var mail: Outgoing { model.outgoing[key] ?? Outgoing(account: "") }
    private func field(_ path: WritableKeyPath<Outgoing, String>) -> Binding<String> {
        Binding(get: { mail[keyPath: path] }, set: { value in model.edit(key) { $0[keyPath: path] = value } })
    }

    var body: some View {
        VStack(spacing: 0) {
            head
            if model.pending[key] != nil {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Claude の下書きが届きました。書きかけの文と置き換えますか？").font(.system(size: 13, weight: .semibold))
                        Text(model.pending[key] ?? "").font(.system(size: 12)).lineLimit(3).help(model.pending[key] ?? "")
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("今の文を残す") { model.pending[key] = nil }.buttonStyle(ActionStyle())
                    Button("置き換える") { model.acceptPending(key) }.buttonStyle(ActionStyle(primary: true))
                }
                .padding(10).background(Theme.marker.opacity(0.5))
            }
            DraftEditor(draft: Binding(get: { mail.draft }, set: { value in model.edit(key) { $0.draft = value } }))
                .frame(minHeight: 100, idealHeight: editorHeight, maxHeight: editorHeight ?? .infinity)
                .layoutPriority(editorHeight == nil ? 0 : 1)
            extras
            ClaudeBar(key: key, writing: true).padding(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)).background(Theme.ground)
            line
            foot
        }
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 12))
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
            if !subject { Button("件名") { showSubject = true }.buttonStyle(.plain).foregroundStyle(Theme.accent) }
            if !copies { Button("Cc / Bcc") { showCopies = true }.buttonStyle(.plain).foregroundStyle(Theme.accent) }
            sender
            if !isNew { IconButton(title: "返信欄をたたむ（文は残ります）", icon: "chevron.down") { model.composing.remove(key) } }
        }
        if copies {
            input("Cc", \.cc) { EmptyView() }
            input("Bcc", \.bcc) { EmptyView() }
        }
        if subject { input("件名", \.subject) { EmptyView() } }
    }
    /// 返信の件名は、ふつう変えないので畳んでおく。
    private var subject: Bool { showSubject || mail.threadID == nil || mail.inReplyTo.isEmpty }
    private var copies: Bool { showCopies || !mail.cc.isEmpty || !mail.bcc.isEmpty }

    @ViewBuilder private var sender: some View {
        if isNew, model.accounts.count > 1 {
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
                .font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 8)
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
