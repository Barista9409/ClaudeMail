import ClaudeMailCore
import SwiftUI

/// 受信トレイの分け方と、旗の設定。どれも初めは切ってある。
struct GroupSettings: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("分け方と旗").font(.system(size: 22, weight: .bold))
                SettingsCard(title: "すること") {
                    Toggle("人からのメールを「すること」で分ける", isOn: Binding(get: { model.groups.byTask }, set: { model.setByTask($0) }))
                    note("「要返信」と「要確認」の代わりに、出欠・日程を答える／出す・送る／返事を書く／読むだけ、に分けます。言葉で見分けるので、間違えることがあります。ドラッグか右クリックで直せます（そのメールだけに効きます）。")
                    if model.groups.byTask { Divider(); StyleEditor(saved: model.groups.style) }
                }
                SettingsCard(title: "差出人の決まり") {
                    Toggle("差出人や、@ から後ろの部分で、入れる場所を決める", isOn: Binding(get: { model.groups.rulesOn }, set: { model.setRulesOn($0) }))
                    note("「人からのメール」にすると、全員宛ての一斉メールも「配信」に入りません。")
                    if model.groups.rulesOn { Divider(); SenderRules() }
                }
                SettingsCard(title: "旗") {
                    Toggle("「🚩要対応」「⏳返事待ち」の旗を使う", isOn: Binding(get: { model.groups.flagsOn }, set: { model.setFlags($0) }))
                    note("Gmail に同じ名前のラベルを作ります。スマホの Gmail でも見えて、付け外しもできます。受信トレイから片づけると、自動で外れます。「返事待ち」は、相手から返事が届いたときも外れます。切っても、ラベルは Gmail に残ります。")
                }
                note("ここの設定は、この Mac の中だけに置きます。")
            }
            .padding(28)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading).frame(height: 620)
    }
    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Theme.sub).fixedSize(horizontal: false, vertical: true)
    }
}

/// 名前・並び順・見分ける言葉。「保存」を押すまで効かない。
private struct StyleEditor: View {
    @EnvironmentObject var model: AppModel
    @State private var style: TaskStyle
    @State private var texts: [String]

    private static let fields: [(title: String, hint: String, path: WritableKeyPath<TaskStyle.Words, [String]>)] = [
        ("出欠・日程", "近くに返事を求める言葉があるときだけ効きます", \.topics),
        ("出す・送る", "「ください」「お願い」などが続くときに効きます", \.deeds),
        ("締切", "これだけで「出す・送る」に入ります", \.deadlines),
        ("頼みごととみなさない", "「ください」が付いていても無視します", \.ignores),
    ]
    private static func texts(_ s: TaskStyle) -> [String] { fields.map { s.words[keyPath: $0.path].joined(separator: "、") } }

    init(saved: TaskStyle) {
        _style = State(initialValue: saved)
        _texts = State(initialValue: Self.texts(saved))
    }
    private var new: TaskStyle {
        var out = style
        for (f, text) in zip(Self.fields, texts) {
            out.words[keyPath: f.path] = text.components(separatedBy: CharacterSet(charactersIn: "、,，\n")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        return out
    }

    var body: some View {
        Text("名前と並び順").fontWeight(.semibold)
        ForEach(style.order, id: \.self) { g in
            HStack(spacing: 4) {
                IconButton(title: "「\(style.name(g))」を上へ", icon: "chevron.up") { style.step(g, -1) }.disabled(style.order.first == g)
                IconButton(title: "「\(style.name(g))」を下へ", icon: "chevron.down") { style.step(g, 1) }.disabled(style.order.last == g)
                TextField(TaskStyle.usual(g), text: Binding(get: { style.names[g.rawValue] ?? "" }, set: { style.names[g.rawValue] = $0.isEmpty ? nil : $0 }), prompt: Text(TaskStyle.usual(g)))
                    .labelsHidden().textFieldStyle(.roundedBorder).frame(width: 220)
            }
        }
        Text("見分ける言葉（「、」で区切る）").fontWeight(.semibold).padding(.top, 4)
        ForEach(Self.fields.indices, id: \.self) { i in
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.fields[i].title) + Text("　" + Self.fields[i].hint).font(.system(size: 12)).foregroundColor(Theme.sub)
                TextField(Self.fields[i].title, text: $texts[i], axis: .vertical).labelsHidden().textFieldStyle(.plain).lineLimit(1...6).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8).padding(.vertical, 5).overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border))
            }
        }
        HStack {
            Button("保存") { model.saveStyle(new); texts = Self.texts(new) }.buttonStyle(ActionStyle(primary: true)).disabled(new == model.groups.style)
            Button("初めの設定に戻す") { style = TaskStyle(); texts = Self.texts(style) }.buttonStyle(ActionStyle()).disabled(new == TaskStyle())
            if new != model.groups.style { Text("まだ保存していません").font(.system(size: 12)).foregroundStyle(Theme.sub) }
        }
    }
}

private struct SenderRules: View {
    @EnvironmentObject var model: AppModel
    @State private var text = ""
    @State private var place = MailGroup.check

    var body: some View {
        let rules = model.groups.rules, id = GroupBook.ruleID(text)
        if rules.isEmpty { Text("まだありません。").foregroundStyle(Theme.sub) }
        ForEach(rules) { r in
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.id).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                    if r.id.hasPrefix("@") { Text("@ から後ろがこれで終わる全員").font(.system(size: 12)).foregroundStyle(Theme.sub) }
                }
                Spacer()
                Picker("入れる場所", selection: Binding(get: { MailGroup.places.contains(r.place) ? r.place : .check }, set: { model.setRule(r.id, $0) })) { choices }.labelsHidden().fixedSize()
                Button("削除") { model.setRule(r.id, nil) }.buttonStyle(ActionStyle(small: true)).accessibilityLabel("\(r.id) の決まりを削除")
            }
        }
        Divider()
        HStack {
            TextField("差出人", text: $text, prompt: Text("例：@example.ac.jp か news@example.com")).labelsHidden().textFieldStyle(.roundedBorder).onSubmit(add)
            Picker("入れる場所", selection: $place) { choices }.labelsHidden().fixedSize()
            Button(id.flatMap(model.groups.rule) == nil ? "追加" : "変更", action: add).buttonStyle(ActionStyle(primary: true)).disabled(id == nil)
        }
        if !text.trimmingCharacters(in: .whitespaces).isEmpty, id == nil { Text("「@example.ac.jp」か「news@example.com」の形で入れてください。").font(.system(size: 12)).foregroundStyle(Theme.sub) }
        Text("強い順：そのメールをドラッグで直したもの → 差出人 → @ から後ろ → 自動。お知らせや配信へドラッグして覚えた差出人も、ここに出ます。").font(.system(size: 12)).foregroundStyle(Theme.sub).fixedSize(horizontal: false, vertical: true)
    }
    private var choices: some View { ForEach(MailGroup.places, id: \.self) { Text($0.placeName).tag($0) } }
    private func add() {
        guard let id = GroupBook.ruleID(text) else { return }
        model.setRule(id, place)
        text = ""
    }
}

/// 右クリックに出す、差出人の決まり。
struct RuleMenu: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openSettings) private var openSettings
    var sender: String

    var body: some View {
        let domain = sender.split(separator: "@").last.map { "@" + $0 }
        Menu("差出人の決まり") {
            ForEach([sender] + [domain].compactMap { $0 }, id: \.self) { id in
                Section(id.hasPrefix("@") ? "\(id) の全員" : id) {
                    ForEach(MailGroup.places, id: \.self) { p in
                        Toggle(p.placeName, isOn: Binding(get: { model.groups.rule(id) == p }, set: { model.setRule(id, $0 ? p : nil, tell: true) }))
                    }
                }
            }
            Divider()
            Button("一覧を開く…") { model.settingsTab = "groups"; openSettings() }
        }
    }
}
