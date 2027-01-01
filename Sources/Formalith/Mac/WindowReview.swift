import AppKit
import SwiftUI
import PDFKit
import ScreenCaptureKit
import WebKit

enum WindowReviewAction: String, CaseIterable {
    case display, capture, preview, usage, settings, dismiss, outside, escape, tab, sketch, audit
    case workspaceChat = "workspace-chat"
    case compose, submit, manuscript, completion, calculator, latest, direction
    case discussion, outline, openExchange = "open-exchange", practiceHint = "practice-hint", prepareRetry = "prepare-retry"
    case resumeCourse = "resume-course", nextPages = "next-pages", studyReading = "study-reading"
    case sources, openSource = "open-source"
    case hoverPDF = "hover-pdf", model, attachDrawing = "attach-drawing"
    case hoverCitation = "hover-citation", followCitation = "follow-citation", followPage = "follow-page"
    case compareQuote = "compare-quote", openQuote = "open-quote"
    case hoverSymbol = "hover-symbol", hoverSource = "hover-source", followSource = "follow-source"
}

@MainActor
extension Desk {
    static var reviewingWindow: Bool {
        let args = CommandLine.arguments
        return args.count >= 4 && args[1] == "--gui" && args[3] == "--verify-ui"
    }

    static var reviewingCodex: Bool {
        reviewingWindow && CommandLine.arguments.dropFirst(4).first == "--live-codex"
    }

    func reviewWindow(_ action: WindowReviewAction, instance: UUID?, route: String?) async throws -> Reply {
        guard Self.reviewingWindow, instance != nil, let window = mainWindow, windowVisible else {
            throw Problem.message("Use an isolated --gui FOLDER --verify-ui window and specify its --instance.")
        }
        switch action {
        case .display:
            if let route {
                guard !fullScreen, let screen = NSScreen.screens.first(where: {
                    "\(Int($0.frame.width))x\(Int($0.frame.height))" == route
                }) else { throw Problem.message("Choose an attached display by its size in points before full screen.") }
                let area = screen.visibleFrame.insetBy(dx: 50, dy: 50)
                window.setFrame(area, display: true)
                guard window.screen == screen else { throw Problem.message("The workspace did not move to the requested display.") }
            }
            guard let screen = window.screen else { throw Problem.message("The workspace has no display.") }
            return try .success(["screen": "\(Int(screen.frame.width))x\(Int(screen.frame.height))",
                                 "window": "\(Int(window.frame.width))x\(Int(window.frame.height))",
                                 "scale": "\(screen.backingScaleFactor)"])
        case .audit:
            guard let route else { throw Problem.message("Choose a view from bin/verify-learning --audit.") }
            try await reviewDestination(route, window: window)
        case .capture, .preview, .compareQuote, .openQuote:
            let owner: NSWindow
            if action != .capture {
                guard let preview = NSApp.windows.first(where: { $0.isVisible && $0.identifier?.rawValue == "reference-preview" }) else {
                    throw Problem.message("The named reference preview is not visible.")
                }
                if action == .compareQuote || action == .openQuote {
                    try await preview.pressReviewButton(action.rawValue)
                    return try .success(["action": action.rawValue])
                }
                owner = preview
            } else { owner = window.attachedSheet ?? window }
            guard let view = owner.contentView else { throw Problem.message("The workspace has no visible content.") }
            if #available(macOS 14.4, *), action != .preview, let png = try? await owner.ownPixels(), hasContrast(png) {
                return try .success(["renderer": "window", "data": png.base64EncodedString()])
            }
            let rendered = try await view.captureContent()
            guard hasContrast(rendered) else { throw Problem.message("The capture is blank.") }
            return try .success(["renderer": "content", "data": rendered.base64EncodedString()])
        case .compose:
            struct Draft: Decodable {
                let text: String
                let mode: TutorMode
                var note: UUID?
                var block: UUID?
            }
            guard let route, chat != nil, composer.isEmpty, let input = window.contentView?.messageEditor,
                  input.string.isEmpty, window.makeFirstResponder(input) else {
                throw Problem.message("Select a chat with an empty composer before typing a verification draft.")
            }
            let draft = try Codec.decode(Draft.self, route.utf8Data)
            if let id = draft.note {
                guard let note = state.current[id], let block = note.record.content.note?.blocks.first(where: { $0.id == draft.block }) else {
                    throw Problem.message("Choose a current workspace note block.")
                }
                attachment = note.reference(block: block.id, quote: block.text)
            }
            mode = draft.mode
            input.insertText(draft.text, replacementRange: NSRange(location: 0, length: 0))
            guard composer == draft.text else { throw Problem.message("The draft did not reach the composer.") }
        case .submit:
            guard Self.reviewingCodex, AgentOptions.load().route == .codexChatGPT,
                  let id = composerKey.chat, let input = window.contentView?.messageEditor,
                  !composer.isEmpty, input.string == composer, window.makeFirstResponder(input),
                  let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                       context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) else {
                throw Problem.message("Sending requires an isolated --verify-ui --live-codex window with an active Codex draft.")
            }
            window.sendEvent(event)
            guard composer.isEmpty, let task = answering[id]?.task else { throw Problem.message("Return did not send the draft.") }
            return try .success(["turn": task])
        case .model:
            let button = try await window.reviewButton("composer-model")
            return try .success(["label": button.value])
        case .calculator:
            switch route {
            case "solve": try await window.pressReviewButton("example-solve")
            case "count": try await window.pressReviewButton("example-count")
            case "clear": try await window.pressReviewButton("clear-calculation")
            case "check":
                let formula = try await window.reviewButton("calculate")
                return try .success(["expression": formula.value])
            case "run": try await window.pressReviewButton("calculate")
            default: throw Problem.message("Choose count, solve, check, run or clear in Calculator.")
            }
        case .completion:
            guard let route, let selected, let project = selected.record.content.project,
                  !UserDefaults.standard.bool(forKey: "editor.preview"), !UserDefaults.standard.bool(forKey: "tex.auto") else {
                throw Problem.message("Use a disposable project with automatic model requests and builds disabled.")
            }
            if route.hasPrefix("edit-cell-"), project.language == .notebook {
                try await window.pressReviewButton(route)
                break
            }
            guard let editor = window.contentView?.sourceEditor, window.makeFirstResponder(editor) else {
                throw Problem.message("Open an editable source file or cell first.")
            }
            if route == "tab" || route == "escape" {
                let character = route == "tab" ? "\t" : "\u{1b}"
                guard let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                      characters: character, charactersIgnoringModifiers: character, isARepeat: false,
                      keyCode: route == "tab" ? 48 : 53) else { throw Problem.message("Could not form the key event.") }
                window.sendEvent(key)
            } else if route.hasPrefix("type:"), route.count < 512 {
                editor.setSelectedRange(NSRange(location: 0, length: editor.string.utf16.count))
                editor.insertText(String(route.dropFirst(5)), replacementRange: editor.selectedRange())
            } else { throw Problem.message("Specify type:INPUT, tab, or escape.") }
            return try .success(["text": editor.string, "suffix": editor.localSuffix ?? ""])
        case .manuscript:
            guard let item = selected, item.kind == .manuscript else { throw Problem.message("Select a manuscript first.") }
            let session = session(item.id)
            return try .success(["text": window.contentView?.visiblePDF?.document?.string?.clipped(2200) ?? "",
                                 "queued": String(session.buildScheduled), "running": String(session.job != nil),
                                 "file": session.path])
        case .hoverPDF:
            guard let pdf = window.contentView?.visiblePDF, let page = pdf.currentPage,
                  let link = page.annotations.first(where: { ReferencePreview.linkedStatement($0) != nil }) else {
                throw Problem.message("Open a PDF page containing a named link.")
            }
            let point = CGPoint(x: link.bounds.midX, y: link.bounds.midY)
            let location = pdf.convert(pdf.convert(point, from: page), to: nil)
            guard let event = NSEvent.mouseEvent(with: .mouseMoved, location: location, modifierFlags: [],
                   timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                   context: nil, eventNumber: 1, clickCount: 0, pressure: 0) else {
                throw Problem.message("Cannot send the PDF hover event.")
            }
            NSApp.postEvent(event, atStart: true)
        case .hoverSymbol, .hoverSource, .hoverCitation, .followCitation, .followSource, .followPage:
            let surfaces = window.contentView?.webSurfaces ?? []
            var inspected = [String]()
            for web in surfaces where web.url?.isFileURL == true {
                let found = try await web.callAsyncJavaScript("""
                    const targets = [...document.querySelectorAll("button.citation:not(.marker)")];
                    const target = action === "hover-symbol" ? document.querySelector("[data-notation]")
                                 : action === "follow-page" ? [...document.querySelectorAll("button.marker")].find(b => b.textContent.includes("Page only"))
                                 : action.endsWith("-source") ? targets.at(1) : targets.at(0);
                    if (!target) return false;
                    if (action.startsWith("follow-")) target.click();
                    else target.dispatchEvent(new PointerEvent(action === "hover-symbol" ? "pointerover" : "pointerenter", { bubbles: true }));
                    return true;
                    """, arguments: ["action": action.rawValue], in: nil, contentWorld: .page)
                if found as? Bool == true { return try .success(["action": action.rawValue]) }
                let count = try await web.evaluateJavaScript("document.querySelectorAll('.citation').length")
                inspected.append("\(count ?? 0)")
            }
            throw Problem.message("No named citation in \(surfaces.count) web views, with \(inspected) citation counts.")
        case .prepareRetry:
            guard let route, let id = UUID(uuidString: route), let chat,
                  let turn = chat.record.content.conversation?.turns.first(where: { $0.id == id }) else {
                throw Problem.message("Open an interrupted exchange.")
            }
            try await window.pressReviewButton("prepare-retry-" + id.uuidString)
            let limit = ContinuousClock.now + .seconds(2)
            while retryOf != id, .now < limit { try await Task.sleep(for: .milliseconds(50)) }
            guard retryOf == id, composer == turn.question, mode == turn.mode, attachment == turn.passage,
                  visibleReadings == turn.companions ?? [], sketch == turn.sketch, self.chat == chat,
                  activity[chat.id] == nil else { throw Problem.message("The exact retry draft was not restored.") }
            return try .success(["turn": id.uuidString, "companions": String(visibleReadings.count), "access": access.rawValue])
        case .resumeCourse:
            guard let route, let step = UUID(uuidString: route), let course = selected, course.kind == .goal,
                  let prior = try CourseDiscussion(goal: course.id, step: step, in: state).existing,
                  let last = prior.record.content.conversation?.turns.last, let range = last.chatReading.range else {
                throw Problem.message("Expand a course step with a previous page range.")
            }
            try await window.pressReviewButton("course-chat-" + step.uuidString)
            let deadline = ContinuousClock.now + .seconds(4)
            while activeChat != prior.id || attachment != last.passage || visibleReadings != (last.companions ?? []),
                  .now < deadline { try await Task.sleep(for: .milliseconds(60)) }
            guard chat == prior, activity[prior.id] == nil, composer.isEmpty, attachment == last.passage,
                  visibleReadings == (last.companions ?? []) else {
                throw Problem.message("The course did not reopen its last reading in the same chat.")
            }
            return try .success(["chat": prior.id.uuidString, "reading": range.label])
        case .studyReading:
            let location = (route ?? "").split(separator: "-").compactMap { Int($0) }
            guard let route, location.count == 2, let course = selected, let guide = CourseGuide(course, in: state),
                  let row = guide.rows.first(where: { $0.number == location[0] }), let entries = row.step.assignments,
                  let index = entries.indices.first(where: { $0 + 1 == location[1] }),
                  let part = entries[index].part(after: row.chat?.record.content.conversation?.turns ?? [], in: state) else {
                throw Problem.message("Expand the course reading list and choose a step and reading number.")
            }
            let original = try CourseDiscussion(goal: course.id, step: row.id, in: state)
            try await window.pressReviewButton("study-reading-" + route)
            let deadline = ContinuousClock.now + .seconds(5)
            while composer != part.question, .now < deadline { try await Task.sleep(for: .milliseconds(50)) }
            let images = [attachment].compactMap { $0 } + visibleReadings
            guard let chat, chat.id == original.record.id, activity[chat.id] == nil, mode == .teach,
                  composer == part.question, referencePane?.ref == attachment,
                  attachment?.record == part.entry.start.record, attachment?.revision == part.entry.start.revision,
                  part.range == nil ? images == [part.entry.start] : ReadingRange(images: images)?.pages == part.range?.pages else {
                throw Problem.message("The assigned reading did not reach its own editable course draft.")
            }
            return try .success(["chat": chat.id.uuidString, "reading": part.range?.label ?? "Text", "action": part.action])
        case .nextPages:
            guard let chat, let last = chat.record.content.conversation?.turns.last,
                  let range = nextReading(after: last) else {
                throw Problem.message("Open a completed lesson with more pages and an empty draft.")
            }
            try await window.pressReviewButton("next-pages")
            let deadline = ContinuousClock.now + .seconds(4)
            while composer.isEmpty, .now < deadline { try await Task.sleep(for: .milliseconds(60)) }
            let images = [attachment].compactMap { $0 } + visibleReadings
            guard self.chat == chat, activity[chat.id] == nil, composer == range.question, mode == .teach,
                  let prepared = ReadingRange(images: images), prepared.pages == range.pages,
                  prepared.first.sharesReadingPage(with: range.first), prepared.first.unit == range.first.unit else {
                throw Problem.message("The next pages did not reach the editable draft.")
            }
            return try .success(["chat": chat.id.uuidString, "reading": prepared.label])
        case .practiceHint:
            guard let item = selected, item.kind == .exercise, composer.isEmpty else {
                throw Problem.message("Open an exercise with an empty composer.")
            }
            try await window.pressReviewButton("practice-hint")
            let deadline = ContinuousClock.now + .seconds(2)
            while composer.isEmpty, .now < deadline { try await Task.sleep(for: .milliseconds(50)) }
            guard attachment?.record == item.id, mode == .hint, composer == PracticeQuestion.hint else {
                throw Problem.message("The exercise did not reach the hint draft.")
            }
            return try .success(["chat": composerKey.chat?.uuidString ?? "", "pages": String(visibleReadings.count)])
        case .outline:
            try await window.pressReviewButton("chat-contents")
        case .openExchange:
            guard let route, let id = UUID(uuidString: route) else { throw Problem.message("Choose a saved question.") }
            try await window.pressReviewButton("chat-entry-" + id.uuidString)
        case .discussion:
            guard let route, let id = UUID(uuidString: route), let chat else {
                throw Problem.message("Choose a linked discussion.")
            }
            let draft = composer
            try await window.pressReviewButton("discussion-" + id.uuidString)
            let limit = ContinuousClock.now + .seconds(3)
            while transcript?.snapshot.readingTurn != id, .now < limit { try await Task.sleep(for: .milliseconds(50)) }
            guard transcript?.snapshot.readingTurn == id, composer == draft, self.chat == chat else {
                throw Problem.message("The discussion did not open at the selected reply.")
            }
        case .latest:
            guard let transcript else { throw Problem.message("Open a conversation.") }
            if !transcript.snapshot.following { try await window.pressReviewButton("follow-chat") }
        case .direction:
            guard let route, let number = Int(route), (1...3).contains(number), let before = chat?.revision else {
                throw Problem.message("Select a next question from 1 to 3.")
            }
            let draft = composer
            try await window.pressReviewButton("direction-\(number)")
            let deadline = ContinuousClock.now + .seconds(2)
            while composer == draft, .now < deadline { try await Task.sleep(for: .milliseconds(50)) }
            guard composer != draft, before == chat?.revision else {
                throw Problem.message("The next question did not reach the draft or was sent.")
            }
            return try .success(["draft": composer])
        case .tab:
            guard let input = window.contentView?.messageEditor, input.string.isEmpty,
                  let draft = input.completion(""), !draft.isEmpty,
                  window.makeFirstResponder(input),
                  let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                      context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48) else {
                throw Problem.message("Activate a chat with a Tab suggestion.")
            }
            let before = chat?.revision
            window.sendEvent(event)
            guard composer == draft, before == chat?.revision else {
                throw Problem.message("Tab did not insert the suggested prompt without sending.")
            }
            return try .success(["draft": composer])
        case .sources, .openSource:
            let name = action == .sources ? "source-disclosure" : "open-reference"
            try await window.pressReviewButton(name, value: route)
        case .sketch:
            beginDrawing()
            guard var draft = drawing else { throw Problem.message("The drawing surface did not open.") }
            for (index, color) in InkTools.Tint.allCases.enumerated() {
                let y = CGFloat(87 + 100 * index)
                let path = (0..<120).map { i in CGPoint(x: CGFloat(7 * i + 80), y: y + 40 * sin(Double(i) / 10)) }
                var ink = InkTools()
                ink.tint = color
                ink.width = 2
                draft.drawing = draft.drawing.applying(ink, along: path)
            }
            drawing = draft
        case .attachDrawing:
            guard drawing != nil else { throw Problem.message("Open the sketch to attach.") }
            try await window.pressReviewButton("save-sketch")
            let limit = ContinuousClock.now + .seconds(2)
            while sketch == nil && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(50)) }
            guard let sketch else { throw Problem.message("The edited sketch was not saved.") }
            return try .success(sketch)
        case .outside, .escape:
            guard let sheet = window.attachedSheet else { throw Problem.message("Open a review panel first.") }
            if route == "edited" {
                guard case .create = panel, let field = sheet.firstResponder as? NSTextView, field.string.isEmpty else {
                    throw Problem.message("Choose a new document with an empty title.")
                }
                field.insertText("Working title", replacementRange: field.selectedRange())
                try await Task.sleep(for: .milliseconds(150))
            }
            let event: NSEvent?
            if action == .outside {
                event = NSEvent.mouseEvent(with: .leftMouseDown, location: CGPoint(x: 6, y: 12), modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                           context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
            } else {
                event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                         timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: (sheet.attachedSheet ?? sheet).windowNumber,
                                         context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                         isARepeat: false, keyCode: 53)
            }
            guard let event else { throw Problem.message("Cannot create a window event.") }
            NSApp.postEvent(event, atStart: true)
            let limit = ContinuousClock.now + .seconds(2)
            if route == "edited" {
                while sheet.attachedSheet == nil && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(50)) }
                guard window.attachedSheet === sheet, sheet.attachedSheet != nil else {
                    throw Problem.message("Closing a sheet with unsaved text did not request confirmation.")
                }
                return try .success(["discardConfirmation": true])
            }
            if route == "keep" {
                while sheet.attachedSheet != nil && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(50)) }
                guard window.attachedSheet === sheet, sheet.attachedSheet == nil,
                      let field = sheet.firstResponder as? NSTextView, field.string == "Working title" else {
                    throw Problem.message("Keeping the draft did not return to the edited form.")
                }
                return try .success(["title": field.string])
            }
            while window.attachedSheet != nil && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(50)) }
            guard window.attachedSheet == nil, panel == nil else { throw Problem.message("The panel is still open after \(action).") }
        case .usage:
            panel = .usage(nil)
            let limit = ContinuousClock.now + .seconds(4)
            repeat {
                if let root = window.attachedSheet?.contentView, hasPeriodPicker(root) {
                    return try .success(["action": action.rawValue, "control": "usage-period"])
                }
                try await Task.sleep(for: .milliseconds(80))
            } while ContinuousClock.now < limit
            throw Problem.message("Usage did not expose its time range to accessibility.")
        case .settings: visit(.settings)
        case .workspaceChat: workspaceChat()
        case .dismiss: panel = nil
        }
        return try .success(["action": action.rawValue])
    }

    private func hasPeriodPicker(_ element: any NSAccessibilityProtocol, depth: Int = 0) -> Bool {
        if element.accessibilityIdentifier() == "usage-period" { return true }
        guard depth < 12, let children = element.accessibilityChildren() else { return false }
        for case let child as any NSAccessibilityProtocol in children {
            if hasPeriodPicker(child, depth: depth + 1) { return true }
        }
        return false
    }

    private func reviewDestination(_ route: String, window: NSWindow) async throws {
        guard panel == nil else { throw Problem.message("Dismiss the open panel before reviewing another view.") }
        if let category = CollectionView.allCases.first(where: { route == "list-" + $0.rawValue.lowercased() }) {
            visit(.collection(category))
        } else if let section = Inspector.allCases.first(where: { route == "inspector-" + $0.rawValue.lowercased() }) {
            inspect = true
            inspector = section
        } else if let kind = Kind.creatable.first(where: { route == "create-" + $0.rawValue }) {
            begin(kind)
        } else if route.hasPrefix("settings-") || route.hasPrefix("course-step-") || route.hasPrefix("reading-list-") {
            try await window.pressReviewButton(route)
        } else {
            switch route {
            case "project-files": try await window.pressReviewButton(route)
            case "review": visit(.inbox)
            case "calculator": visit(.calculator)
            case "literature": visit(.discover)
            case "navigator": panel = .navigator
            case "commands": panel = .switcher(.commands)
            case "jump": panel = .switcher(.document)
            case "search": panel = .search("coset")
            case "gather": panel = .gather(goal)
            case "pair": panel = .nearby
            case "join-mac": panel = .joinMac
            case "jobs": panel = .jobs
            case "context": panel = .context
            case "exchange": panel = .exchange(nil)
            case "light": NSApp.appearance = NSAppearance(named: .aqua)
            case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
            default:
                guard let selected else { throw Problem.message("Select the document to review.") }
                switch route {
                case "link": panel = .connect(selected.ref)
                case "export": panel = .export(selected)
                case "comment": panel = .annotation(selected.ref)
                case "passages": panel = .readingHistory(selected.ref)
                case "previous": panel = .previous(selected, selected.ref)
                case "path" where selected.kind == .goal: panel = .readingPath(selected)
                case "premises":
                    guard let block = selected.record.content.note?.blocks.first else { throw Problem.message("Open a note.") }
                    panel = .premises(selected.id, block.id)
                default: throw Problem.message("Unknown view \(route) for this document.")
                }
            }
        }
    }
}

private struct ReviewControl: NSViewRepresentable {
    let name: String
    let value: String
    final class Indicator: NSView {
        var name = ""
        var value = ""
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Indicator { Indicator() }
    func updateNSView(_ view: Indicator, context: Context) {
        view.name = name
        view.value = value
    }
}

@MainActor
private extension NSWindow {
    func reviewButton(_ name: String, value: String? = nil) async throws -> ReviewControl.Indicator {
        let limit = ContinuousClock.now + .seconds(3)
        repeat {
            var queue = [contentView].compactMap { $0 }
            while let view = queue.popLast() {
                if let target = view as? ReviewControl.Indicator, target.name == name,
                   value == nil || target.value == value, target.bounds.intersects(target.visibleRect),
                   !target.isHiddenOrHasHiddenAncestor { return target }
                queue.append(contentsOf: view.subviews)
            }
            try await Task.sleep(for: .milliseconds(80))
        } while ContinuousClock.now < limit
        throw Problem.message("No visible \(name) button.")
    }

    func pressReviewButton(_ name: String, value: String? = nil) async throws {
        let target = try await reviewButton(name, value: value)
        let rect = target.convert(target.bounds.intersection(target.visibleRect), to: nil)
        func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
            guard let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: rect.midX, y: rect.midY),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
            else { throw Problem.message("Cannot send a click to \(name).") }
            return event
        }
        NSApp.postEvent(try mouse(.leftMouseUp), atStart: true)
        NSApp.postEvent(try mouse(.leftMouseDown), atStart: true)
    }
}

extension View {
    @MainActor
    func reviewControl(_ name: String, value: String = "") -> some View {
        accessibilityIdentifier(name).background {
            if Desk.reviewingWindow {
                ReviewControl(name: name, value: value).allowsHitTesting(false)
            }
        }
    }
}

private func hasContrast(_ png: Data) -> Bool {
    guard let bitmap = NSBitmapImageRep(data: png) else { return false }
    var low: CGFloat = 1, high: CGFloat = 0
    for y in stride(from: 0, to: bitmap.pixelsHigh, by: max(1, bitmap.pixelsHigh / 64)) {
        for x in stride(from: 0, to: bitmap.pixelsWide, by: max(1, bitmap.pixelsWide / 64)) {
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), color.alphaComponent >= 0.5 else { continue }
            low = min(low, color.brightnessComponent)
            high = max(high, color.brightnessComponent)
            if high - low > 0.1 { return true }
        }
    }
    return false
}

@available(macOS 14.4, *)
@MainActor
private extension NSWindow {
    func ownPixels() async throws -> Data? {
        let content = try await SCShareableContent.currentProcess
        guard let source = content.windows.first(where: {
            $0.windowID == windowNumber && $0.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier
        }) else { return nil }
        let filter = SCContentFilter(desktopIndependentWindow: source)
        let config = SCStreamConfiguration()
        config.width = Int(frame.width * backingScaleFactor)
        config.height = Int(frame.height * backingScaleFactor)
        config.ignoreShadowsSingleWindow = true
        config.includeChildWindows = true
        config.showsCursor = false
        let pixels = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return NSBitmapImageRep(cgImage: pixels).representation(using: .png, properties: [:])
    }
}

@MainActor
private extension NSView {
    var sourceEditor: CodeTextView? {
        if let input = self as? CodeTextView, !input.visibleRect.isEmpty { return input }
        return subviews.lazy.compactMap(\.sourceEditor).first
    }

    var messageEditor: MessageTextView? {
        if let editor = self as? MessageTextView, !visibleRect.isEmpty { return editor }
        return subviews.lazy.compactMap(\.messageEditor).first
    }

    var visiblePDF: CapturePDF? {
        if let pdf = self as? CapturePDF, !visibleRect.isEmpty { return pdf }
        return subviews.lazy.compactMap(\.visiblePDF).first
    }

    var webSurfaces: [WKWebView] {
        if let web = self as? WKWebView { return [web] }
        return subviews.flatMap(\.webSurfaces)
    }

    func captureContent() async throws -> Data {
        layoutSubtreeIfNeeded()
        displayIfNeeded()
        guard let bitmap = bitmapImageRepForCachingDisplay(in: bounds) else {
            throw Problem.message("Cannot render the workspace at this size.")
        }
        cacheDisplay(in: bounds, to: bitmap)
        let surface = NSImage(size: bounds.size)
        var pages: [(NSImage, NSRect)] = []
        for web in webSurfaces where !web.visibleRect.isEmpty && web.window == window {
            let configuration = WKSnapshotConfiguration()
            configuration.rect = web.visibleRect
            let rect = convert(web.visibleRect, from: web)
            let snapshot = try await web.takeSnapshot(configuration: configuration)
            pages.append((snapshot, rect))
        }
        surface.lockFocus()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            NSColor.windowBackgroundColor.setFill()
            bounds.fill()
        }
        bitmap.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
        for (page, rect) in pages {
            let y = isFlipped ? bounds.height - rect.maxY : rect.minY
            page.draw(in: NSRect(x: rect.minX, y: y, width: rect.width, height: rect.height))
        }
        surface.unlockFocus()
        guard let data = surface.tiffRepresentation, let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])
        else { throw Problem.message("The window could not be encoded as a PNG.") }
        return png
    }
}
