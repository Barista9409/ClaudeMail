import AppKit
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var claudeFound = false
    @State private var seen: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("Claude とつなぐ").font(.system(size: 22, weight: .bold))
            section("準備") {
                row(claudeFound, "Claude Desktop", claudeFound ? "見つかりました。ログインは Claude の画面で行います" : "見つかりません。claude.com/download から入れてください") {
                    Button("開く") { if let url = AppModel.claudeApp { NSWorkspace.shared.open(url) } }.buttonStyle(ActionStyle()).disabled(!claudeFound)
                }
                Divider()
                row(seen != nil, "ClaudeMail の拡張機能", seen.map { "最後に動いた日時：\($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Claude Desktop に入れると、渡したメールを読めるようになります") {
                    Button(seen == nil ? "入れる" : "入れ直す") { model.installExtension() }.buttonStyle(ActionStyle(primary: seen == nil))
                }
            }
            section("Claude ができること") {
                row(true, "渡したメールを読む", "ほかのメールや、ほかのアカウントは読めません") { EmptyView() }
                Divider()
                row(true, "返信欄に下書きを入れる", "書きかけの文があるときは、置き換える前に確認します") { EmptyView() }
                Divider()
                row(true, "書き方のメモを読む", model.knowledgeFile.lastPathComponent) {
                    Button("書き換える") { NSWorkspace.shared.open(model.knowledgeFile) }.buttonStyle(ActionStyle())
                    Button("ファイルを選ぶ") { chooseKnowledge() }.buttonStyle(ActionStyle())
                }
            }
            Text("送信、削除、転送はできません。いつもあなたが操作します。").font(.system(size: 13)).foregroundStyle(Theme.sub)
            Toggle("拡張機能を使わず、本文を指示に入れて渡す", isOn: $model.alwaysInline).font(.system(size: 13))
        }
        .foregroundStyle(Theme.ink)
        .padding(28)
        .frame(width: 720, alignment: .leading)
        .background(Theme.ground)
        .preferredColorScheme(.light)
        .onAppear(perform: refresh)
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in refresh() }
    }

    private func refresh() {
        claudeFound = AppModel.claudeApp != nil
        seen = AppModel.extensionSeen
    }

    private func chooseKnowledge() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        panel.message = "文章だけのファイル（.md または .txt）を選んでください"
        if panel.runModal() == .OK, let url = panel.url { model.knowledgeFile = url }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 15, weight: .bold))
            VStack(spacing: 0) { content() }
                .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
        }
    }

    private func row(_ ok: Bool, _ title: String, _ detail: String, @ViewBuilder action: () -> some View) -> some View {
        HStack(spacing: 14) {
            Image(systemName: ok ? "checkmark" : "circle").foregroundStyle(ok ? Theme.ok : Theme.sub).frame(width: 16)
                .accessibilityLabel(ok ? "できています" : "まだです")
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(Theme.sub)
            }
            Spacer()
            action()
        }
        .padding(.horizontal, 18).padding(.vertical, 13)
    }
}
