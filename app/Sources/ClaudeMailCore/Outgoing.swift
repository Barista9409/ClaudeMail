import Foundation

public struct OutgoingFile: Equatable, Identifiable {
    public var id = UUID()
    public var name: String
    public var type: String
    public var data: Data
    public init(name: String, type: String, data: Data) { self.name = name; self.type = type; self.data = data }
}

/// 書いている途中のメール 1 通。
public struct Outgoing: Equatable {
    public enum Kind { case new, reply, replyAll, forward }
    public var account: String
    public private(set) var kind = Kind.new
    public var to = ""
    public var cc = ""
    public var bcc = ""
    public var subject = ""
    public var draft = Draft()
    public var files: [OutgoingFile] = []
    public var quote = ""
    /// 元のメールの、見た目を保ったままの形。
    public var quoteHTML = ""
    /// 元のメールの本文に置かれた画像。
    public var quoteImages: [String: DraftImage] = [:]
    public var includeQuote = true
    /// 送るときに付ける署名（HTML）。
    public var signature = ""
    public var includeSignature = true
    public var inReplyTo = ""
    public var references = ""
    public var threadID: String?

    public init(account: String) { self.account = account }

    public init(_ kind: Kind, to message: MailMessage, in thread: MailThread) {
        account = thread.account
        self.kind = kind
        let mine = message.from.email.lowercased() == account.lowercased()
        let sender = mine ? message.to : (message.replyTo.isEmpty ? message.from.full : message.replyTo)
        switch kind {
        case .new: break
        case .reply: to = sender
        case .replyAll:
            to = sender
            var seen = Set(MailAddress.parse(sender).map { $0.email.lowercased() } + [account.lowercased()])
            cc = MailAddress.parse(mine ? message.cc : [message.to, message.cc].filter { !$0.isEmpty }.joined(separator: ", "))
                .filter { seen.insert($0.email.lowercased()).inserted }.map(\.full).joined(separator: ", ")
        case .forward: break
        }
        let when = Self.dateText(message.date)
        if kind == .forward {
            subject = Self.prefixed("Fwd", message.subject)
            quote = "---------- 転送メッセージ ----------\n差出人: \(message.from.full)\n日時: \(when)\n件名: \(message.subject)\n宛先: \(message.to)\n\n\(message.text)"
            let head = quote.components(separatedBy: "\n\n")[0]
            quoteHTML = "<div>\(RichText.html(head))</div><br>\(Self.inner(message))"
        } else {
            subject = Self.prefixed("Re", message.subject)
            quote = "\(when) \(message.from.full):\n" + message.text.components(separatedBy: "\n").map { $0.isEmpty ? ">" : "> \($0)" }.joined(separator: "\n")
            quoteHTML = "<div>\(RichText.html("\(when) \(message.from.full):"))</div><blockquote style=\"margin:0 0 0 .8ex;border-left:1px solid #ccc;padding-left:1ex\">\(Self.inner(message))</blockquote>"
            threadID = thread.threadID
            inReplyTo = message.messageID
            references = [message.references, message.messageID].filter { !$0.isEmpty }.joined(separator: " ")
        }
    }

    private static let mark = "<div class=\"gmail_quote\""
    /// ほかのメールの中に入れられる形の本文。
    private static func inner(_ message: MailMessage) -> String {
        guard let html = message.html else { return RichText.html(message.text) }
        return html.replacingOccurrences(of: #"(?is)<!--.*?-->|<script\b.*?</script>|<title\b.*?</title>|<!doctype[^>]*>|</?(html|head|body|meta|base|link)\b[^>]*>"#, with: "", options: .regularExpression)
    }
    /// 元のメールの本文に置かれた画像のうち、付けて送るもの。
    public static func quotedImages(_ message: MailMessage) -> [InlineImage] {
        message.inlineImages.filter { message.html?.contains("cid:\($0.contentID)") == true }
    }

    /// 書いた文と添付を残したまま、宛先の選び方を変える。
    public mutating func turn(_ kind: Kind, to message: MailMessage, in thread: MailThread) {
        let new = Outgoing(kind, to: message, in: thread)
        (self.kind, to, cc) = (kind, new.to, new.cc)
    }
    /// 「全員に返信」にすると増える相手の数。
    public static func others(_ message: MailMessage, in thread: MailThread) -> Int { MailAddress.parse(Outgoing(.replyAll, to: message, in: thread).cc).count }

    /// Gmail に保存してある下書きの続き。添付は呼び出し側で入れる。
    public init(resuming message: MailMessage, in thread: MailThread) {
        account = thread.account
        to = message.to
        cc = message.cc
        bcc = message.bcc
        subject = message.subject
        if let html = message.html {
            // 元のメールは、書いた文と分けて持つ。
            let cut = html.range(of: Self.mark) ?? html.range(of: #"<div class="[^"]*gmail_quote"#, options: .regularExpression)
            let (text, styles) = RichText.parse(cut.map { String(html[..<$0.lowerBound]) } ?? html)
            if let cut {
                let rest = html[cut.lowerBound...]
                quoteHTML = rest.firstIndex(of: ">").map { String(rest[rest.index(after: $0)...]) } ?? ""
                if quoteHTML.hasSuffix("</div>") { quoteHTML.removeLast(6) }
                quote = HTMLText.plain(quoteHTML)
            }
            draft = Draft(text: text, styles: styles)
            // Gmail の画面で書いた下書きには、もう署名が入っている。
            includeSignature = !html.contains("gmail_signature")
        } else { draft = Draft(text: message.text) }
        threadID = thread.messages.count > 1 ? thread.threadID : nil
        kind = threadID != nil ? .reply : quote.isEmpty ? .new : .forward
        references = message.references
        inReplyTo = thread.latest?.messageID ?? ""
    }

    /// 本文も添付もない。
    public var isBlank: Bool { draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && files.isEmpty }
    /// 残しておくものが何もない。新しいメールの宛先と件名、転送の元のメールは、残す。
    public var isEmpty: Bool {
        switch kind {
        case .forward: false
        case .new: isBlank && [to, cc, bcc, subject].allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty }
        case .reply, .replyAll: isBlank
        }
    }
    /// Gmail の下書きに残す意味がある。本文も添付もないものと、「転送」を押しただけのものは残さない。
    public var isWorthSaving: Bool {
        guard kind == .forward else { return !isBlank }
        return !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !recipients.isEmpty
    }
    public var recipients: [MailAddress] { [to, cc, bcc].flatMap(MailAddress.parse) }

    /// 添付と画像の大きさ。
    public var weight: Int { files.reduce(0) { $0 + $1.data.count } + (Array(draft.images.values) + (includeQuote ? Array(quoteImages.values) : [])).reduce(0) { $0 + $1.data.count } }

    /// 送れない理由。なければ nil。
    public var problem: String? {
        if recipients.isEmpty { return "宛先を入れてください。" }
        if let bad = recipients.first(where: { !$0.isValid }) { return "宛先「\(bad.email)」を確かめてください。" }
        if weight > 18_000_000 { return "添付が大きすぎます。合わせて 18 MB までにしてください。" }
        return nil
    }

    public func mime(senderName: String, final: Bool) -> Data {
        let sign = final && includeSignature ? signature : ""
        // 下書きにも元のメールを入れておく。続きを別の端末で書いても、なくならない。
        let quoted = includeQuote ? quote : ""
        let body = [draft.plain, HTMLText.plain(sign), quoted].filter { !$0.isEmpty }.joined(separator: "\n\n")
        let rich = !draft.styles.isEmpty || sign.contains("<") || !quoted.isEmpty
        var head = ["From: \(MIME.addresses([MailAddress(name: senderName, email: account)]))"]
        for (name, value) in [("To", to), ("Cc", cc), ("Bcc", bcc)] {
            let list = MailAddress.parse(value)
            if !list.isEmpty { head.append("\(name): \(MIME.addresses(list))") }
        }
        head.append("Subject: \(MIME.words(subject))")
        if !inReplyTo.isEmpty { head.append("In-Reply-To: \(MIME.oneLine(inReplyTo))") }
        if !references.isEmpty { head.append("References: \(MIME.oneLine(references).split(separator: " ").joined(separator: "\r\n "))") }
        head.append("MIME-Version: 1.0")
        var text = MIME.text("plain", body)
        if rich {
            var html = "<div>" + RichText.html(draft.text, draft.styles) + "</div>"
            if !sign.isEmpty { html += "<br>\r\n<div>\(sign.contains("<") ? sign : RichText.html(sign))</div>" }
            if !quoted.isEmpty { html += "\(Self.mark) style=\"margin-top:1.5em\">\(quoteHTML.isEmpty ? RichText.html(quoted) : quoteHTML)</div>" }
            text = MIME.multipart("alternative", [text, MIME.text("html", html)])
            let images = draft.images.merging(quoted.isEmpty ? [:] : quoteImages) { a, _ in a }.sorted { $0.key < $1.key }.map { id, image in
                "Content-Type: \(MIME.type(image.type))\r\nContent-ID: <\(id)>\r\nContent-Disposition: inline\r\nContent-Transfer-Encoding: base64\r\n\r\n\(MIME.base64(image.data))\r\n"
            }
            if !images.isEmpty { text = MIME.multipart("related", [text] + images) }
        }
        guard !files.isEmpty else { return Data((head.joined(separator: "\r\n") + "\r\n" + text).utf8) }
        let parts = files.map { file in
            "Content-Type: \(MIME.type(file.type)); name=\"\(MIME.words(file.name))\"\r\n"
                + "Content-Disposition: attachment; filename*=UTF-8''\(Form.escape(MIME.oneLine(file.name)))\r\n"
                + "Content-Transfer-Encoding: base64\r\n\r\n\(MIME.base64(file.data))\r\n"
        }
        return Data((head.joined(separator: "\r\n") + "\r\n" + MIME.multipart("mixed", [text] + parts)).utf8)
    }

    private static func prefixed(_ mark: String, _ subject: String) -> String {
        subject.lowercased().hasPrefix(mark.lowercased() + ":") ? subject : "\(mark): \(subject)"
    }
    static func dateText(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "yyyy年M月d日(E) H:mm"
        return f.string(from: date)
    }
}

enum MIME {
    static func text(_ kind: String, _ body: String) -> String {
        let body = body.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n")
        return "Content-Type: text/\(kind); charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n\r\n\(base64(Data(body.utf8)))\r\n"
    }
    static func multipart(_ kind: String, _ parts: [String]) -> String {
        let mark = "cm-\(UUID().uuidString)"
        return "Content-Type: multipart/\(kind); boundary=\"\(mark)\"\r\n\r\n" + parts.map { "--\(mark)\r\n\($0)" }.joined() + "--\(mark)--\r\n"
    }
    static func type(_ s: String) -> String { s.range(of: "^[\\w.+-]+/[\\w.+-]+$", options: .regularExpression) == nil ? "application/octet-stream" : s }
    static func oneLine(_ text: String) -> String { text.components(separatedBy: .newlines).filter { !$0.isEmpty }.joined(separator: " ").replacingOccurrences(of: "\0", with: "") }

    /// 日本語の見出しを、決まりどおりの長さに区切って符号化する。
    static func words(_ text: String) -> String {
        let text = oneLine(text)
        if text.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value < 127 && $0 != "\"" && $0 != "\\" }), !text.contains("=?"), text.count < 70 { return text }
        var chunks: [String] = [], current = ""
        for c in text {
            if current.utf8.count + c.utf8.count > 42, !current.isEmpty { chunks.append(current); current = "" }
            current.append(c)
        }
        chunks.append(current)
        return chunks.map { "=?UTF-8?B?\(Data($0.utf8).base64EncodedString())?=" }.joined(separator: "\r\n ")
    }
    static func addresses(_ list: [MailAddress]) -> String {
        list.map { a in
            let email = oneLine(a.email).filter { $0 != "<" && $0 != ">" }
            if a.name.isEmpty { return email }
            let ascii = a.name.unicodeScalars.allSatisfy { $0.isASCII }
            return ascii ? oneLine(MailAddress(name: a.name, email: email).full) : "\(words(a.name)) <\(email)>"
        }.joined(separator: ",\r\n ")
    }
    static func base64(_ data: Data) -> String {
        data.base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed])
    }
}
