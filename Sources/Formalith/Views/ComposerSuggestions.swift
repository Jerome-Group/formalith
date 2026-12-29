import SwiftUI
import Providers

struct PredictionCadence {
    private var next = ContinuousClock.Instant.now

    mutating func start(at now: ContinuousClock.Instant = .now) -> Bool {
        guard now >= next else { return false }
        next = now + .seconds(20)
        return true
    }
}

struct ComposerSuggestions: View {
    @EnvironmentObject private var desk: Desk
    @AppStorage("composer.preview") private var automatic = false
    @AppStorage("agent.useAPI") private var api = false
    @AppStorage("agent.suggestions") private var suggestionModel = ""
    @AppStorage("agent.suggestionEffort") private var suggestionEffort = "low"
    let atEnd: Bool
    @State private var current: Preview?
    @State private var generation = 0
    @State private var pending: Key?
    @State private var dismissed: Key?

    private struct Key: Equatable {
        let workspace: UUID?
        let request: ContextRequest
        let revisions: [UUID: String]
        let mode: TutorMode
        let canAppend: Bool
        let automatic: Bool
        let api: Bool
        let model: String
        let effort: String
    }

    private struct Preview {
        let key: Key
        let guide: ComposerGuide
        let value: ComposerGuide.Suggestion
    }

    private var key: Key {
        Key(workspace: desk.library?.id, request: desk.nextContext, revisions: desk.state.current.mapValues(\.revision),
            mode: desk.mode, canAppend: atEnd, automatic: automatic, api: api, model: suggestionModel, effort: suggestionEffort)
    }

    var body: some View {
        let snapshot = key
        VStack(spacing: 0) {
            if let preview = current, preview.key == snapshot, dismissed != snapshot, atEnd {
                VStack(alignment: .leading, spacing: 6) {
                    if let suffix = preview.value.suffix {
                        Button {
                            guard key == preview.key else { return }
                            desk.composer += desk.composer.last?.isWhitespace == true ? suffix.trimmed : suffix
                            desk.focusAgent()
                        } label: {
                            Label("…" + suffix, systemImage: "arrow.turn.down.right")
                                .lineLimit(2).multilineTextAlignment(.leading)
                        }.buttonStyle(.plain).foregroundStyle(Color.jade).help("Accept completion")
                            .accessibilityLabel("Complete draft" + suffix)
                    }
                    HStack(spacing: 6) {
                        ForEach(preview.value.next, id: \.self) { step in
                            let title = step.action == .explore ? "Explore " + (step.title ?? "").clipped(25) :
                                step.action == .formalize && preview.guide.combined ? "Teach + Lean" : step.action.label
                            Button(title) { accept(step, from: preview) }
                                .lineLimit(1).help(step.action == .explore ? "Linked chat" : "Prepare draft")
                        }
                        Spacer(minLength: 0)
                        if pending == snapshot {
                            ProgressView().controlSize(.mini)
                        } else if !api && preview.guide.canRefine && preview.value.origin == "Local" {
                            Button { refine(preview) } label: {
                                Image(systemName: "sparkles")
                            }.buttonStyle(.plain).accessibilityLabel("Refine with Codex").help("Ask Codex")
                        } else if preview.value.origin != "Local" {
                            Image(systemName: "sparkles").foregroundStyle(Color.jade).help(preview.value.origin)
                                .accessibilityLabel("Suggestion from " + preview.value.origin)
                        }
                        Button { refinement?.cancel(); dismissed = snapshot } label: { Image(systemName: "xmark") }
                            .buttonStyle(.plain).help("Dismiss suggestions").accessibilityLabel("Dismiss suggestions")
                    }.controlSize(.small)
                    if let value = preview.value.usage {
                        ViewThatFits(in: .horizontal) {
                            Text(value.summary + " · " + value.splitLabel).fixedSize()
                            Text(value.summary)
                        }.font(.caption.monospacedDigit()).foregroundStyle(.secondary).help(value.splitLabel)
                    }
                }.font(.callout)
            }
        }.task(id: snapshot) {
            generation += 1
            pending = nil
            guard let workspace = snapshot.workspace, snapshot.canAppend else { current = nil; return }
            let state = desk.state
            if !snapshot.request.question.isEmpty {
                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            }
            let guide = await Task.detached(priority: .userInitiated) {
                ComposerGuide(workspace: workspace, state: state, request: snapshot.request, mode: snapshot.mode)
            }.value
            guard !Task.isCancelled, snapshot == key else { return }
            let preview = Preview(key: snapshot, guide: guide, value: guide.local)
            current = preview
            guard automatic, !api, guide.canRefine else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard snapshot == key, pending == nil, dismissed != snapshot, desk.predictionCadence.start() else { return }
            refinement = Task { await request(preview, explicitly: false) }
        }.onChange(of: snapshot) { _, _ in
            refinement?.cancel()
            dismissed = nil
        }.onDisappear { refinement?.cancel() }
    }

    @State private var refinement: Task<Void, Never>?

    private func refine(_ preview: Preview) {
        refinement?.cancel()
        refinement = Task { await request(preview, explicitly: true) }
    }

    private func request(_ preview: Preview, explicitly: Bool) async {
        let options = AgentOptions.load()
        guard !Task.isCancelled, options.route == .codexChatGPT, preview.key == key else { return }
        let ticket = generation
        pending = preview.key
        defer { if ticket == generation { pending = nil } }
        do {
            let result = try await SuggestionCache.shared.refine(preview.guide, options: options)
            guard !Task.isCancelled, ticket == generation, preview.key == key, dismissed != key else { return }
            current = Preview(key: key, guide: preview.guide, value: result)
            if explicitly && result.origin == "Local" { desk.tell("No better completion. Kept the local suggestion.") }
        } catch {
            if explicitly && !Task.isCancelled { desk.tell(error.localizedDescription) }
        }
    }

    private func accept(_ step: ComposerGuide.Step, from preview: Preview) {
        guard preview.key == key else { return }
        if step.action == .explore, let target = step.target {
            desk.explore(target, question: step.action.prompt)
            return
        }
        let text = desk.composer.trimmed
        let prefix = text.isEmpty ? "" : text + "\n"
        desk.composer = prefix + step.action.prompt
        desk.focusAgent()
    }
}
