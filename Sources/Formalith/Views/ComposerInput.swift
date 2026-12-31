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

struct ComposerInput: View {
    @EnvironmentObject private var desk: Desk
    @AppStorage("composer.local") private var enabled = true
    @AppStorage("composer.preview") private var automatic = false
    @AppStorage("agent.useAPI") private var api = false
    @AppStorage("agent.suggestions") private var suggestionModel = ""
    @AppStorage("agent.suggestionEffort") private var suggestionEffort = "low"
    @Binding var focus: Bool
    let fontSize: CGFloat
    let running: Bool
    let send: () -> Void
    @State private var atEnd = true
    @State private var current: Preview?
    @State private var generation = 0
    @State private var pending: Key?
    @State private var dismissed: Key?

    private struct Key: Equatable {
        let workspace: UUID?
        let request: ContextRequest
        let revision: Int
        let draft: String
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
        Key(workspace: desk.library?.id, request: desk.nextContext, revision: desk.contentGeneration, draft: desk.composer,
            mode: desk.mode, canAppend: enabled && atEnd && !running, automatic: automatic, api: api, model: suggestionModel, effort: suggestionEffort)
    }

    private func completion(_ snapshot: Key, text: String) -> String? {
        guard snapshot == key, snapshot.canAppend, snapshot.draft == text, dismissed != snapshot,
              let current, current.key == snapshot, let suffix = current.value.suffix else { return nil }
        return text.last?.isWhitespace == true ? suffix.trimmed : suffix
    }

    var body: some View {
        let snapshot = key
        let suffix = completion(snapshot, text: desk.composer)
        let empty = desk.composer.isEmpty
        let hint = desk.isWorkspaceChat ? "Ask across this workspace, organize work or change a setting…" : "Ask about the mathematics…"
        VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .topLeading) {
                if empty && suffix == nil {
                    Text(hint).font(.system(size: fontSize))
                        .foregroundStyle(Theme.secondary).padding(.top, 3).padding(.leading, 5).allowsHitTesting(false)
                }
                MessageEditor(text: $desk.composer, focus: $focus, atEnd: $atEnd, fontSize: fontSize, send: send,
                              completion: { completion(snapshot, text: $0) })
                    .id(ComposerKey(goal: desk.goal, chat: desk.activeChat))
                    .frame(minHeight: max(42, fontSize * 3))
                if empty, let suffix {
                    prediction(suffix, key: snapshot).padding(.top, 3)
                }
            }
            if let preview = current, preview.key == snapshot, dismissed != snapshot, snapshot.canAppend {
                if let suffix, !empty {
                    prediction(suffix, key: snapshot)
                }
                if pending == snapshot {
                    ProgressView("Completing draft").controlSize(.mini).font(.caption)
                } else if !empty && !api && preview.guide.canRefine && preview.value.origin == "Local" {
                    Button { refine(preview) } label: { Label("Suggest", systemImage: "sparkles") }
                        .buttonStyle(.plain).help("Complete this draft with Codex").font(.caption).foregroundStyle(.secondary)
                }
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

    private func prediction(_ suffix: String, key: Key) -> some View {
        let text = Text(mathLabel: suffix.trimmed).font(.system(size: fontSize)).lineSpacing(3)
            .foregroundStyle(Theme.secondary).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        return HStack(alignment: .top, spacing: 8) {
            ViewThatFits(in: .vertical) {
                text
                ScrollView { text }
            }
            .frame(maxHeight: min(124, max(68, desk.viewport.height * 0.13)))
            .fixedSize(horizontal: false, vertical: true)
            .contentShape(Rectangle()).onTapGesture { focus = true }
            Button {
                if let value = completion(key, text: desk.composer) {
                    desk.composer += value
                    desk.focusAgent()
                }
            } label: {
                Text("Tab").font(.caption.weight(.medium)).padding(.horizontal, 6).padding(.vertical, 3)
                    .background(Theme.control, in: RoundedRectangle(cornerRadius: 5))
            }.buttonStyle(.plain).help("Insert suggestion")
                .accessibilityLabel("Insert suggestion with Tab. " + suffix)
            Button {
                refinement?.cancel()
                pending = nil
                dismissed = key
            } label: {
                Image(systemName: "xmark").font(.caption).frame(width: 18, height: 18).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Dismiss suggestion").help("Dismiss suggestion")
        }.padding(.leading, 5).padding(.trailing, 2)
    }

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
}
