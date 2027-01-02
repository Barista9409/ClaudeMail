import AppKit
import ClaudeMailCore
import SwiftUI

/// メールを 1 通だけ開いた窓。
struct MailWindow: View {
    @EnvironmentObject var model: AppModel
    var key: ThreadKey

    var body: some View {
        Group {
            if let thread = model.full[key] { Reader(thread: thread) } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .frame(minWidth: 560, minHeight: 460)
        .navigationTitle(model.full[key]?.subject ?? "メール")
        .windowLook()
        .background(WindowTag { model.opened(key, in: $0) })
    }
}

/// カレンダーだけの窓。
struct CalendarWindow: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        CalendarView(calendar: model.calendar, alone: true)
            .frame(minWidth: 760, minHeight: 520)
            .windowLook()
            .background(WindowTag { model.openedCalendar(in: $0) })
    }
}

extension View {
    fileprivate func windowLook() -> some View {
        overlay(alignment: .bottomLeading) { ToastView() }.foregroundStyle(Theme.ink).background(Color.white).preferredColorScheme(.light)
    }
}

/// 中身が載っている窓を知らせる。閉じた窓が使い回されることもあるので、前に出たときにも知らせる。
private struct WindowTag: NSViewRepresentable {
    var found: @MainActor (NSWindow) -> Void

    func makeNSView(context: Context) -> Tag { Tag(found) }
    func updateNSView(_ view: Tag, context: Context) { view.found = found }

    final class Tag: NSView {
        var found: @MainActor (NSWindow) -> Void
        init(_ found: @escaping @MainActor (NSWindow) -> Void) { self.found = found; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard let window else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(tell), name: NSWindow.didBecomeKeyNotification, object: window)
            DispatchQueue.main.async { [weak self] in self?.tell() }
        }
        @objc private func tell() { if let window, window.isVisible { found(window) } }
    }
}
