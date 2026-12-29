import AppKit
import ClaudeMailCore
import SwiftUI

/// 返信欄の入力部分。Claude が書いたままの文に、黄色を付ける。
struct DraftEditor: NSViewRepresentable {
    @Binding var draft: Draft

    func makeCoordinator() -> Coordinator { Coordinator(draft: $draft) }

    func makeNSView(context: Context) -> NSScrollView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)

        let view = NSTextView(frame: .zero, textContainer: container)
        view.isRichText = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = .width
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.textContainerInset = NSSize(width: 11, height: 12)
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.setAccessibilityLabel("返信の本文")
        view.delegate = context.coordinator
        storage.delegate = context.coordinator
        context.coordinator.view = view

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.documentView = view
        context.coordinator.load(draft)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.binding = $draft
        if draft != coordinator.synced { coordinator.load(draft) }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate, @preconcurrency NSTextStorageDelegate {
        weak var view: NSTextView?
        var binding: Binding<Draft>
        /// 画面の外と最後に合わせた内容。変換中の入力を消さないよう、これと違うときだけ読み込み直す。
        private(set) var synced = Draft()
        private var current = Draft()
        private var loading = false

        init(draft: Binding<Draft>) { binding = draft }

        private static let attributes: [NSAttributedString.Key: Any] = {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 7
            return [.font: NSFont.systemFont(ofSize: 15), .paragraphStyle: paragraph, .foregroundColor: NSColor(Theme.ink)]
        }()

        func load(_ draft: Draft) {
            guard let view, let storage = view.textStorage else { return }
            loading = true
            storage.setAttributedString(NSAttributedString(string: draft.text, attributes: Self.attributes))
            view.typingAttributes = Self.attributes
            view.undoManager?.removeAllActions(withTarget: storage)
            loading = false
            current = draft
            synced = draft
            highlight()
        }

        func textStorage(_ storage: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions,
                         range: NSRange, changeInLength delta: Int) {
            guard !loading, mask.contains(.editedCharacters) else { return }
            current.edit(newText: storage.string, edited: range, delta: delta)
        }

        func textDidChange(_ notification: Notification) {
            view?.typingAttributes = Self.attributes
            highlight()
            synced = current
            binding.wrappedValue = current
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
