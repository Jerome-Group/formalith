import AppKit
import SwiftUI

final class MessageTextView: NSTextView {
    var send: () -> Void = {}
    var completion: (String) -> String? = { _ in nil }
    private let edits = UndoManager()
    override var undoManager: UndoManager? { edits }

    static func sendsReturn(code: UInt16, modifiers: NSEvent.ModifierFlags, marked: Bool) -> Bool {
        let keys = modifiers.intersection([.command, .option, .control, .shift])
        return !marked && [36, 76].contains(code) && (keys.isEmpty || keys == .command)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 48, event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
           !hasMarkedText(), selectedRange() == NSRange(location: string.utf16.count, length: 0),
           let suffix = completion(string) {
            if !event.isARepeat { insertText(suffix, replacementRange: selectedRange()) }
            return
        }
        if Self.sendsReturn(code: event.keyCode, modifiers: event.modifierFlags, marked: hasMarkedText()) {
            if !event.isARepeat { send() }
        } else {
            super.keyDown(with: event)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, event.modifierFlags.contains(.command),
           Self.sendsReturn(code: event.keyCode, modifiers: event.modifierFlags, marked: hasMarkedText()) {
            if !event.isARepeat { send() }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

struct MessageEditor: NSViewRepresentable {
    @Binding var text: String
    @Binding var focus: Bool
    @Binding var atEnd: Bool
    let fontSize: CGFloat
    let send: () -> Void
    var completion: (String) -> String? = { _ in nil }

    func makeCoordinator() -> Delegate { Delegate(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let view = MessageTextView()
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.textContainerInset = NSSize(width: 0, height: 3)
        view.textContainer?.containerSize = CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        view.textContainer?.widthTracksTextView = true
        view.autoresizingMask = [.width]
        view.drawsBackground = false
        view.textColor = .labelColor
        view.setAccessibilityLabel("Message")
        view.setAccessibilityHelp("Tab accepts a suggestion. Return sends. Shift-Return adds a line.")
        view.delegate = context.coordinator
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? MessageTextView else { return }
        let delegate = context.coordinator
        delegate.owner = self
        delegate.updating = true
        defer { delegate.updating = false }
        view.send = send
        view.completion = completion
        if view.font?.pointSize != fontSize { view.font = .systemFont(ofSize: fontSize) }
        if view.string != text && !view.hasMarkedText() {
            view.undoManager?.removeAllActions()
            view.string = text
            let position = NSRange(location: text.utf16.count, length: 0)
            view.setSelectedRange(position)
            view.scrollRangeToVisible(position)
            DispatchQueue.main.async { [weak view] in
                if let view { delegate.cursor(view) }
            }
        }
        if focus {
            DispatchQueue.main.async { [weak view] in
                if let view, let window = view.window, focus {
                    window.makeFirstResponder(view)
                    focus = false
                }
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 25 else { return nil }
        return CGSize(width: width, height: Self.height(for: text, width: width, fontSize: fontSize))
    }

    static func height(for text: String, width: CGFloat, fontSize: CGFloat) -> CGFloat {
        let font = NSFont.systemFont(ofSize: fontSize)
        let bounds = (text + " ").boundingRect(with: CGSize(width: width - 13, height: 195),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font])
        return min(186, max(ceil(fontSize * 1.35), ceil(bounds.height)) + 9)
    }

    static func dismantleNSView(_ view: NSScrollView, coordinator: Delegate) {
        if let editor = view.documentView as? MessageTextView {
            editor.delegate = nil
            editor.send = {}
            editor.completion = { _ in nil }
        }
    }

    final class Delegate: NSObject, NSTextViewDelegate {
        var owner: MessageEditor
        var updating = false
        init(_ owner: MessageEditor) { self.owner = owner }

        func textDidChange(_ notification: Notification) {
            guard !updating, let view = notification.object as? NSTextView else { return }
            owner.text = view.string
            cursor(view)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !updating, let view = notification.object as? NSTextView else { return }
            cursor(view)
        }

        func cursor(_ view: NSTextView) {
            let end = !view.hasMarkedText() && view.selectedRange() == NSRange(location: view.string.utf16.count, length: 0)
            if owner.atEnd != end { owner.atEnd = end }
        }
    }
}
