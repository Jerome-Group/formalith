import SwiftUI

struct PlanChoice {
    let account: String
    let model: PlanModel
}

extension ChatGPTPlan {
    var choice: PlanChoice? {
        guard connected, let current, let selectedModel else { return nil }
        return PlanChoice(account: current.id, model: selectedModel)
    }
}

extension MobileWorkspace {
    func submitDirect(_ draft: Turn, in chat: Saved, using selection: PlanChoice, progress: WorkProgress) async throws -> Saved {
        guard let id = folder?.id, !busy else { throw HostFailure.busy }
        let lesson = try await disk.prepareLesson(draft, in: chat, workspace: id)
        try Task.checkCancellation()
        progress.model = selection.model.label
        progress.phase = "Asking with ChatGPT…"
        let start = Date.now
        let answer = try await plan.answer(lesson.prompt, account: selection.account, model: selection.model) {
            await progress.preview($0)
        }
        let (session, saved) = try await disk.saveAnswer(answer, for: lesson, seconds: Date().timeIntervalSince(start))
        guard folder?.id == id else { throw HostFailure.stale }
        accept(session)
        if saved.id != chat.id { notice = "This chat changed. We saved the other answer separately in Chats." }
        return saved
    }
}

struct PlanConnection: View {
    @Environment(MobileWorkspace.self) private var workspace
    @State private var presenting = false
    var body: some View {
        Button {
            presenting = true
        } label: {
            HStack {
                Label("ChatGPT plan", systemImage: "bubble.left.and.text.bubble.right")
                Spacer()
                Text(workspace.plan.connected ? "Connected" : "Set up").font(.subheadline).foregroundStyle(Theme.secondary)
                Image(systemName: "chevron.right").font(.caption)
            }.frame(minHeight: 35).contentShape(Rectangle())
        }
        .sheet(isPresented: $presenting) { PlanSettings().environment(workspace) }
    }
}

struct PlanControls: View {
    @Environment(MobileWorkspace.self) private var workspace
    @Binding var direct: Bool
    @State private var settings = false
    @State private var failure: String?

    private var plan: ChatGPTPlan { workspace.plan }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if plan.connected {
                Picker("Send via", selection: $direct) {
                    Text("Mac").tag(false)
                    Text("ChatGPT plan").tag(true)
                }.pickerStyle(.segmented).disabled(plan.working)
            } else {
                Button("Use ChatGPT without a Mac", systemImage: "bubble.left.and.text.bubble.right") { settings = true }
                    .font(.subheadline.weight(.medium)).frame(minHeight: 36)
            }
            if direct && plan.connected {
                ViewThatFits(in: .horizontal) {
                    HStack { planMenus }
                    VStack(alignment: .leading, spacing: 8) { planMenus }
                }.font(.subheadline)
                if let failure { Text(failure).foregroundStyle(Theme.warning).font(.footnote) }
                PlanUsage()
                if !plan.limitReached {
                    Text("Sends this question, the attached excerpt, page images or drawing, and up to six earlier exchanges. Answers save in Chats. No tools or workspace edits.")
                        .font(.footnote).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .sheet(isPresented: $settings, onDismiss: { direct = plan.connected }) { PlanSettings().environment(workspace) }
        .task(id: direct) {
            if direct && plan.connected && plan.models.isEmpty && !plan.working {
                do { try await plan.refresh(); failure = nil }
                catch { if !Task.isCancelled { failure = error.localizedDescription } }
            }
        }
    }

    @ViewBuilder private var planMenus: some View {
        if plan.working && plan.models.isEmpty { ProgressView().controlSize(.small) }
        else if !plan.models.isEmpty {
            Menu {
                ForEach(plan.models) { model in
                    Button {
                        do { try plan.select(model: model); failure = nil }
                        catch { failure = error.localizedDescription }
                    } label: {
                        if model == plan.selectedModel { Label(model.menuLabel, systemImage: "checkmark") }
                        else { Text(model.menuLabel) }
                    }
                }
            } label: {
                Label(plan.selectedModel?.label ?? "Choose model", systemImage: "chevron.up.chevron.down")
                    .fontWeight(.semibold).fixedSize(horizontal: true, vertical: false)
            }.disabled(plan.working)
        } else {
            Button("Reload models") {
                Task {
                    do { try await plan.refresh(); failure = nil }
                    catch { failure = error.localizedDescription }
                }
            }
        }
        Button { settings = true } label: {
            Label(plan.currentLabel, systemImage: "person.crop.circle").foregroundStyle(Theme.secondary)
        }
    }
}

struct PlanUsage: View {
    @Environment(MobileWorkspace.self) private var workspace

    var body: some View {
        if workspace.plan.limitReached {
            VStack(alignment: .leading, spacing: 8) {
                Text("You’ve reached a ChatGPT plan limit.").font(.subheadline.weight(.medium))
                Text("Check your plan and app limits. Your question is saved. Retry when usage is available.")
                    .font(.footnote).foregroundStyle(Theme.secondary)
                Link("Manage usage", destination: ChatGPTPlan.usage).buttonStyle(ActionStyle(.primary))
            }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { summary }
                VStack(alignment: .leading, spacing: 5) { summary }
            }.font(.footnote)
        }
    }

    @ViewBuilder private var summary: some View {
        Text("Using ChatGPT plan").foregroundStyle(Theme.secondary)
        Link("Manage usage", destination: ChatGPTPlan.usage).foregroundStyle(Theme.accent)
    }
}
