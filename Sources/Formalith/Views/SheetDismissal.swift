import SwiftUI

extension Panel {
    var dismissal: SheetDismissal {
        switch self {
        case .drawing, .merge, .readingPath: SheetDismissal(.confirm)
        case .create, .edition, .annotation, .connect, .premises, .importFiles, .gather, .exchange: SheetDismissal(.editing)
        default: SheetDismissal()
        }
    }
}

extension EnvironmentValues {
    @Entry var confirmDiscard: Binding<Bool>?
}

private struct SheetBusy: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = nextValue() || value }
}

extension View {
    func blockSheetDismissal(_ busy: Bool) -> some View {
        interactiveDismissDisabled(busy).preference(key: SheetBusy.self, value: busy)
    }
}

struct SheetDismissal: ViewModifier {
    enum Protection { case none, editing, confirm }

    @Environment(\.dismiss) private var dismiss
    private let protection: Protection
    @State private var edited = false
    @State private var busy = false
    @State private var confirm = false

    init(_ protection: Protection = .none) { self.protection = protection }

    private var needsConfirmation: Bool { protection == .confirm || edited }

    func body(content: Self.Content) -> some View {
        content.environment(\.confirmDiscard, needsConfirmation ? $confirm : nil)
            .onPreferenceChange(SheetBusy.self) { busy = $0 }
            .background {
                SheetEvents(close: close, edited: {
                    if protection == .editing && !edited { edited = true }
                })
            }.alert("Discard unsaved changes?", isPresented: $confirm) {
                Button("Keep editing", role: .cancel) {}
                Button("Discard changes", role: .destructive) { if !busy { dismiss() } }
            }
    }

    private func close() {
        guard !busy else { return }
        if needsConfirmation { confirm = true }
        else { dismiss() }
    }
}

private struct SheetEvents: NSViewRepresentable {
    var close: () -> Void
    var edited: () -> Void

    func makeNSView(context: Context) -> EventView { EventView() }

    func updateNSView(_ view: EventView, context: Context) {
        view.close = close
        view.edited = edited
    }

    static func dismantleNSView(_ view: EventView, coordinator: ()) { view.stop() }

    final class EventView: NSView {
        var close: (() -> Void)?
        var edited: (() -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            stop()
            guard window != nil else { return }
            for name in [NSText.didChangeNotification, NSControl.textDidChangeNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(changed), name: name, object: nil)
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { [weak self] event in
                guard let self, let window, window.attachedSheet == nil, let source = event.window else { return event }
                if event.type == .keyDown {
                    guard source === window, event.keyCode == 53, event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                          (window.firstResponder as? NSTextView)?.hasMarkedText() != true else { return event }
                } else {
                    let parent = source === window.sheetParent
                    let backdrop = source === window && !bounds.contains(convert(event.locationInWindow, from: nil))
                    guard parent || backdrop else { return event }
                }
                close?()
                return nil
            }
        }

        @objc private func changed(_ note: Notification) {
            guard let window, let field = note.object as? NSView, field.window === window else { return }
            edited?()
        }

        func stop() {
            NotificationCenter.default.removeObserver(self)
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
