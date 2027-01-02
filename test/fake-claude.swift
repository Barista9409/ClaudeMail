// 試験用の、Claude Desktop の身代わり。入力欄が 1 つあり、Enter で送る。送った文は、場所（新しいチャットか続きか）と一緒に書き出す。
// 引数のフォルダーの claude-open.json を見て、新しいチャットを開いたり、入力欄に文を入れたりする。
import AppKit

final class Field: NSTextView {
    var send: () -> Void = {}
    override func keyDown(with event: NSEvent) { if event.keyCode == 36 { send() } else { super.keyDown(with: event) } }
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let menu = NSMenu(), item = NSMenuItem(), edit = NSMenu(title: "編集")
edit.addItem(withTitle: "ペースト", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
edit.addItem(withTitle: "取り消す", action: Selector(("undo:")), keyEquivalent: "z")
item.submenu = edit
menu.addItem(item)
app.mainMenu = menu
let window = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
window.title = "Claude（試験）"
let chat = NSTextField(wrappingLabelWithString: ""), field = Field(frame: NSRect(x: 20, y: 20, width: 560, height: 120))
chat.frame = NSRect(x: 20, y: 160, width: 560, height: 220)
field.isRichText = false
field.allowsUndo = true
window.contentView?.addSubview(chat)
window.contentView?.addSubview(field)
window.makeKeyAndOrderFront(nil)
window.makeFirstResponder(field)
var sent: [[String: String]] = []
field.send = {
    sent.append(["text": field.string, "chat": chat.stringValue.isEmpty ? "new" : "same"])
    chat.stringValue += field.string + "\n"
    field.string = ""
    try? JSONSerialization.data(withJSONObject: sent).write(to: folder.appendingPathComponent("claude-sent.json"), options: .atomic)
}
let order = folder.appendingPathComponent("claude-open.json")
Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
    guard let data = try? Data(contentsOf: order), let ask = try? JSONDecoder().decode([String: String].self, from: data) else { return }
    try? FileManager.default.removeItem(at: order)
    if ask["do"] == "quit" { exit(0) }
    if ask["do"] == "new" { chat.stringValue = "" }
    field.string = ask["text"] ?? ""
    window.makeFirstResponder(field)
}
app.run()
