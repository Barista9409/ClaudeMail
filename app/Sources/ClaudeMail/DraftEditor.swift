import AppKit
import ClaudeMailCore
import SwiftUI
import UniformTypeIdentifiers

/// 書式のボタンから、本文の入力部分を動かすためのつなぎ。
@MainActor
final class EditorHandle: ObservableObject {
    fileprivate(set) weak var coordinator: DraftEditor.Coordinator?
    @Published fileprivate(set) var bold = false

    func toggleBold() { coordinator?.toggleBold() }
    func color(_ hex: String?) { coordinator?.apply { $0.color = hex } }
    func link() { coordinator?.link() }
    func focus() {
        guard let view = coordinator?.view else { return }
        view.window?.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: 0, length: 0))
    }
    func pickImages() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { coordinator?.add(files: panel.urls) }
    }
    func add(image: NSImage) { coordinator?.add(image) }
}

/// 返信欄の入力部分。Claude が書いたままの文に、黄色を付ける。
struct DraftEditor: NSViewRepresentable {
    @Binding var draft: Draft
    var handle: EditorHandle
    /// 本文に置けないファイルは、添付にする。
    var attach: ([URL]) -> Void
    /// ファイルを本文の上まで引っぱってきているか。
    var hover: (Bool) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(draft: $draft, handle: handle) }

    func makeNSView(context: Context) -> NSScrollView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)

        let view = EditorView(frame: .zero, textContainer: container)
        view.owner = context.coordinator
        view.isRichText = true
        view.importsGraphics = false
        view.usesFontPanel = false
        view.usesInspectorBar = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = .width
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.textContainerInset = NSSize(width: 11, height: 12)
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.linkTextAttributes = [.foregroundColor: NSColor(Theme.accent), .underlineStyle: NSUnderlineStyle.single.rawValue, .cursor: NSCursor.pointingHand]
        view.setAccessibilityLabel("本文")
        view.delegate = context.coordinator
        storage.delegate = context.coordinator
        context.coordinator.view = view
        context.coordinator.attach = attach
        context.coordinator.hover = hover
        handle.coordinator = context.coordinator

        let scroll = EditorScroll()
        // 背景を塗らないと、文が短くなったときに、消した行の跡が残る。
        scroll.drawsBackground = true
        scroll.backgroundColor = .white
        scroll.hasVerticalScroller = true
        scroll.documentView = view
        context.coordinator.load(draft)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.binding = $draft
        coordinator.attach = attach
        coordinator.hover = hover
        if draft != coordinator.synced { coordinator.load(draft) }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate, @preconcurrency NSTextStorageDelegate {
        weak var view: NSTextView?
        var binding: Binding<Draft>
        var attach: ([URL]) -> Void = { _ in }
        var hover: (Bool) -> Void = { _ in }
        private let handle: EditorHandle
        /// 画面の外と最後に合わせた内容。変換中の入力を消さないよう、これと違うときだけ読み込み直す。
        private(set) var synced = Draft()
        private var current = Draft()
        private var loading = false

        init(draft: Binding<Draft>, handle: EditorHandle) { binding = draft; self.handle = handle }

        // MARK: 飾りと、画面の属性の行き来

        private static let base: [NSAttributedString.Key: Any] = {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 7
            return [.font: NSFont.systemFont(ofSize: 15), .paragraphStyle: paragraph, .foregroundColor: NSColor(Theme.ink)]
        }()

        private static func attributes(_ s: DraftStyle) -> [NSAttributedString.Key: Any] {
            var a = base
            if s.bold { a[.draftBold] = true; a[.font] = NSFont.boldSystemFont(ofSize: 15) }
            if s.italic { a[.draftItalic] = true; a[.obliqueness] = 0.2 }
            if s.underline { a[.draftUnderline] = true; a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            if let c = s.color { a[.draftColor] = c; a[.foregroundColor] = NSColor(Color(css: c)) }
            if let l = s.link { a[.link] = l }
            return a
        }
        private static func style(_ a: [NSAttributedString.Key: Any], _ range: NSRange = NSRange()) -> DraftStyle {
            DraftStyle(range: range, bold: a[.draftBold] != nil, italic: a[.draftItalic] != nil, underline: a[.draftUnderline] != nil,
                       color: a[.draftColor] as? String, link: a[.link] as? String ?? (a[.link] as? URL)?.absoluteString)
        }

        private func decorate() {
            guard let storage = view?.textStorage else { return }
            var styles: [DraftStyle] = [], images: [String: DraftImage] = [:]
            storage.enumerateAttributes(in: NSRange(location: 0, length: storage.length)) { a, range, _ in
                if let picture = a[.attachment] as? Picture {
                    images[picture.id] = picture.source
                    for i in range.location..<range.upperBound { styles.append(DraftStyle(range: NSRange(location: i, length: 1), image: picture.id)) }
                    return
                }
                var new = Self.style(a, range)
                guard !new.isPlain else { return }
                // 文字の種類で区切れるので、同じ飾りが続くところはつなぐ。
                if var last = styles.last, last.range.upperBound == range.location {
                    let whole = NSRange(location: last.range.location, length: last.range.length + range.length)
                    last.range = range
                    if last == new { new.range = whole; styles.removeLast() }
                }
                styles.append(new)
            }
            current.decorate(styles, images: images)
        }

        func load(_ draft: Draft) {
            guard let view, let storage = view.textStorage else { return }
            let text = NSMutableAttributedString(string: draft.text, attributes: Self.base)
            for s in draft.styles where s.range.upperBound <= text.length {
                if let id = s.image, let source = draft.images[id] { text.addAttribute(.attachment, value: Picture(id: id, source: source), range: s.range) }
                else { text.setAttributes(Self.attributes(s), range: s.range) }
            }
            loading = true
            storage.setAttributedString(text)
            view.typingAttributes = Self.base
            view.undoManager?.removeAllActions(withTarget: storage)
            loading = false
            current = draft
            synced = draft
            highlight()
        }

        // MARK: 書式

        func toggleBold() {
            guard let view, let storage = view.textStorage else { return }
            let range = view.selectedRange()
            var on = view.typingAttributes[.draftBold] != nil
            if range.length > 0 {
                on = true
                storage.enumerateAttribute(.draftBold, in: range) { value, _, _ in if value == nil { on = false } }
            }
            apply { $0.bold = !on }
        }

        func apply(_ change: (inout DraftStyle) -> Void) {
            guard let view, let storage = view.textStorage else { return }
            view.window?.makeFirstResponder(view)
            let range = view.selectedRange()
            if range.length == 0 {
                var s = Self.style(view.typingAttributes)
                change(&s)
                view.typingAttributes = Self.attributes(s)
                tellBold()
                return
            }
            guard view.shouldChangeText(in: range, replacementString: nil) else { return }
            var parts: [DraftStyle] = []
            storage.enumerateAttributes(in: range) { a, r, _ in if a[.attachment] == nil { parts.append(Self.style(a, r)) } }
            storage.beginEditing()
            for var s in parts { change(&s); storage.setAttributes(Self.attributes(s), range: s.range) }
            storage.endEditing()
            view.didChangeText()
            tellBold()
        }

        func link() {
            guard let view, let storage = view.textStorage else { return }
            var range = view.selectedRange()
            var old = ""
            if range.location < storage.length {
                var whole = NSRange()
                let a = storage.attributes(at: range.location, longestEffectiveRange: &whole, in: NSRange(location: 0, length: storage.length))
                if let l = Self.style(a).link {
                    old = l
                    if range.length == 0 { range = whole }
                }
            }
            guard var url = Ask.text("リンク", old.isEmpty ? "開くページのアドレスを入れてください。" : "空にすると、リンクを外します。", value: old, button: "決める", mayBeEmpty: !old.isEmpty) else { return }
            if !url.isEmpty, URL(string: url)?.scheme == nil { url = (url.contains("@") ? "mailto:" : "https://") + url }
            guard url.isEmpty || RichText.isLink(url) else { NSSound.beep(); return }
            if range.length == 0 {
                put(NSAttributedString(string: url, attributes: Self.attributes(DraftStyle(range: NSRange(), link: url))))
            } else {
                view.setSelectedRange(range)
                apply { $0.link = url.isEmpty ? nil : url }
            }
        }

        // MARK: 画像

        func add(_ image: NSImage) {
            guard let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
            add(DraftImage(type: "image/png", data: png))
        }
        /// 画像は本文に置き、ほかのファイルは添付にする。
        func add(files: [URL]) {
            var others: [URL] = []
            for url in files {
                guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image), let data = try? Data(contentsOf: url) else { others.append(url); continue }
                if [.png, .jpeg, .gif].contains(type), let mime = type.preferredMIMEType { add(DraftImage(type: mime, data: data)) }
                // HEIC などは、相手の環境で見えないことがあるので JPEG にする。
                else if let jpeg = NSBitmapImageRep(data: data)?.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) { add(DraftImage(type: "image/jpeg", data: jpeg)) }
                else { others.append(url) }
            }
            if !others.isEmpty { attach(others) }
        }
        private func add(_ source: DraftImage) {
            let text = NSMutableAttributedString(attachment: Picture(id: "\(UUID().uuidString.lowercased())@claudemail", source: source))
            text.addAttributes(Self.base, range: NSRange(location: 0, length: text.length))
            put(text)
        }
        private func put(_ text: NSAttributedString) {
            guard let view, let storage = view.textStorage else { return }
            let range = view.selectedRange()
            guard view.shouldChangeText(in: range, replacementString: text.string) else { return }
            storage.replaceCharacters(in: range, with: text)
            view.setSelectedRange(NSRange(location: range.location + text.length, length: 0))
            view.typingAttributes = Self.base
            view.didChangeText()
        }

        // MARK: 入力

        func textStorage(_ storage: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions,
                         range: NSRange, changeInLength delta: Int) {
            guard !loading, mask.contains(.editedCharacters) else { return }
            current.edit(newText: storage.string, edited: range, delta: delta)
        }

        /// リンクや画像の続きに打った字へ、その飾りを広げない。
        func textView(_ view: NSTextView, shouldChangeTypingAttributes old: [String: Any], toAttributes new: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
            var s = Self.style(new)
            s.link = nil
            return Self.attributes(s)
        }

        func textViewDidChangeSelection(_ notification: Notification) { tellBold() }

        func textDidChange(_ notification: Notification) {
            decorate()
            highlight()
            synced = current
            binding.wrappedValue = current
        }

        private func tellBold() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let view = self.view else { return }
                let range = view.selectedRange()
                let on = range.length > 0 && range.location < (view.textStorage?.length ?? 0)
                    ? view.textStorage?.attribute(.draftBold, at: range.location, effectiveRange: nil) != nil : view.typingAttributes[.draftBold] != nil
                if self.handle.bold != on { self.handle.bold = on }
            }
        }

        private func highlight() {
            guard let layout = view?.layoutManager, let storage = view?.textStorage else { return }
            let text = storage.string as NSString
            let length = text.length
            layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: length))
            for range in current.claudeRanges where range.upperBound <= length {
                // 改行まで塗ると行の右端まで黄色になるので、文字のある所だけにする。
                text.enumerateSubstrings(in: range, options: [.byLines, .substringNotRequired]) { _, line, _, _ in
                    guard line.length > 0 else { return }
                    layout.addTemporaryAttribute(.backgroundColor, value: NSColor(Theme.marker), forCharacterRange: line)
                }
            }
        }
    }
}

private extension NSAttributedString.Key {
    static let draftBold = Self("ClaudeMail.bold")
    static let draftItalic = Self("ClaudeMail.italic")
    static let draftUnderline = Self("ClaudeMail.underline")
    static let draftColor = Self("ClaudeMail.color")
}

/// 本文に置いた画像。欄に収まる大きさで見せ、送るのは元の大きさ。
private final class Picture: NSTextAttachment {
    let id: String
    let source: DraftImage

    init(id: String, source: DraftImage) {
        self.id = id
        self.source = source
        super.init(data: nil, ofType: nil)
        guard let picture = NSImage(data: source.data), picture.size.width > 0, picture.size.height > 0 else { return }
        image = picture
        let scale = min(1, 360 / picture.size.width, 240 / picture.size.height)
        bounds = CGRect(x: 0, y: 0, width: picture.size.width * scale, height: picture.size.height * scale)
    }
    required init?(coder: NSCoder) { nil }
}

/// 文が短くても、入力部分を欄の下まで広げる。余白を押しても書き始められる。
private final class EditorScroll: NSScrollView {
    override func tile() {
        super.tile()
        guard let view = documentView as? NSTextView, view.minSize.height != contentSize.height else { return }
        view.minSize = NSSize(width: 0, height: contentSize.height)
        view.sizeToFit()
    }
}

/// 文は飾りなしで、画像はそのまま貼り付ける。
private final class EditorView: NSTextView {
    weak var owner: DraftEditor.Coordinator?

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.fileURL, .string, .png, .tiff] }

    override func readSelection(from board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        switch type {
        case .fileURL:
            guard let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else { return false }
            owner?.add(files: urls)
            return true
        case .png, .tiff:
            guard let image = NSImage(pasteboard: board) else { return false }
            owner?.add(image)
            return true
        default:
            return super.readSelection(from: board, type: type)
        }
    }

    // 引っぱってきたファイルは、写真も含めて添付にする。本文に写真を入れるのは、貼り付けか、写真のボタンで。
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { super.acceptableDragTypes + [.fileURL] }
    private func files(_ info: NSDraggingInfo) -> [URL] {
        info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !files(sender).isEmpty else { return super.draggingEntered(sender) }
        owner?.hover(true)
        return .copy
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { files(sender).isEmpty ? super.draggingUpdated(sender) : .copy }
    override func draggingExited(_ sender: NSDraggingInfo?) { owner?.hover(false); super.draggingExited(sender) }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { !files(sender).isEmpty || super.prepareForDragOperation(sender) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = files(sender)
        guard !urls.isEmpty else { return super.performDragOperation(sender) }
        owner?.hover(false)
        owner?.attach(urls)
        return true
    }
    override func concludeDragOperation(_ sender: NSDraggingInfo?) { if sender.map({ files($0).isEmpty }) != false { super.concludeDragOperation(sender) } }

    /// Esc で欄を抜け、キー操作に戻る。
    override func cancelOperation(_ sender: Any?) { window?.makeFirstResponder(nil) }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command {
            switch event.charactersIgnoringModifiers {
            case "b": owner?.toggleBold(); return true
            case "k": owner?.link(); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}
