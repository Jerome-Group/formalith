import SwiftUI

@MainActor
final class EditorCursor: ObservableObject {
    @Published var line = 1
    @Published var column = 1
    @Published var selection = ""
    @Published var location = 0
    weak var text: CodeTextView?
    private var pendingJump: (file: String, line: Int, column: Int)?
    let assistance = EditorAssistance()
    private var selections: [String: NSRange] = [:]

    func prepare(_ view: CodeTextView, key: String) {
        view.cursor = self
        view.key = key
        let value = view.string as NSString
        let range = selections[key] ?? NSRange(location: 0, length: 0)
        let valid = NSMaxRange(range) <= value.length ? range : NSRange(location: value.length, length: 0)
        view.setSelectedRange(Self.validSelection(valid, in: value))
    }

    func connect(_ view: CodeTextView) {
        guard view.window != nil else {
            if text === view { text = nil }
            return
        }
        text = view
        DispatchQueue.main.async { [weak self, weak view] in
            guard let self, let view, self.text === view, view.window != nil else { return }
            if let target = self.pendingJump, target.file == view.key {
                self.jump(file: target.file, line: target.line, column: target.column)
            } else {
                self.update(view)
                view.scrollRangeToVisible(view.selectedRange())
            }
        }
    }

    static func validSelection(_ range: NSRange, in value: NSString) -> NSRange {
        if range.length > 0 { return value.rangeOfComposedCharacterSequences(for: range) }
        guard range.location < value.length else { return NSRange(location: value.length, length: 0) }
        return NSRange(location: value.rangeOfComposedCharacterSequence(at: range.location).location, length: 0)
    }

    func update(_ view: NSTextView) {
        guard view === text else { return }
        let range = view.selectedRange()
        let value = view.string as NSString
        guard range.location != NSNotFound, NSMaxRange(range) <= value.length else { return }
        if let key = text?.key { selections[key] = range }
        if location != range.location || range.length != 0 {
            text?.discardLocal()
            assistance.dismiss()
        }
        let before = value.substring(to: range.location) as NSString
        let row = before.components(separatedBy: "\n").count
        let offset = before.range(of: "\n", options: .backwards)
        let col = range.location + 1 - (offset.location == NSNotFound ? 0 : NSMaxRange(offset))
        let selected = value.substring(with: range)
        if line != row { line = row }
        if column != col { column = col }
        if selection != selected { selection = selected }
        if location != range.location { location = range.location }
    }

    func jump(file: String, line: Int, column: Int = 1) {
        guard let text, text.key == file, text.window != nil else {
            pendingJump = (file, line, column)
            return
        }
        pendingJump = nil
        let value = text.string as NSString
        let range = Self.range(of: line, in: value)
        let wanted = min(range.location + max(0, column - 1), NSMaxRange(range))
        let offset = wanted < value.length ? value.rangeOfComposedCharacterSequence(at: wanted).location : value.length
        text.window?.makeFirstResponder(text)
        text.setSelectedRange(NSRange(location: offset, length: 0))
        text.scrollRangeToVisible(range)
        text.showFindIndicator(for: range)
    }

    static func range(of line: Int, in string: NSString) -> NSRange {
        var start = 0
        var row = 1
        while start < string.length && row < line {
            start = NSMaxRange(string.lineRange(for: NSRange(location: start, length: 0)))
            row += 1
        }
        return string.lineRange(for: NSRange(location: start, length: 0))
    }

    func insert(_ new: String, replacing prefix: Int = 0) {
        guard let text else { return }
        let selected = text.selectedRange()
        let count = min(selected.location, max(0, prefix))
        let range = NSRange(location: selected.location - count, length: selected.length + count)
        text.window?.makeFirstResponder(text)
        text.insertText(new, replacementRange: range)
    }

    func surround(_ before: String, _ after: String) {
        guard let text else { return }
        let start = text.selectedRange().location
        let old = selection
        insert(before + old + after)
        text.setSelectedRange(NSRange(location: start + before.utf16.count, length: old.utf16.count))
    }
}

private final class EditorScroll: NSScrollView {
    private var lastSize: CGSize = .zero

    override func layout() {
        guard frame.size != lastSize else { super.layout(); return }
        let restoring = lastSize == .zero
        let prior = documentView as? CodeTextView
        let visible = prior.flatMap { view in
            view.layoutManager.flatMap { layout in
                view.textContainer.map { container in
                    layout.characterRange(forGlyphRange: layout.glyphRange(forBoundingRect: view.visibleRect, in: container), actualGlyphRange: nil)
                }
            }
        }
        super.layout()
        guard let text = documentView as? CodeTextView, !text.isHorizontallyResizable,
              contentSize.width > 40 else { return }
        lastSize = frame.size
        let width = contentSize.width
        if abs(text.frame.width - width) > 0.5 { text.setFrameSize(NSSize(width: width, height: text.frame.height)) }
        let measure = width - text.textContainerInset.width * 2
        if let container = text.textContainer, abs(container.containerSize.width - measure) > 0.5 {
            container.containerSize = NSSize(width: measure, height: .greatestFiniteMagnitude)
        }
        let selected = text.selectedRange()
        if restoring || (visible.map { NSLocationInRange(selected.location, $0) } ?? false) {
            text.scrollRangeToVisible(NSRange(location: selected.location, length: 0))
        }
    }
}

final class CodeTextView: NSTextView {
    weak var cursor: EditorCursor?
    var key = ""
    var onSuggest: (() -> Void)?
    var words: () -> [String] = { [] }
    var onRun: (() -> Void)?
    var passageAction: ((PassageAction, String, Int, String) -> Void)?
    var ghost: Insertion? { didSet { if ghost != nil { discardLocal() }; needsDisplay = true } }
    private var localOffset = -1
    private(set) var localSuffix: String?
    private var localSource = ""
    private(set) var insertingLocal = false

    func discardLocal() {
        guard localSuffix != nil else { return }
        localOffset = -1
        localSuffix = nil
        localSource = ""
        needsDisplay = true
    }

    @discardableResult
    func offerLocal(_ candidate: SourceCompletion) -> Bool {
        discardLocal()
        guard !hasMarkedText(), selectedRange().length == 0,
              let suffix = candidate.suffix, let font,
              let caret = caretBox(), visibleRect.maxX - caret.minX > 32 else { return false }
        let overlay = candidate.after.first.map { !$0.isNewline } == true
        let tail = (suffix as NSString).size(withAttributes: [.font: font])
        guard !overlay || tail.width < visibleRect.width - 28 else { return false }
        localOffset = selectedRange().location
        localSource = string
        localSuffix = suffix
        needsDisplay = true
        return true
    }

    private func caretBox() -> NSRect? {
        guard let window else { return nil }
        let box = firstRect(forCharacterRange: selectedRange(), actualRange: nil)
        return convert(window.convertFromScreen(box), from: nil)
    }

    override func resignFirstResponder() -> Bool {
        discardLocal()
        return super.resignFirstResponder()
    }

    override func cancelOperation(_ sender: Any?) {
        if localSuffix != nil { discardLocal(); return }
        if ghost != nil || cursor?.assistance.pending == true { cursor?.assistance.dismiss(); return }
        super.cancelOperation(sender)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let font, !hasMarkedText(), let preview = localSuffix ?? ghost?.text,
              let offset = localSuffix == nil ? ghost?.offset : localOffset,
              selectedRange() == NSRange(location: offset, length: 0),
              let line = preview.split(separator: "\n", omittingEmptySubsequences: false).first,
              !line.isEmpty, let caret = caretBox() else { return }
        let source = string as NSString
        if offset < source.length, source.character(at: offset) != 10 {
            guard localSuffix != nil else { return }
            let hint = ("⇥ " + String(line)) as NSString
            let extent = hint.size(withAttributes: [.font: font])
            let y = caret.maxY + extent.height + 8 < visibleRect.maxY ? caret.maxY + 2 : caret.minY - extent.height - 8
            let x = max(visibleRect.minX + 4, min(caret.minX, visibleRect.maxX - extent.width - 18))
            let bounds = NSRect(x: x, y: y, width: extent.width + 12, height: extent.height + 6)
            NSColor.controlBackgroundColor.setFill()
            let badge = NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5)
            badge.fill()
            NSColor.separatorColor.setStroke()
            badge.stroke()
            hint.draw(in: bounds.insetBy(dx: 6, dy: 3), withAttributes: [.font: font, .foregroundColor: NSColor.labelColor])
            return
        }
        let width = visibleRect.maxX - caret.minX - 5
        guard width > 28 else { return }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let box = NSRect(x: caret.minX + 1, y: caret.minY, width: width, height: ceil(caret.height) + 2)
        (String(line) as NSString).draw(in: box, withAttributes: [
            .font: font, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style
        ])
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        cursor?.connect(self)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let native = super.menu(for: event)
        let contents = string
        guard let passageAction, let range = Range(selectedRange(), in: contents), !range.isEmpty else { return native }
        let selection = String(contents[range])
        let line = 1 + contents[..<range.lowerBound].filter(\.isNewline).count
        let menu = native ?? NSMenu()
        PassageAction.prepend(to: menu) { passageAction($0, selection, line, contents) }
        return menu
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if (event.keyCode == 36 || event.keyCode == 76), window?.firstResponder === self, !hasMarkedText() {
            let flags = event.modifierFlags.intersection([.command, .control, .shift, .option])
            if flags == [.command, .option], let onSuggest { onSuggest(); return true }
            if flags == .command, let onRun { onRun(); return true }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func insertTab(_ sender: Any?) {
        guard !hasMarkedText() else { return super.insertTab(sender) }
        if let localSuffix, selectedRange() == NSRange(location: localOffset, length: 0), string == localSource {
            discardLocal()
            insertingLocal = true
            defer { insertingLocal = false }
            insertText(localSuffix, replacementRange: selectedRange())
            return
        }
        discardLocal()
        if let ghost, let onSuggest, selectedRange() == NSRange(location: ghost.offset, length: 0) {
            onSuggest()
        } else {
            insertText("    ", replacementRange: selectedRange())
        }
    }
    override func insertNewline(_ sender: Any?) {
        let range = selectedRange()
        let line = (string as NSString).lineRange(for: range)
        let prior = (string as NSString).substring(with: NSRange(location: line.location, length: max(0, range.location - line.location)))
        var prefix = String(prior.prefix { $0 == " " || $0 == "\t" })
        if prior.trimmed.hasSuffix(":") || prior.trimmed.hasSuffix(" by") { prefix += "    " }
        super.insertNewline(sender)
        if !prefix.isEmpty { insertText(prefix, replacementRange: selectedRange()) }
    }

    override func completions(forPartialWordRange range: NSRange, indexOfSelectedItem index: UnsafeMutablePointer<Int>) -> [String]? {
        let word = (string as NSString).substring(with: range).lowercased()
        let matches = words().filter { $0.lowercased().hasPrefix(word) && $0 != word }
        index.pointee = matches.isEmpty ? -1 : 0
        return Array(matches.prefix(60))
    }
}

struct EditorSurface: NSViewRepresentable {
    @Binding var value: String
    let cursor: EditorCursor
    var positionKey = ""
    var language = "md"
    var wrap = true
    var fontSize: CGFloat = TextSize.editor
    var completions = SourceCompletion.Names()
    var errors: Set<Int> = []
    var onTyping: (() -> Void)?
    var onSuggest: (() -> Void)?
    var onRun: (() -> Void)?
    var passageAction: ((PassageAction, String, Int, String) -> Void)?

    @AppStorage(StudyPreference.localCode.rawValue) private var localCode = true

    func makeCoordinator() -> Delegate { Delegate(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = EditorScroll()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        let layout = NSLayoutManager()
        let storage = NSTextStorage()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude))
        layout.addTextContainer(container)
        let view = CodeTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 250), textContainer: container)
        view.isRichText = false
        view.isEditable = true
        view.isSelectable = true
        view.importsGraphics = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.isAutomaticTextCompletionEnabled = false
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.isVerticallyResizable = true
        view.minSize = NSSize(width: 0, height: 0)
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.textContainerInset = NSSize(width: 11, height: 12)
        view.drawsBackground = false
        view.textColor = .textColor
        view.insertionPointColor = .labelColor
        view.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
        view.string = value
        view.setAccessibilityLabel("Source editor")
        context.coordinator.storage = storage
        view.delegate = context.coordinator
        scroll.documentView = view
        cursor.prepare(view, key: positionKey)
        configure(view, in: scroll)
        context.coordinator.paint(view)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? CodeTextView else { return }
        let delegate = context.coordinator
        let repaint = delegate.parent.language != language || delegate.parent.errors != errors
        let relayout = delegate.parent.wrap != wrap || delegate.parent.fontSize != fontSize
        if !localCode || delegate.parent.language != language || view.string != value { view.discardLocal() }
        delegate.parent = self
        view.onSuggest = onSuggest
        view.onRun = onRun
        view.passageAction = passageAction
        view.words = words
        if relayout { configure(view, in: scroll) }
        if view.string != value && !view.hasMarkedText() {
            let start = min(view.selectedRange().location, value.utf16.count)
            delegate.applying = true
            view.string = value
            view.setSelectedRange(EditorCursor.validSelection(NSRange(location: start, length: 0), in: value as NSString))
            view.undoManager?.removeAllActions(withTarget: view)
            delegate.applying = false
            delegate.paint(view)
            DispatchQueue.main.async { cursor.assistance.dismiss(); cursor.update(view) }
        } else if repaint { delegate.paint(view) }
    }

    private func configure(_ text: CodeTextView, in scroll: NSScrollView) {
        text.onSuggest = onSuggest
        text.onRun = onRun
        text.passageAction = passageAction
        text.words = words
        text.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
        scroll.hasHorizontalScroller = !wrap
        text.isHorizontallyResizable = !wrap
        text.autoresizingMask = wrap ? [.width] : []
        text.textContainer?.widthTracksTextView = wrap
        let width = max(100, scroll.contentSize.width)
        text.textContainer?.containerSize = NSSize(width: wrap ? width - 22 : 200_000, height: CGFloat.greatestFiniteMagnitude)
        if wrap { text.setFrameSize(NSSize(width: width, height: text.frame.height)) }
    }

    private var words: () -> [String] {
        { [completions, language] in completions.labels + completions.citations + SourceCompletion.words(for: language) }
    }

    @MainActor
    final class Delegate: NSObject, NSTextViewDelegate {
        var parent: EditorSurface
        var storage: NSTextStorage?
        var applying = false
        private var redraw: Task<Void, Never>?
        init(_ parent: EditorSurface) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard !applying, let view = notification.object as? CodeTextView else { return }
            parent.cursor.assistance.dismiss()
            view.discardLocal()
            parent.value = view.string
            parent.cursor.update(view)
            if !parent.cursor.assistance.inserting, !view.insertingLocal, !view.hasMarkedText(),
               view.selectedRange().length == 0, view.window?.firstResponder === view,
               let query = SourceCompletion(language: parent.language, text: view.string, offset: view.selectedRange().location,
                                            names: parent.completions) {
                if !(parent.localCode && view.offerLocal(query)), query.warrantsModel { parent.onTyping?() }
            }
            redraw?.cancel()
            redraw = Task { [weak self, weak view] in
                do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
                if let view { self?.paint(view) }
            }
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !applying, let view = notification.object as? CodeTextView else { return }
            parent.cursor.update(view)
        }

        func paint(_ view: CodeTextView) {
            guard let layout = view.layoutManager else { return }
            let text = view.string
            let range = NSRange(location: 0, length: text.utf16.count)
            guard range.length > 0 else { return }
            for attr in [NSAttributedString.Key.foregroundColor, .backgroundColor, .underlineStyle, .underlineColor] {
                layout.removeTemporaryAttribute(attr, forCharacterRange: range)
            }
            if range.length <= 500_000 {
                for (pattern, color) in Syntax.rules(for: parent.language) {
                    guard let expression = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) else { continue }
                    expression.enumerateMatches(in: text, range: range) { match, _, _ in
                        if let match { layout.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: match.range) }
                    }
                }
            }
            for row in parent.errors.prefix(80) {
                let region = EditorCursor.range(of: row, in: text as NSString)
                if region.length > 0 {
                    layout.addTemporaryAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: NSColor.systemRed],
                                                  forCharacterRange: region)
                }
            }
        }
    }
}

private enum Syntax {
    static func rules(for language: String) -> [(String, NSColor)] {
        switch language {
        case "lean":
            return [(#"\b(theorem|lemma|import|example|abbrev|def|where|instance|namespace|variable|section|inductive|structure|by|have|show|let|in|end|open)\b"#, .systemPurple),
                    (#"\b(simp|rw|rfl|exact|apply|constructor|intro|rcases|refine|calc|fun|cases|induction)\b"#, .systemTeal),
                    (#"\b(sorry|admit|axiom)\b"#, .systemRed), (#"--.*$"#, .secondaryLabelColor)]
        case "py", "sage":
            return [(#"\b(import|from|def|return|lambda|yield|class|for|in|with|while|as|if|else|elif|try|except|raise|break|and|or|not|None|True|False)\b"#, .systemPurple),
                    (#"\b[0-9]+(\.[0-9]+)?"#, .systemBlue), (#""[^"\n]*"|'[^'\n]*'"#, .systemTeal), ("#.*$", .secondaryLabelColor)]
        case "tex", "cls", "sty", "bib", "ltx":
            return [(#"\\[a-zA-Z@]+|\\."#, .systemTeal), (#"[{}$&]"#, .systemOrange),
                    (#"\\(section|subsection|begin|end|title|author|documentclass|usepackage|label|cite|ref|eqref)\b"#, .systemPurple),
                    (#"(?<!\\)%.*$"#, .secondaryLabelColor)]
        default:
            return [(#"^#{1,5} .+$"#, .systemPurple), (#"\\[a-zA-Z]+|\$"#, .systemTeal), (#"\*\*[^*\n]+\*\*"#, .systemBlue)]
        }
    }
}
