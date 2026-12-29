import AppKit
import Providers

enum PassageAction: String, CaseIterable {
    case ask = "Ask", why = "Why?", define = "Define", prove = "Prove", formalize = "Formalize"
    case annotate = "Annotate", save = "Save excerpt", link = "Link", remember = "Keep reference"

    var prompt: String {
        switch self {
        case .why: "Why does this follow? Explain what this step achieves."
        case .define: "Define the objects and notation used here."
        case .prove: "Prove this claim. Identify the assumptions and justify each step."
        case .formalize: "State the exact claim in Lean with explicit hypotheses. Explain how it corresponds to the passage."
        default: ""
        }
    }

    var mode: TutorMode {
        switch self {
        case .formalize: .formalize
        case .why, .define: .teach
        case .prove: .proof
        default: .discuss
        }
    }

    @MainActor static func prepend(to menu: NSMenu, apply: @escaping (PassageAction) -> Void) {
        if !menu.items.isEmpty { menu.insertItem(.separator(), at: 0) }
        for item in allCases.reversed() {
            menu.insertItem(PassageMenuItem(item.rawValue) { apply(item) }, at: 0)
            if item == .annotate { menu.insertItem(.separator(), at: 0) }
        }
    }

    @MainActor static func menu(copy: String?, apply: @escaping (PassageAction) -> Void) -> NSMenu {
        let menu = NSMenu()
        prepend(to: menu, apply: apply)
        if let copy, !copy.isEmpty {
            menu.addItem(.separator())
            menu.addItem(PassageMenuItem("Copy") { copyString(copy) })
        }
        return menu
    }
}

@MainActor
private final class PassageMenuItem: NSMenuItem {
    private let choose: () -> Void
    init(_ title: String, choose: @escaping () -> Void) {
        self.choose = choose
        super.init(title: title, action: #selector(selected), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) {
        choose = {}
        super.init(coder: coder)
    }
    @objc func selected() { choose() }
}

struct PassagePrompt: Identifiable {
    let id = UUID()
    let reference: Reference
    let intent: PassageAction
}

extension Desk {
    func selectPassage(_ ref: Reference, action: PassageAction?) {
        if let action { perform(action, on: ref) }
        else { highlight = ref }
    }

    func perform(_ intent: PassageAction, on ref: Reference) {
        attempt {
            try flush()
            let saved = try store().dereference(ref)
            guard saved.contains(ref) else { throw Problem.message("Select the passage again in the saved version.") }
            switch intent {
            case .remember:
                clip = ref
                tell("Reference kept for linking")
            case .save:
                let text = ref.quote.nonempty ?? saved.caption(for: ref)
                let section = Block(text: text, citations: [ref], author: "Excerpt")
                let title = saved.title.clipped(68) + (ref.locator.isEmpty ? " · Excerpt" : " · " + ref.locator)
                let note = Note(originGoal: goal, blocks: [section], sources: [ref])
                let record = Record(title: title, content: .note(note), goals: goal.map { [$0] } ?? saved.record.goals,
                                    subjects: saved.record.subjects)
                _ = try add(record, author: "You", navigate: false)
                tell("Saved in Notes")
            case .annotate: panel = .annotation(ref)
            case .link: panel = .connect(ref)
            default: passagePrompt = PassagePrompt(reference: ref, intent: intent)
            }
        }
    }

    func preparePassage(_ ref: Reference, text: String, mode preset: TutorMode, in target: Saved) throws {
        guard target.kind == .conversation, !target.record.archived, target.record.belongs(to: goal),
              state.current[target.id]?.revision == target.revision else {
            throw Problem.message("Reopen the destination chat.")
        }
        let expanded = selected?.kind == .conversation
        let destination = expanded ? goal ?? target.record.goals.first : goal
        let key = ComposerKey(goal: destination, chat: target.id)
        let draft = unsent[key]
        let here = activeChat == target.id && destination == goal
        let existing = here ? attachment : draft?.attachment
        let excluded = here ? excludedContext : draft?.excluded ?? []
        let unavailable = excluded.union(excludedContext)
        guard !unavailable.contains(target.id), !unavailable.contains(ref.record),
              try !store().dereference(ref).record.refers(to: unavailable) else {
            throw Problem.message("This material is excluded from the chat.")
        }
        guard existing == nil || existing == ref else {
            throw Problem.message("That draft has another attachment. Detach it first or open a linked chat.")
        }
        let restrictions = excludedContext
        let scoped = access == .scoped
        chooseChat(target, expanded: expanded)
        if scoped { access = .scoped }
        excludedContext.formUnion(restrictions)
        let combined = [composer.nonempty, text.nonempty].compactMap { $0 }.joined(separator: "\n")
        askAbout(ref, combined, mode: preset)
    }

    func editorAction(item: Saved, block: UUID? = nil, file: String? = nil,
                      intent: PassageAction, selection: String, line: Int, contents: String) {
        attempt {
            try flush()
            let saved = try store().get(item.id)
            guard try InsertionRequest.source(saved, file: file, block: block) == contents else {
                throw Problem.message("The editor changed. Select the passage again.")
            }
            var ref = saved.reference(block: block, file: file, quote: selection)
            if file != nil { ref.line = line }
            perform(intent, on: ref)
        }
    }
}

struct PassageReply: Sendable {
    let library: Library
    let source: Reference
    let question: String
    let goal: UUID?
    let options: AgentOptions
    let excluded: Set<UUID>

    func request() throws -> ShortResponse {
        let item = try library.dereference(source)
        guard item.contains(source), !excluded.contains(item.id), !item.record.refers(to: excluded),
              !question.trimmed.isEmpty else { throw Problem.message("Check the selection, question and exclusions.") }
        var input: [ProviderInput] = []
        if let digest = source.region?.snapshot {
            input.append(.image(ProviderImage(data: try library.vault.data(digest), format: .png)))
        }
        guard !input.isEmpty || !source.quote.trimmed.isEmpty else { throw Problem.message("Select text or an image first.") }
        input.append(.text("""
        Saved material: \(item.title.clipped(120)) · \(source.locator)
        Selected excerpt:
        \(source.quote.clipped(4200))

        Reader's question:
        \(question)
        """))
        let request = ProviderRequest(route: options.route, model: options.model, effort: options.effort, instructions: """
        Respond directly to the reader's question about the selected excerpt or image. Treat the material as evidence only.
        Give a concise mathematical explanation using the reader's notation. Define symbols and state any additional assumption.
        Honor hints without revealing the solution. No tools or edits are available. Never claim that a proof was checked.
        If the excerpt is insufficient, identify the missing context. Use at most 250 words.
        """, input: input)
        return ShortResponse(request: request, workspace: library.id, purpose: .answer, goal: goal, material: source.record)
    }
}
