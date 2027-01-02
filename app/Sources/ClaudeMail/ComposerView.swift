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
    @State private var wide = false
    @StateObject private var editor = EditorHandle()
    @State private var addressFocus = 0
    @State private var overBody = false
    @State private var overRest = false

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
            DraftEditor(draft: Binding(get: { mail.draft }, set: { value in model.edit(key) { $0.draft = value } }), handle: editor, attach: attach, hover: { overBody = $0 })
                .frame(minHeight: editorHeight ?? 100, maxHeight: editorHeight ?? .infinity)
            extras
            ClaudeBar(key: key, writing: true).padding(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)).background(Theme.ground)
            line
            foot
        }
        .task(id: model.writeFocus) {
            guard model.writeFocus.key == key else { return }
            // 部品が窓に載るのを待つ。
            try? await Task.sleep(for: .milliseconds(80))
            if mail.to.isEmpty { addressFocus += 1 } else { editor.focus() }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= 640 } action: { wide = $0 }
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(hex: 0xAEBBC5)))
        .overlay {
            if overBody || overRest {
                Label("ここに離すと添付します", systemImage: "paperclip").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.white.opacity(0.85), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4])))
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $overRest) { items in
            Task {
                var urls: [URL] = []
                for item in items {
                    if let url = await withCheckedContinuation({ done in _ = item.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url) } }) { urls.append(url) }
                }
                if !urls.isEmpty { attach(urls) }
            }
            return true
        }
        .padding(EdgeInsets(top: 4, leading: 20, bottom: 20, trailing: 20))
    }

    private var line: some View { Rectangle().fill(Theme.line).frame(height: 1) }

    private func addresses(_ title: String, _ path: WritableKeyPath<Outgoing, String>, order: Double, @ViewBuilder end: () -> some View) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(title).foregroundStyle(Theme.sub).frame(width: 34, alignment: .leading)
                AddressInput(title: title, text: field(path), focus: path == \.to ? addressFocus : 0).zIndex(1)
                end()
            }
            .font(.system(size: 13)).padding(.horizontal, 16).frame(height: 36).zIndex(1)
            line
        }
        // 候補の一覧を、下の欄より手前に出す。
        .zIndex(order)
    }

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
        addresses("宛先", \.to, order: 4) {
            if wide || isNew {
                if !subject { Button("件名") { showSubject = true }.buttonStyle(.plain).foregroundStyle(Theme.accent) }
                if !copies { Button("Cc / Bcc") { showCopies = true }.buttonStyle(.plain).foregroundStyle(Theme.accent) }
            } else if !subject || !copies {
                // 狭いときは 1 つにまとめ、どのアカウントから送るかを出す場所を空ける。
                Menu {
                    if !subject { Button("件名を変える") { showSubject = true } }
                    if !copies { Button("Cc / Bcc を追加") { showCopies = true } }
                } label: { Image(systemName: "ellipsis").frame(width: 24, height: 24) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("件名、Cc / Bcc").accessibilityLabel("件名、Cc / Bcc")
            }
            sender
            if !isNew { IconButton(title: "返信欄をたたむ（文は残ります）", icon: "chevron.down") { model.composing.remove(key) } }
        }
        // 返す相手がほかにもいるときは、ここで切り替えられる。
        let others = mail.kind == .reply || mail.kind == .replyAll ? model.others(key) : 0
        if others > 0 {
            HStack(spacing: 10) {
                Picker("返す相手", selection: Binding(get: { mail.kind }, set: { model.turnReply(key, $0) })) {
                    Text("差出人だけに返信").tag(Outgoing.Kind.reply)
                    Text("全員に返信（ほか \(others) 人）").tag(Outgoing.Kind.replyAll)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).frame(height: 38)
            line
        }
        if copies {
            addresses("Cc", \.cc, order: 3) { EmptyView() }
            addresses("Bcc", \.bcc, order: 2) { EmptyView() }
        }
        if subject { input("件名", \.subject) { EmptyView() } }
    }
    /// 返信の件名は、ふつう変えないので畳んでおく。
    private var subject: Bool { showSubject || mail.threadID == nil || mail.inReplyTo.isEmpty }
    private var copies: Bool { showCopies || !mail.cc.isEmpty || !mail.bcc.isEmpty }

    @ViewBuilder private var sender: some View {
        if isNew, model.accounts.count > 1 {
            Menu("\(model.label(mail.account)) から") {
                ForEach(model.accounts) { a in Button(a.label == a.email ? a.email : "\(a.label)（\(a.email)）") { model.changeSender(key, to: a.email) } }
            }
            .menuStyle(.borderlessButton).fixedSize()
        } else {
            AccountDot(account: model.account(mail.account))
            Text("\(model.label(mail.account)) から").lineLimit(1).frame(maxWidth: wide ? 170 : 90).fixedSize()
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
        if !mail.quote.isEmpty || !mail.signature.isEmpty {
            HStack(spacing: 18) {
                if !mail.signature.isEmpty {
                    Toggle("署名を付ける", isOn: Binding(get: { mail.includeSignature }, set: { on in model.edit(key) { $0.includeSignature = on } })).help(HTMLText.plain(mail.signature))
                }
                if !mail.quote.isEmpty {
                    Toggle("元のメールを下に付ける", isOn: Binding(get: { mail.includeQuote }, set: { on in model.edit(key) { $0.includeQuote = on } }))
                }
            }
            .font(.system(size: 12)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 8)
        }
    }

    private var foot: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                if model.attaching.contains(key) { Text("元のメールの添付を付けています…") } else if let saved = model.saved[key] { Text(saved) }
            }
            .font(.system(size: 12)).foregroundStyle(Theme.sub).lineLimit(2)
            Spacer(minLength: 0)
            if wide {
                IconButton(title: "太字（⌘B）", icon: "bold") { editor.toggleBold() }
                    .background(editor.bold ? Theme.selected : .clear, in: RoundedRectangle(cornerRadius: 7)).accessibilityAddTraits(editor.bold ? .isSelected : [])
                Menu { colors } label: { Image(systemName: "paintpalette").font(.system(size: 14)).frame(width: 32, height: 32) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("文字の色").accessibilityLabel("文字の色")
                IconButton(title: "リンク（⌘K）", icon: "link") { editor.link() }
                IconButton(title: "本文に画像を入れる（貼り付けもできます）", icon: "photo") { editor.pickImages() }
                Rectangle().fill(Theme.line).frame(width: 1, height: 18)
            } else {
                Menu {
                    Button("太字（⌘B）") { editor.toggleBold() }
                    Menu("文字の色") { colors }
                    Button("リンク…（⌘K）") { editor.link() }
                    Button("本文に画像を入れる…") { editor.pickImages() }
                } label: { Image(systemName: "textformat").font(.system(size: 14)).frame(width: 32, height: 32) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("書式").accessibilityLabel("書式")
            }
            IconButton(title: "破棄する", icon: "trash") { model.discard(key) }
            IconButton(title: "ファイルを添付（ここへ引っぱってきても付きます）", icon: "paperclip", action: chooseFiles)
            if mail.draft.canRestore {
                IconButton(title: "Claude の下書きが入る前に戻す", icon: "arrow.uturn.backward") { model.edit(key) { $0.draft.restore() } }
            }
            Button { model.send(key) } label: { ActionLabel(title: "送信", icon: "paperplane", key: "⌘↩") }
                .buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.return, modifiers: .command)
                .disabled(mail.isEmpty || model.attaching.contains(key))
        }
        .padding(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 12))
    }

    @ViewBuilder private var colors: some View {
        ForEach([("赤", "#B3261E"), ("青", "#0B57D0"), ("緑", "#1E7B34"), ("橙", "#B4540A"), ("灰色", "#5F6B76")], id: \.1) { name, hex in Button(name) { editor.color(hex) } }
        Divider()
        Button("元の色") { editor.color(nil) }
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { attach(panel.urls) }
    }
    private func attach(_ urls: [URL]) {
        do {
            guard !urls.contains(where: { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }) else {
                throw GoogleError("フォルダーは、そのままでは付けられません。Finder で右クリックして「圧縮」してから付けてください。")
            }
            let files = try urls.map { url in
                OutgoingFile(name: url.lastPathComponent, type: UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream", data: try Data(contentsOf: url))
            }
            model.edit(key) { $0.files += files }
        } catch { model.fail("添付できませんでした", error) }
    }
}
