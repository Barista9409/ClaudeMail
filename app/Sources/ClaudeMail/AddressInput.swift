import AppKit
import ClaudeMailCore
import SwiftUI

/// 宛先の欄。打ちかけの文字に合う相手を、下に並べる。
struct AddressInput: View {
    @EnvironmentObject var model: AppModel
    var title: String
    @Binding var text: String
    /// 値が増えるたびに、この欄へ移る。
    var focus = 0
    @State private var typing = false
    @State private var index = 0

    private var found: [ContactBook.Suggestion] { typing ? model.contacts.suggest(text) : [] }

    var body: some View {
        let found = self.found
        AddressField(title: title, focus: focus, text: Binding(get: { text }, set: { text = $0; typing = true; index = 0 })) { command in
            guard !found.isEmpty else { return false }
            switch command {
            case #selector(NSResponder.moveDown(_:)): index = min(index + 1, found.count - 1)
            case #selector(NSResponder.moveUp(_:)): index = max(index - 1, 0)
            case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)): choose(found[min(index, found.count - 1)])
            case #selector(NSResponder.cancelOperation(_:)): typing = false
            default: return false
            }
            return true
        } ended: { typing = false }
        .frame(height: 20)
        .overlay(alignment: .topLeading) {
            if !found.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(found.enumerated()), id: \.element.id) { i, s in
                        HStack(spacing: 8) {
                            if !s.address.name.isEmpty { Text(s.address.name).fontWeight(.semibold) }
                            Text(s.address.email).foregroundStyle(s.address.name.isEmpty ? Theme.ink : Theme.sub)
                        }
                        .lineLimit(1).padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                        .background(i == index ? Theme.selected : Color.white).contentShape(Rectangle())
                        .onHover { if $0 { index = i } }
                        .onTapGesture { choose(s) }
                        .accessibilityElement(children: .combine).accessibilityAddTraits(i == index ? [.isButton, .isSelected] : .isButton)
                    }
                }
                .font(.system(size: 13)).frame(width: 380)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
                .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
                .offset(y: 26)
            }
        }
    }

    private func choose(_ s: ContactBook.Suggestion) {
        text = s.completion
        typing = false
    }
}

private struct AddressField: NSViewRepresentable {
    var title: String
    var focus: Int
    @Binding var text: String
    /// 矢印、Enter、Tab、Esc を先に受け取る。使ったら true。
    var command: (Selector) -> Bool
    var ended: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.textColor = NSColor(Theme.ink)
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.setAccessibilityLabel(title)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        field.stringValue = text
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if focus > context.coordinator.focused {
            context.coordinator.focused = focus
            DispatchQueue.main.async { field.window?.makeFirstResponder(field) }
        }
        guard field.stringValue != text else { return }
        if let editor = field.currentEditor() as? NSTextView {
            guard !editor.hasMarkedText() else { return }
            editor.string = text
            editor.setSelectedRange(NSRange(location: text.utf16.count, length: 0))
        }
        field.stringValue = text
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: AddressField
        var focused = 0
        init(_ parent: AddressField) { self.parent = parent }

        func controlTextDidChange(_ note: Notification) {
            if let field = note.object as? NSTextField { parent.text = field.stringValue }
        }
        func controlTextDidEndEditing(_ note: Notification) { parent.ended() }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool { parent.command(selector) }
    }
}
