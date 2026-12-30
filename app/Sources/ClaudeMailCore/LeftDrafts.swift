import Foundation

/// Gmail に残っている下書きを、片づけてよいかで分ける。
public struct LeftDraft: Identifiable, Equatable {
    public enum Kind: CaseIterable { case answered, blank, unfinished }
    public var kind: Kind
    public var thread: ThreadKey
    public var message: MailMessage
    public var snippet: String
    public var id: String { message.id }

    /// やり取りの中の下書き。`thread` は本文まで読んだもの。
    public static func all(in thread: MailThread) -> [LeftDraft] {
        thread.messages.filter { $0.isDraft && !$0.labels.contains("TRASH") }.map { m in
            // 下書きを最後に直した後で、自分が返信している。後から書き足したものは、続きかもしれないので含めない。
            let answered = thread.messages.contains { !$0.isDraft && $0.labels.contains("SENT") && $0.date > m.date }
            let written = written(m)
            let blank = written.isEmpty && m.attachments.isEmpty && m.inlineImages.isEmpty
            return LeftDraft(kind: answered ? .answered : blank ? .blank : .unfinished, thread: thread.id, message: m, snippet: String(written.prefix(120)))
        }
    }

    /// 署名と元のメールを除いた、自分で書いた文。
    static func written(_ m: MailMessage) -> String {
        if let html = m.html {
            let cut = html.range(of: #"<[a-zA-Z]+ [^>]*gmail_(quote|signature)"#, options: .regularExpression)
            return HTMLText.plain(cut.map { String(html[..<$0.lowerBound]) } ?? html).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return m.text.components(separatedBy: .newlines).filter { line in
            !line.hasPrefix(">") && line.range(of: #"^(On .*wrote:|\d{4}年.*:)\s*$"#, options: .regularExpression) == nil
        }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
