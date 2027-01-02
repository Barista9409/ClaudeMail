import ClaudeMailCore
import SwiftUI

extension AppModel {
    static let mainKeys = Folder.main.map(\.sideKey) + [SideOrder.categories]

    /// いま見ているアカウントのラベル。
    var labelFolders: [(folder: Folder, account: Account)] {
        accounts.filter { filter == nil || $0.email == filter }.flatMap { a in
            (labels[a.email] ?? []).filter(\.isUser).map { (.label(account: a.email, id: $0.id, name: $0.name), a) }
        }
    }

    func hideSide(_ key: String, _ on: Bool) {
        side.setHidden(key, on)
        // 開いている所を隠したら、受信トレイへ戻る。
        if on, folder.sideKey == key || key == SideOrder.categories && Folder.categories.contains(folder) { open(.system("INBOX")) }
    }

    /// 見えている項目の中で、1 つ上か下へ。
    func stepSide(_ key: String, _ by: Int, in all: [String]) {
        let shown = side.shown(all)
        guard let i = shown.firstIndex(of: key), let target = shown[safe: i + by] else { return }
        side.move(key, to: target, in: all)
    }
}

/// 項目の右クリックに出す、並べ替えと非表示。
struct SideMenu: View {
    @EnvironmentObject var model: AppModel
    var key: String
    var all: [String]

    var body: some View {
        let shown = model.side.shown(all)
        Button("上へ移動") { model.stepSide(key, -1, in: all) }.disabled(shown.first == key)
        Button("下へ移動") { model.stepSide(key, 1, in: all) }.disabled(shown.last == key)
        if SideOrder.canHide(key) { Button("左の欄に出さない") { model.hideSide(key, true) } }
        Divider()
        Button("表示する項目と順番…") { model.sideEditing = true }
    }
}

/// 左の欄に出す項目と順番を決める画面。
struct SideEditor: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let labels = model.labelFolders
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("左の欄の項目").font(.system(size: 17, weight: .bold))
                Text("チェックを外すと隠れます。ドラッグか矢印で順番を変えられます。隠しても、メールは消えません。").font(.system(size: 12)).foregroundStyle(Theme.sub).fixedSize(horizontal: false, vertical: true)
            }
            .padding(EdgeInsets(top: 20, leading: 24, bottom: 12, trailing: 24))
            List {
                Section("フォルダー") { rows(AppModel.mainKeys) { k in k == SideOrder.categories ? "カテゴリ" : Folder.main.first { $0.sideKey == k }?.name ?? k } }
                if !labels.isEmpty {
                    Section("ラベル") {
                        rows(labels.map(\.folder.sideKey)) { k in
                            guard let l = labels.first(where: { $0.folder.sideKey == k }) else { return k }
                            return l.folder.name + (model.accounts.count > 1 ? "（\(l.account.label)）" : "")
                        }
                    }
                }
            }
            .listStyle(.inset)
            Divider()
            HStack {
                Button("最初の状態に戻す") { model.side = SideOrder() }.buttonStyle(ActionStyle()).disabled(model.side.isDefault)
                Spacer()
                Button("完了") { model.sideEditing = false }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
        .frame(width: 440, height: 600).foregroundStyle(Theme.ink).background(Color.white)
    }

    private func rows(_ all: [String], _ name: @escaping (String) -> String) -> some View {
        let now = model.side.arranged(all)
        return ForEach(now, id: \.self) { key in
            HStack(spacing: 4) {
                Toggle(isOn: Binding(get: { !model.side.hidden.contains(key) }, set: { model.hideSide(key, !$0) })) {
                    Text(name(key)).font(.system(size: 13)).lineLimit(1).padding(.leading, 4)
                }
                .toggleStyle(.checkbox).disabled(!SideOrder.canHide(key))
                Spacer(minLength: 8)
                IconButton(title: "「\(name(key))」を上へ", icon: "chevron.up") { shift(key, -1, all) }.disabled(now.first == key)
                IconButton(title: "「\(name(key))」を下へ", icon: "chevron.down") { shift(key, 1, all) }.disabled(now.last == key)
            }
        }
        .onMove { from, to in
            var new = now
            new.move(fromOffsets: from, toOffset: to)
            model.side.set(new, in: all)
        }
    }
    private func shift(_ key: String, _ by: Int, _ all: [String]) {
        let now = model.side.arranged(all)
        if let i = now.firstIndex(of: key), let target = now[safe: i + by] { model.side.move(key, to: target, in: all) }
    }
}
