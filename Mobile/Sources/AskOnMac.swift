import SwiftUI
import VisionKit

struct ReadingExcerpt: Identifiable {
    let id = UUID()
    let record: UUID
    let revision: String
    let title: String
    let text: String

    init(_ saved: Saved, text: String, page: String? = nil) {
        record = saved.id
        revision = saved.revision
        title = [saved.title, page].compactMap { $0 }.joined(separator: " · ")
        self.text = String(text.trimmed.prefix(3_000))
    }
}

struct AskOnMac: View {
    private enum Field { case passage, question, code }

    @Environment(MobileWorkspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: Field?
    let excerpt: ReadingExcerpt
    @State private var passage: String
    @State private var editing = false
    @State private var question = ""
    @State private var failure: (any Error)?
    @State private var answer: NearbyReply?
    @State private var request: Task<Void, Never>?
    @State private var scanning = false
    @State private var code = ""

    private var disconnected: Bool { failure as? NearbyFailure == .disconnected }

    init(excerpt: ReadingExcerpt) {
        self.excerpt = excerpt
        _passage = State(initialValue: excerpt.text)
    }

    var body: some View {
        NavigationStack {
            List {
                if let answer {
                    Section {
                        MathText(question)
                        MathText(parts: [MathPart(lesson: answer.answer)])
                        Subtitle([answer.model, answer.effort, "Codex"].compactMap { $0 }.joined(separator: " · "))
                        if let value = answer.usage { CostDisclosure(value: value, saved: false) }
                        Button("Ask another question") { self.answer = nil; question = "" }
                    }
                } else {
                    Section {
                        Button(editing ? "Preview passage" : "Edit passage") {
                            editing.toggle()
                            focus = editing ? .passage : nil
                        }
                        if editing || passage.trimmed.isEmpty {
                            TextField("Passage", text: $passage, axis: .vertical)
                                .font(.body.monospaced()).lineLimit(4...12)
                                .focused($focus, equals: .passage)
                                .accessibilityLabel("Passage")
                        } else { MathText(passage) }
                        TextField("What would you like explained?", text: $question, axis: .vertical)
                            .lineLimit(2...5).focused($focus, equals: .question).accessibilityLabel("Question")
                        DictationButton(draft: $question) { focus = .question }
                    } header: {
                        Text(excerpt.title).textCase(nil)
                    } footer: {
                        Text("Review the text, especially formulas. Only this excerpt and your question go to Codex through your Mac. The answer stays here until you close it.")
                    }
                    .disabled(request != nil)
                    if let failure {
                        Text(failure.localizedDescription).font(.subheadline).foregroundStyle(.red)
                    }
                    if let session = workspace.nearbySession {
                        Section {
                            if let request {
                                HStack {
                                    ProgressView("Asking on Mac")
                                    Spacer()
                                    Button("Stop", role: .cancel) { request.cancel() }
                                }
                            } else {
                                Button(disconnected ? "Try again" : "Ask", systemImage: "arrow.up.circle.fill") { submit(session) }
                                    .disabled(passage.trimmed.isEmpty || question.trimmed.isEmpty)
                                Button(disconnected ? "Use another code" : "Forget code", role: disconnected ? nil : .destructive) {
                                    workspace.nearbySession = nil
                                    failure = nil
                                }
                            }
                        } footer: {
                            Text("The Mac checks the code when you ask. Uses your Codex subscription with tools and editing off.")
                        }
                    } else {
                        pairControls
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden)
            .background(Theme.paper)
            .navigationTitle("Ask on Mac")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .onDisappear { request?.cancel() }
        .sheet(isPresented: $scanning) {
            NavigationStack {
                PairingCamera { text in
                    scanning = false
                    if let text { pair(text) }
                    else { failure = Problem.message("Camera unavailable. Paste the pairing code instead.") }
                }
                .navigationTitle("Scan the Mac code")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { scanning = false } } }
            }
        }
    }

    private var pairControls: some View {
        Section("Pair for this workspace") {
            Text("On the same network, open this workspace in Formalith on your Mac. Choose File → Connect iPhone or iPad → Start pairing.")
                .font(.subheadline)
            if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                Button("Scan code", systemImage: "qrcode.viewfinder") { scanning = true }
            }
            HStack {
                SecureField("Pairing code", text: $code)
                    .focused($focus, equals: .code)
                    .textContentType(.oneTimeCode).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Use code") { pair(code) }.disabled(code.isEmpty).buttonStyle(.borderless)
            }
        }
    }

    private func pair(_ value: String) {
        focus = nil
        defer { code = "" }
        guard let workspaceID = workspace.folder?.id else { return }
        do {
            workspace.nearbySession = try NearbySession(code: value, workspace: workspaceID)
            failure = nil
        } catch { failure = error }
    }

    private func submit(_ session: NearbySession) {
        guard let id = workspace.folder?.id, request == nil else { return }
        focus = nil
        let message = NearbyQuestion(workspace: id, record: excerpt.record, revision: excerpt.revision,
                                     passage: passage.trimmed, question: question.trimmed)
        failure = nil
        request = Task {
            defer { request = nil }
            do {
                let result = try await session.ask(message)
                try Task.checkCancellation()
                answer = result
            } catch {
                if !Task.isCancelled { failure = error }
            }
        }
    }
}

private struct PairingCamera: UIViewControllerRepresentable {
    let receive: (String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(receive: receive) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])])
        scanner.delegate = context.coordinator
        Task { @MainActor in
            do { try scanner.startScanning() }
            catch { context.coordinator.finish(scanner, text: nil) }
        }
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var receive: ((String?) -> Void)?
        init(receive: @escaping (String?) -> Void) { self.receive = receive }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let code) in items {
                if let value = code.payloadStringValue, value.hasPrefix("Formalith1.") {
                    finish(scanner, text: value)
                    return
                }
            }
        }

        func dataScanner(_ scanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            finish(scanner, text: nil)
        }

        func finish(_ scanner: DataScannerViewController, text: String?) {
            scanner.stopScanning()
            receive?(text)
            receive = nil
        }
    }
}
