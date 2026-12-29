import ClaudeMailCore
import SwiftUI

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                if geo.size.width >= 1080 { Sidebar().frame(width: 224) }
                ThreadList(topInset: geo.size.width >= 1080 ? 14 : 40)
                    .frame(width: geo.size.width >= 1080 ? 320 : 286)
                Rectangle().fill(Theme.line).frame(width: 1)
                if let thread = model.selected {
                    Reader(thread: thread).id(thread.id)
                } else {
                    Text("メールを選んでください").foregroundStyle(Theme.sub).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .foregroundStyle(Theme.ink)
        .background(Color.white)
        .ignoresSafeArea()
        .preferredColorScheme(.light)
        .alert(item: $model.notice) { Alert(title: Text($0.title), message: Text($0.detail)) }
    }
}

private struct Sidebar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            row(nil) { Image(systemName: "tray").foregroundStyle(Theme.accent).frame(width: 16) }
            Text("アカウント").font(.system(size: 12)).foregroundStyle(Theme.sub).padding(EdgeInsets(top: 14, leading: 10, bottom: 4, trailing: 0))
            ForEach(Theme.accounts, id: \.self) { name in
                row(name) { AccountDot(name: name).frame(width: 16) }
            }
            Spacer()
            Text("試作版：見本のメールだけです").font(.system(size: 12)).foregroundStyle(Theme.sub).padding(.horizontal, 10)
            SettingsLink {
                Label("設定", systemImage: "slider.horizontal.3").font(.system(size: 13)).padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(EdgeInsets(top: 46, leading: 10, bottom: 14, trailing: 10))
        .frame(maxHeight: .infinity)
        .background(Theme.side)
    }

    private func row(_ account: String?, @ViewBuilder icon: () -> some View) -> some View {
        let on = model.account == account
        return Button { model.account = account } label: {
            HStack(spacing: 10) {
                icon()
                Text(account ?? "すべての受信トレイ").font(.system(size: 13, weight: on ? .semibold : .regular)).lineLimit(1)
                Spacer(minLength: 0)
                Text("\(model.unreadCount(account))").font(.system(size: 12)).foregroundStyle(Theme.sub)
            }
            .padding(.horizontal, 10).frame(height: 32)
            .background(on ? Theme.selected : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct ThreadList: View {
    @EnvironmentObject var model: AppModel
    var topInset: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.sub)
                TextField("メールを検索", text: $model.query).textFieldStyle(.plain).font(.system(size: 13))
            }
            .padding(.horizontal, 10).frame(height: 34)
            .background(Theme.side, in: RoundedRectangle(cornerRadius: 8))
            .padding(EdgeInsets(top: topInset, leading: 14, bottom: 10, trailing: 14))
            ScrollView {
                LazyVStack(spacing: 0) { ForEach(model.visibleThreads) { row($0) } }
                if model.visibleThreads.isEmpty {
                    Text("見つかりませんでした").font(.system(size: 13)).foregroundStyle(Theme.sub).padding(24)
                }
            }
        }
        .background(Theme.list)
    }

    private func row(_ thread: MailThread) -> some View {
        let on = model.selectedID == thread.id
        return Button { model.selectedID = thread.id } label: {
            HStack(alignment: .top, spacing: 10) {
                AccountDot(name: thread.account, size: 8).padding(.top, 5)
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(thread.latest.from).font(.system(size: 13, weight: thread.unread ? .bold : .regular))
                        Spacer()
                        Text(thread.shortDate).font(.system(size: 12)).foregroundStyle(Theme.sub)
                    }
                    Text(thread.subject).font(.system(size: 13, weight: thread.unread ? .semibold : .regular))
                    HStack {
                        Text(thread.latest.body.replacingOccurrences(of: "\n", with: " "))
                            .font(.system(size: 12)).foregroundStyle(Theme.sub)
                        Spacer(minLength: 0)
                        if !model.draft(thread.id).text.isEmpty {
                            Text("下書き").font(.system(size: 12)).padding(.horizontal, 6)
                                .background(Theme.marker, in: RoundedRectangle(cornerRadius: 4))
                        }
                    }
                }
                .lineLimit(1)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(on ? Theme.selected : .clear)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct Reader: View {
    @EnvironmentObject var model: AppModel
    var thread: MailThread

    private var composing: Bool { model.composing.contains(thread.id) }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(thread.subject).font(.system(size: 22, weight: .bold))
                    ForEach(Array(thread.messages.enumerated()), id: \.offset) { message($0.element) }
                }
                .textSelection(.enabled)
                .frame(maxWidth: 720, alignment: .leading)
                .padding(EdgeInsets(top: 24, leading: 32, bottom: 24, trailing: 32))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let activity = model.activity[thread.id] {
                Label(activity, systemImage: "bubble.left").font(.system(size: 12)).foregroundStyle(Theme.sub)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 32).padding(.bottom, 8)
            }
            if composing { Composer(thread: thread) } else { askPanel }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Spacer()
            if !composing {
                Button { model.startReply() } label: { ActionLabel(title: "返信", icon: "arrowshape.turn.up.left") }.buttonStyle(ActionStyle())
            }
            Button { model.ask(composing ? .rewrite : .summary) } label: {
                ActionLabel(title: composing ? "書き直しを頼む" : "Claude に聞く", icon: "bubble.left", key: "⌘J")
            }
            .buttonStyle(ActionStyle(primary: !composing))
        }
        .padding(.horizontal, 18).frame(height: 56)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    private func message(_ m: MailMessage) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text(String(m.from.split(separator: " ").last?.first ?? "？")).font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Theme.account(thread.account)).frame(width: 36, height: 36)
                    .background(Theme.account(thread.account).opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(m.from).font(.system(size: 13, weight: .semibold))
                    Text("宛先：\(m.to)").font(.system(size: 12)).foregroundStyle(Theme.sub)
                }
                Spacer()
                Text(m.date).font(.system(size: 12)).foregroundStyle(Theme.sub)
            }
            Text(m.body).font(.system(size: 15)).lineSpacing(7).fixedSize(horizontal: false, vertical: true)
            ForEach(m.attachments, id: \.self) { name in
                Label(name, systemImage: "paperclip").font(.system(size: 13)).padding(.horizontal, 12).padding(.vertical, 8)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line))
            }
        }
    }

    private var askPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { askButtons }
                VStack(alignment: .leading, spacing: 8) { askButtons }
            }
            Text("押すと Claude Desktop が開きます。そこで Enter を押すまで、メールの内容は Claude に渡りません。")
                .font(.system(size: 12)).foregroundStyle(Theme.sub).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.ground, in: RoundedRectangle(cornerRadius: 12))
        .padding(EdgeInsets(top: 0, leading: 24, bottom: 24, trailing: 24))
    }

    @ViewBuilder private var askButtons: some View {
        Button { model.ask(.reply) } label: { ActionLabel(title: "返信を下書き", icon: "bubble.left", key: "⌘⇧R") }.buttonStyle(ActionStyle(primary: true))
        Button("要点と注意点") { model.ask(.summary) }.buttonStyle(ActionStyle())
        Button("断りの返信") { model.ask(.decline) }.buttonStyle(ActionStyle())
        Button("日程を調整") { model.ask(.schedule) }.buttonStyle(ActionStyle())
    }
}

private struct Composer: View {
    @EnvironmentObject var model: AppModel
    var thread: MailThread

    var body: some View {
        let draft = Binding(get: { model.draft(thread.id) }, set: { model.drafts[thread.id] = $0 })
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("宛先").foregroundStyle(Theme.sub)
                Text(thread.latest.from).lineLimit(1)
                Spacer()
                AccountDot(name: thread.account)
                Text("\(thread.account) から送信").lineLimit(1)
                Button { model.composing.remove(thread.id) } label: { Image(systemName: "chevron.down") }
                    .buttonStyle(.plain).accessibilityLabel("返信欄を閉じる").help("返信欄を閉じる（文は残ります）")
            }
            .font(.system(size: 13)).padding(.horizontal, 16).frame(height: 40)
            Rectangle().fill(Theme.line).frame(height: 1)
            if model.pending[thread.id] != nil {
                HStack(spacing: 8) {
                    Text("Claude の下書きが届きました。書きかけの文と置き換えますか？").font(.system(size: 13))
                    Spacer()
                    Button("今の文を残す") { model.pending[thread.id] = nil }.buttonStyle(ActionStyle())
                    Button("置き換える") { model.acceptPending(thread.id) }.buttonStyle(ActionStyle(primary: true))
                }
                .padding(10).background(Theme.marker.opacity(0.5))
            }
            DraftEditor(draft: draft).frame(height: 210)
            Rectangle().fill(Theme.line).frame(height: 1)
            HStack(spacing: 8) {
                if !draft.wrappedValue.claudeRanges.isEmpty {
                    RoundedRectangle(cornerRadius: 3).fill(Theme.marker).frame(width: 14, height: 14)
                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color(hex: 0xC9AE33)))
                    Text("黄色は Claude が書いたまま。直した所は消えます").font(.system(size: 12)).foregroundStyle(Theme.sub)
                }
                Spacer()
                if draft.wrappedValue.canRestore {
                    Button { model.drafts[thread.id]?.restore() } label: { ActionLabel(title: "元に戻す", icon: "arrow.uturn.backward") }
                        .buttonStyle(ActionStyle()).help("Claude の下書きが入る前に戻す")
                }
                Button {
                    model.notice = .init(title: "試作版なので送信しません", detail: "送信は、Gmail につなぐ段階で作ります。")
                } label: { ActionLabel(title: "送信", icon: "paperplane", key: "⌘↩") }
                    .buttonStyle(ActionStyle(primary: true))
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(draft.wrappedValue.text.isEmpty)
            }
            .padding(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 12))
        }
        .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(hex: 0xAEBBC5)))
        .padding(EdgeInsets(top: 0, leading: 24, bottom: 24, trailing: 24))
    }
}
