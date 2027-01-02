import AppKit
import ApplicationServices

// ClaudeMail の代わりに、Claude Desktop で Enter（と貼り付け）を押すだけの小さなアプリ。
// 「アクセシビリティ」の許可はこれだけが持つ。中身が変わらなければ、ClaudeMail を更新しても許可は残る。
// 変えたときは Info.plist の番号（scripts/build-app.sh の HELPER）を上げる。上げると、許可の出し直しが要る。
// 引数は頼みごとのファイル。読んだら消し、結果を同じ名前の .result に書いて終わる。

struct Request: Decodable {
    /// check：許可があるか。permit：許可を求める。submit：入力欄の指示を送る。paste：開いているチャットに貼って送る。
    var mode: String
    var token: String?
    var prompt: String?
    var test: Bool?
}

let path = CommandLine.arguments.dropFirst().first ?? ""
guard let data = FileManager.default.contents(atPath: path), let request = try? JSONDecoder().decode(Request.self, from: data) else { exit(2) }
try? FileManager.default.removeItem(atPath: path)

/// sent：送った。denied：許可がない。elsewhere：そのチャットが開いていない。busy：入力欄に別の文がある。failed：確かめられず、押していない。unsure：押したが、送れたか分からない。
func finish(_ outcome: String, _ why: String = "") -> Never {
    let reply = try? JSONSerialization.data(withJSONObject: ["outcome": outcome, "why": why])
    try? reply?.write(to: URL(fileURLWithPath: path + ".result"), options: .atomic)
    exit(0)
}

if request.mode == "permit" {
    let ok = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    finish(ok ? "sent" : "denied")
}
guard AXIsProcessTrusted() else { finish("denied") }
if request.mode == "check" { finish("sent") }
guard let token = request.token, token.count >= 8 else { finish("failed", "番号がない") }

/// 押す相手は Claude だけ。
let claude = request.test == true ? "io.github.barista9409.mailer.fake-claude"
    : NSWorkspace.shared.urlForApplication(toOpen: URL(string: "claude://claude.ai/new")!).flatMap { Bundle(url: $0)?.bundleIdentifier } ?? ""

func wait(_ seconds: Double) { RunLoop.current.run(until: Date() + seconds) }
func until<T>(_ seconds: Double, _ find: () -> T?) -> T? {
    let end = Date() + seconds
    repeat { if let hit = find() { return hit }; wait(0.15) } while Date() < end
    return nil
}
func front() -> pid_t? {
    guard let app = NSWorkspace.shared.frontmostApplication, !claude.isEmpty, app.bundleIdentifier == claude else { return nil }
    return app.processIdentifier
}

struct Node { var element: AXUIElement; var role: String; var value: String; var children: [AXUIElement] }
func read(_ e: AXUIElement) -> Node {
    var out: CFArray?
    let names = [kAXRoleAttribute, kAXValueAttribute, kAXChildrenAttribute] as CFArray
    AXUIElementCopyMultipleAttributeValues(e, names, AXCopyMultipleAttributeOptions(), &out)
    let got = out as [AnyObject]? ?? []
    return Node(element: e, role: got.first as? String ?? "", value: got.dropFirst().first as? String ?? "", children: got.dropFirst(2).first as? [AXUIElement] ?? [])
}
func attribute(_ e: AXUIElement, _ name: String) -> AnyObject? {
    var out: AnyObject?
    return AXUIElementCopyAttributeValue(e, name as CFString, &out) == .success ? out : nil
}
func element(_ e: AXUIElement, _ name: String) -> AXUIElement? {
    guard let out = attribute(e, name), CFGetTypeID(out) == AXUIElementGetTypeID() else { return nil }
    return (out as! AXUIElement)
}
func isField(_ n: Node) -> Bool { n.role == kAXTextAreaRole || n.role == kAXTextFieldRole }

guard let pid = until(10, front) else { finish("failed", "Claude が前に出ない") }
let app = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(app, 1)
// Electron のアプリは、頼まれるまで画面の中身を教えない。
AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)

/// 前の窓にある入力欄と、入力欄の外に番号が出ているか。
func look() -> (fields: [Node], said: Bool) {
    guard let window = element(app, kAXFocusedWindowAttribute) else { return ([], false) }
    var queue = [window], fields: [Node] = [], said = false, i = 0
    let end = Date() + 4
    while i < queue.count, i < 20_000, Date() < end {
        let n = read(queue[i])
        i += 1
        if isField(n) { fields.append(n); continue }
        if !said, n.value.contains(token) { said = true }
        queue += n.children
    }
    return (fields, said)
}
func focus(_ e: AXUIElement) -> Bool {
    until(1.5) {
        if attribute(e, kAXFocusedAttribute) as? Bool == true { return true }
        AXUIElementSetAttributeValue(e, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        return nil
    } ?? false
}
func press(_ key: CGKeyCode, _ flags: CGEventFlags = []) {
    for down in [true, false] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down)
        event?.flags = flags
        event?.post(tap: .cghidEventTap)
        usleep(30_000)
    }
}
/// 入力欄に番号が入っているのを見てから、Enter を押す。
func submit(_ field: AXUIElement) -> Never {
    guard focus(field), read(field).value.contains(token), front() == pid else { finish("failed", "送る前に画面が変わった") }
    press(36)
    let gone: Bool? = until(4) { read(field).value.contains(token) ? nil : true }
    finish(gone == true ? "sent" : "unsure")
}

switch request.mode {
case "submit":
    guard let field = until(10, { look().fields.first { $0.value.contains(token) } }) else { finish("failed", "入力欄に指示が見つからない") }
    // 画面が出そろう前に押すと、受け付けられないことがある。
    wait(0.4)
    submit(field.element)
case "paste":
    guard let prompt = request.prompt, prompt.contains(token) else { finish("failed", "指示がない") }
    guard let seen = until(5, { () -> [Node]? in let now = look(); return now.said && !now.fields.isEmpty ? now.fields : nil }) else { finish("elsewhere") }
    let field = seen.first { attribute($0.element, kAXFocusedAttribute) as? Bool == true } ?? seen.last!
    let text = field.value.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{200B}\u{FEFF}\u{FFFC}")))
    guard focus(field.element), front() == pid else { finish("failed", "入力欄を選べない") }
    // 空の欄に薄く出る案内（「返信する…」など）も、中身として読めてしまう。全部選んでみて、選べる文字があれば書きかけ。
    if !text.isEmpty {
        press(0, .maskCommand)
        wait(0.4)
        let picked = attribute(field.element, kAXSelectedTextAttribute) as? String ?? ""
        press(124)
        wait(0.1)
        guard picked.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { finish("busy", "\(picked.count) 文字") }
        guard front() == pid else { finish("failed", "画面が変わった") }
    }
    // コピーしてあったものは、貼った後で戻す。
    let board = NSPasteboard.general
    let kept = (board.pasteboardItems ?? []).map { item -> NSPasteboardItem in
        let copy = NSPasteboardItem()
        for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
        return copy
    }
    let mine = NSPasteboardItem()
    mine.setString(prompt, forType: .string)
    mine.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
    board.clearContents()
    board.writeObjects([mine])
    let count = board.changeCount
    press(9, .maskCommand)
    let pasted: Bool? = until(4) { read(field.element).value.contains(token) ? true : nil }
    if board.changeCount == count { board.clearContents(); if !kept.isEmpty { board.writeObjects(kept) } }
    guard pasted == true else { finish("unsure", "貼れたか分からない") }
    // 貼った後も元の文が残っていれば、書きかけだった。貼った分を取り消して、送らない。
    if !text.isEmpty, read(field.element).value.replacingOccurrences(of: prompt, with: "").contains(text) {
        press(6, .maskCommand)
        finish("busy", "書きかけがあった")
    }
    submit(field.element)
default: finish("failed", "知らない頼み")
}
