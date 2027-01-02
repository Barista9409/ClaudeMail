import XCTest
@testable import ClaudeMailCore

final class DraftTests: XCTestCase {
    private func highlighted(_ d: Draft) -> [String] { d.claudeRanges.map { (d.text as NSString).substring(with: $0) } }

    private func typed(_ d: Draft, replace target: String, with new: String) -> Draft {
        var d = d
        let old = d.text as NSString
        let range = old.range(of: target)
        let length = (new as NSString).length
        d.edit(newText: old.replacingCharacters(in: range, with: new),
               edited: NSRange(location: range.location, length: length), delta: length - range.length)
        return d
    }

    func testEditedParagraphLosesHighlight() {
        var d = Draft()
        d.insertFromClaude("高橋様\n1月22日でお願いします。\n家具は済ませます😀。\nよろしく。\n")
        XCTAssertFalse(d.hasHumanText)
        d = typed(d, replace: "済ませ", with: "前日までに動かし")
        XCTAssertEqual(highlighted(d), ["高橋様\n1月22日でお願いします。\n", "よろしく。"])
        XCTAssertTrue(d.hasHumanText)
    }

    func testAddingNewlineKeepsHighlight() {
        var d = Draft()
        d.insertFromClaude("一行目\n二行目")
        d.edit(newText: "一行目\n\n二行目", edited: NSRange(location: 3, length: 1), delta: 1)
        XCTAssertEqual(highlighted(d), ["一行目", "\n二行目"])
        XCTAssertFalse(d.hasHumanText)
    }

    func testDeleteAllThenType() {
        var d = Draft()
        d.insertFromClaude("消す文")
        d.edit(newText: "", edited: NSRange(location: 0, length: 0), delta: -3)
        XCTAssertEqual(d.claudeRanges, [])
        XCTAssertFalse(d.hasHumanText)
        d.edit(newText: "自分", edited: NSRange(location: 0, length: 2), delta: 2)
        XCTAssertTrue(d.hasHumanText)
    }

    func testRestore() {
        var d = Draft(text: "自分の文")
        d.insertFromClaude("Claude の文")
        XCTAssertTrue(d.canRestore)
        d.restore()
        XCTAssertEqual(d.text, "自分の文")
        XCTAssertFalse(d.canRestore)
    }
}

func sample(_ body: String = "本文", id: String = "1") -> MailThread {
    MailThread(account: "me@example.com", threadID: id, historyID: "1", snippet: "", messages: [
        MailMessage(id: "m\(id)", from: MailAddress(name: "A", email: "a@example.com"), to: "me@example.com, \"田中, 花\" <b@example.com>", cc: "", bcc: "", replyTo: "",
                    subject: "件名", date: Date(timeIntervalSince1970: 0), labels: ["INBOX"], messageID: "<x@example.com>", references: "", text: body, html: nil, attachments: [], inlineImages: []),
    ])
}

final class HandoffTests: XCTestCase {
    func testExpiryAndSeparation() {
        var h = Handoffs()
        let start = Date()
        let (one, two) = (ThreadKey(account: "x", id: "a"), ThreadKey(account: "y", id: "a"))
        let a = h.issue(one, now: start)
        let b = h.issue(two, now: start)
        XCTAssertEqual(h.thread(for: a.lowercased(), now: start), one)
        XCTAssertEqual(h.thread(for: b, now: start), two)
        XCTAssertNil(h.thread(for: "XXXXXXXX", now: start))
        XCTAssertNil(h.thread(for: a, now: start.addingTimeInterval(Handoffs.lifetime + 1)))
    }
}

final class RequestTests: XCTestCase {
    private let thread = sample(String(repeating: "あ", count: 20_000))

    func testLinkRoundTrip() {
        let prompt = "日程 & 費用=#1? +α"
        let items = URLComponents(url: ClaudeRequest.link(prompt: prompt), resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(items?.first?.value, prompt)
    }

    func testContinuesOnlyTheSameMail() {
        let (a, b, now) = (ThreadKey(account: "x", id: "a"), ThreadKey(account: "x", id: "b"), Date())
        var h = Handoffs()
        let id = h.issue(a, now: now)
        XCTAssertNil(h.continued(a, now: now), "Claude が読むまでは、続きにしない")
        h.didRead(id)
        XCTAssertEqual(h.continued(a, now: now.addingTimeInterval(1_000)), id)
        XCTAssertEqual(h.continued(a, now: now.addingTimeInterval(2_500)), id, "頼むたびに期限が延びる")
        XCTAssertNil(h.continued(b, now: now))
        _ = h.issue(b, now: now)
        XCTAssertNil(h.continued(a, now: now), "別のメールを渡したら、新しいチャットに戻る")
        h.didRead(id)
        XCTAssertNil(h.continued(a, now: now.addingTimeInterval(9_000)))
    }

    func testButtonsAskBeforeActing() {
        XCTAssertEqual(ClaudeRequest.buttons.map(\.title), ["日程登録", "返信案", "内容確認", "メモを保存"])
        XCTAssertTrue(ClaudeRequest.schedule.prompt(handoffID: "A").contains("私が選ぶまで登録しないで"))
        XCTAssertTrue(ClaudeRequest.memo.prompt(handoffID: "A").contains("よいと言ってから保存"))
        XCTAssertTrue(ClaudeRequest.reply.prompt(handoffID: "A").contains("断る案"))
        XCTAssertFalse(ClaudeRequest.reply.prompt(handoffID: "A", wish: "22日で").contains("断る案"))
    }

    func testWish() {
        XCTAssertEqual(ClaudeRequest.reply.prompt(handoffID: "X", wish: " 22日で\n").components(separatedBy: "\n").last, "伝えたいこと：22日で")
        XCTAssertTrue(ClaudeRequest.rewrite.prompt(handoffID: "X").hasSuffix("直したい点："))
        // 下書きは、いつも Claude の画面に出す。切ったときは、返信欄に入れない。下書きに関わらない頼み方は変わらない。
        for request in [ClaudeRequest.reply, .rewrite, .free, .compose] {
            for wish in ["", "短く"] {
                let here = request.prompt(handoffID: "X", wish: wish, fill: false)
                XCTAssertTrue(request.prompt(handoffID: "X", wish: wish).contains("この画面に見せてから入れて"))
                XCTAssertTrue(here.contains("この画面に見せて") && here.contains("受け渡し番号 X"), here)
                XCTAssertEqual(here.components(separatedBy: "返信欄に入れて").count, 2, here)
            }
        }
        for request in [ClaudeRequest.schedule, .check, .memo] { XCTAssertEqual(request.prompt(handoffID: "X", fill: false), request.prompt(handoffID: "X")) }
        for request in ClaudeRequest.allCases {
            let inline = request.inlinePrompt(thread: thread, draft: "今の文", wish: "短く").text
            XCTAssertFalse(inline.contains("ClaudeMail"), inline)
            XCTAssertFalse(inline.prefix(200).contains("返信欄"), inline)
            XCTAssertTrue(inline.contains("短く"))
        }
    }

    func testInlineIsCutAndSaysSo() {
        let r = ClaudeRequest.reply.inlinePrompt(thread: thread, draft: "")
        XCTAssertTrue(r.truncated)
        XCTAssertLessThan(r.text.count, 14_000)
        XCTAssertFalse(r.text.contains("ClaudeMail"))
    }
}

private struct FakeBackend: BridgeBackend {
    func readMail(handoffID: String) throws -> ReadMailResult {
        guard handoffID == "GOOD" else { throw BridgeError.unknownHandoff }
        return ReadMailResult(thread: sample(), knowledge: "メモ", draft: "")
    }
    func writeReplyDraft(handoffID: String, body: String) throws -> WriteStatus { .inserted }
}

final class BridgeTests: XCTestCase {
    private func ask(_ json: String) throws -> [String: Any] {
        let data = BridgeRouter.reply(to: Data(json.utf8), token: "t", backend: FakeBackend())
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testRouter() throws {
        XCTAssertEqual(try ask(#"{"token":"t","method":"read_mail","params":{"handoff_id":"GOOD"}}"#)["ok"] as? Bool, true)
        for bad in [#"{"token":"x","method":"read_mail","params":{"handoff_id":"GOOD"}}"#,
                    #"{"token":"t","method":"read_mail","params":{"handoff_id":"BAD"}}"#,
                    #"{"token":"t","method":"send","params":{"handoff_id":"GOOD"}}"#,
                    #"{"token":"t","method":"write_reply_draft","params":{"handoff_id":"GOOD","body":" "}}"#,
                    "こわれた"] {
            XCTAssertEqual(try ask(bad)["ok"] as? Bool, false, bad)
        }
    }

    /// 本物の拡張機能（Node.js）から、本物の窓口につなぐ。
    func testExtensionOverSocket() throws {
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../extension/test/bridge-check.mjs").standardized
        let dir = URL(fileURLWithPath: "/tmp/cm-\(UUID().uuidString.prefix(8))")
        defer { try? FileManager.default.removeItem(at: dir) }
        let server = try BridgeServer(directory: dir) { BridgeRouter.reply(to: $0, token: $1, backend: FakeBackend()) }
        defer { server.stop() }
        let mode = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent("bridge-token").path)[.posixPermissions]
        XCTAssertEqual(mode as? Int, 0o600)
        let node = Process()
        node.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        node.arguments = ["node", script.path]
        node.environment = ProcessInfo.processInfo.environment.merging(["CLAUDEMAIL_DIR": dir.path]) { $1 }
        try node.run()
        node.waitUntilExit()
        XCTAssertEqual(node.terminationStatus, 0)
    }
}
