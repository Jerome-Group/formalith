import AuthenticationServices
import SwiftUI

@MainActor private final class SignInBrowser: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    private var attempt: UUID?
    private weak var window: UIWindow?

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        window ?? ASPresentationAnchor()
    }

    func open(_ url: URL, cancel: @escaping @Sendable () -> Void) throws {
        guard let anchor = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })?.keyWindow else { throw PlanError.callback }
        end()
        window = anchor
        let id = UUID()
        attempt = id
        // The authorized redirect is the installation's loopback endpoint. The browser only reports dismissal.
        let browser = ASWebAuthenticationSession(url: url, callbackURLScheme: nil) { [weak self] _, _ in
            Task { @MainActor in
                guard self?.attempt == id else { return }
                cancel()
            }
        }
        browser.presentationContextProvider = self
        session = browser
        guard browser.start() else { end(); throw PlanError.callback }
    }

    func end() {
        attempt = nil
        session?.cancel()
        session = nil
        window = nil
    }
}

struct PlanSettings: View {
    @Environment(MobileWorkspace.self) private var workspace
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @State private var failure: String?
    @State private var browser = SignInBrowser()
    @State private var operation: Task<Void, Never>?
    @State private var forgetting: PlanRegistration?

    private var plan: ChatGPTPlan { workspace.plan }

    var body: some View {
        NavigationStack {
            Page(maxWidth: 680) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Ask while your Mac is asleep").font(.system(.title2, design: .serif, weight: .semibold))
                    Subtitle("Explain a passage, review a drawing or continue a lesson with your ChatGPT plan. You need an internet connection and an eligible account.")
                }
                if !plan.accounts.isEmpty {
                    SectionTitle("Accounts on this device")
                    Panel {
                        ForEach(plan.accounts) { account in
                            if account.id != plan.accounts.first?.id { Divider() }
                            row(account)
                        }
                        if plan.connected {
                            Divider()
                            PlanUsage()
                        }
                    }
                }
                if plan.connected {
                    Panel {
                        HStack {
                            Text(plan.selectedModel?.label ?? "Choose a model").fontWeight(.medium)
                            Spacer()
                            Button("Refresh", systemImage: "arrow.clockwise") { run { try await plan.refresh() } }
                                .labelStyle(.iconOnly)
                        }
                        if !plan.models.isEmpty {
                            Menu("Change model") {
                                ForEach(plan.models) { model in
                                    Button(model.menuLabel) {
                                        do { try plan.select(model: model); failure = nil }
                                        catch { failure = error.localizedDescription }
                                    }
                                }
                            }
                        }
                    }
                }
                if let failure { Text(failure).font(.subheadline).foregroundStyle(Theme.warning) }
                if plan.working {
                    ProgressView("Connecting…").frame(maxWidth: .infinity, minHeight: 48)
                } else {
                    if !plan.accounts.isEmpty { SectionTitle("Add another account") }
                    Button { signIn(nil) } label: {
                        Text("Continue with ChatGPT").font(.body.weight(.medium))
                            .foregroundStyle(scheme == .dark ? Color.black : .white)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(scheme == .dark ? Color.white : .black, in: Capsule())
                    }.buttonStyle(.plain)
                }
                Subtitle("Select ChatGPT plan when sending a question. Eligible requests count against your plan. Formalith won’t switch to a paid API.")
                SectionTitle("What stays on your device")
                Subtitle("Sign-in stays in this device’s Keychain. Questions, answers, drawings and usage save with the workspace and sync when your Mac reconnects.")
                Subtitle("Use your Mac for workspace changes by the agent, running code, checking Lean proofs and compiling papers.")
            }
            .disabled(plan.working)
            .navigationTitle("ChatGPT plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(plan.working && operation != nil ? "Cancel" : "Done") {
                        operation?.cancel()
                        browser.end()
                        dismiss()
                    }.keyboardShortcut(.cancelAction)
                }
            }
            .task {
                if plan.connected && plan.models.isEmpty && !plan.working { run { try await plan.refresh() } }
            }
            .alert("You’re using your ChatGPT plan", isPresented: Binding(get: { plan.showWelcome }, set: { _ in })) {
                Button("Got it") {
                    do { try plan.acknowledge() }
                    catch { failure = error.localizedDescription }
                }
            } message: {
                Text("Eligible questions you send with ChatGPT use your plan. You can manage usage in ChatGPT settings.")
            }
            .confirmationDialog("Forget this account on this device?", isPresented: Binding(
                get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }), titleVisibility: .visible,
                presenting: forgetting) { account in
                    Button("Forget account", role: .destructive) {
                        do { try plan.forget(account.id) } catch { failure = error.localizedDescription }
                    }
                } message: { _ in Text("Saved chats stay in the workspace. A new sign-in will create a new registration.") }
        }
        .interactiveDismissDisabled(plan.working)
        .onDisappear { operation?.cancel(); browser.end() }
    }

    @ViewBuilder private func row(_ account: PlanRegistration) -> some View {
        let active = account.id == plan.current?.id
        HStack(spacing: 12) {
            Image(systemName: active ? "checkmark.circle.fill" : "person.crop.circle")
                .foregroundStyle(active ? Theme.accent : Theme.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(plan.label(account)).font(.subheadline.weight(.medium))
                Text(active ? "In use" : account.tokens == nil ? "Signed out" : "Signed in")
                    .font(.footnote).foregroundStyle(Theme.secondary)
            }
            Spacer()
            Menu {
                if account.tokens != nil {
                    if !active { Button("Use this account") { run { try await plan.select(account: account.id) } } }
                    Button("Sign in again") { signIn(account.id) }
                    Button("Sign out", role: .destructive) { run { try await plan.signOut(account.id) } }
                } else {
                    Button("Continue with ChatGPT") { signIn(account.id) }
                    Button("Forget account", role: .destructive) { forgetting = account }
                }
            } label: {
                Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
            }.accessibilityLabel("Manage " + plan.label(account))
        }
    }

    private func signIn(_ id: String?) {
        run {
            defer { browser.end() }
            try await plan.connect(returning: id, received: browser.end, browser: browser.open)
        }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard operation == nil, !plan.working else { return }
        failure = nil
        operation = Task {
            defer { operation = nil }
            do { try await action() }
            catch is CancellationError { return }
            catch { failure = error.localizedDescription }
        }
    }
}
