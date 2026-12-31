import SwiftUI
import VisionKit

extension MobileWorkspace {
    enum PairingResult { case opened, chooseWorkspace }

    func connect(_ code: PairingCode, fromHome: Bool) async throws -> PairingResult {
        switch code {
        case .guest(let value):
            guard !fromHome, let id = folder?.id else {
                throw Problem.message("This code is for a single question. Choose Host on this Mac to open a workspace.")
            }
            nearbySession = try NearbySession(code: value, workspace: id)
        case .invitation(let value):
            try await link.pair(value, as: UIDevice.current.userInterfaceIdiom == .pad ? .iPad : .iPhone)
            guard link.spaces.count == 1, let item = link.spaces.first,
                  (fromHome || item.id == folder?.id), !link.requiresMerge(item.id) else { return .chooseWorkspace }
            try await openHosted(item)
        }
        return .opened
    }
}

struct PairMac: View {
    @Environment(MobileWorkspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    var fromHome = false
    @State private var code = ""
    @State private var failure: String?
    @State private var title = ""
    @State private var scanning = false
    @State private var disconnect = false
    @State private var merging: HostedSpace?
    @State private var working = false
    @FocusState private var entering: Bool

    private var link: MacLink { workspace.link }

    var body: some View {
        NavigationStack {
            Page(maxWidth: 600) {
                if link.paired { browser }
                else { invitation }
                if working || link.connecting { ProgressView("Connecting…") }
                if let message = failure ?? link.problem {
                    Text(message).font(.subheadline).foregroundStyle(Theme.warning)
                }
            }
            .disabled(working)
            .navigationTitle(link.paired ? "Workspaces on Mac" : "Connect to Mac")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() }.disabled(working) } }
            .interactiveDismissDisabled(working)
            .sheet(isPresented: $scanning) {
                NavigationStack {
                    PairingCamera { text in
                        scanning = false
                        if let text { pair(text) }
                        else { failure = "Camera unavailable. Paste the pairing code instead." }
                    }
                    .navigationTitle("Scan the Mac code")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { scanning = false } } }
                }
            }
            .alert("Forget this Mac?", isPresented: $disconnect) {
                Button("Cancel", role: .cancel) {}
                Button("Forget", role: .destructive) { run { try link.forget() } }
            } message: { Text("Saved work stays here. Changes won’t sync until you reconnect.") }
            .alert("Combine with saved work?", isPresented: Binding(get: { merging != nil }, set: { if !$0 { merging = nil } })) {
                Button("Cancel", role: .cancel) {}
                Button("Combine") { if let merging { run { try await open(merging, merge: true) } } }
            } message: {
                Text("This device already has a copy. This sends its revision history, chats and attachments to the host Mac and brings back the latest changes.")
            }
        }
    }

    private var invitation: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("One Mac, all your devices", systemImage: "desktopcomputer")
                .font(.system(.title2, design: .serif, weight: .semibold))
            Text("On the same network, open Formalith on your Mac. Choose File → Connect Devices → Host on this Mac and pair a device.")
                .fixedSize(horizontal: false, vertical: true)
            Panel {
                if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                    Button("Scan code", systemImage: "qrcode.viewfinder") { entering = false; scanning = true }
                        .buttonStyle(ActionStyle(.primary))
                    Divider()
                }
                SecureField("Paste pairing code", text: $code)
                    .focused($entering).textContentType(.oneTimeCode)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.done).onSubmit { pair(PairingCode(code)) }
                    .padding(12).background(Theme.paper, in: RoundedRectangle(cornerRadius: 9))
                Button("Connect") { pair(PairingCode(code)) }.buttonStyle(ActionStyle()).disabled(code.trimmed.isEmpty)
            }
            Subtitle("Open a workspace to keep it available offline. Changes return to the Mac when you reconnect.")
            if !fromHome { Subtitle("For questions only, you can also scan a guest code from the same workspace.") }
        }
    }

    @ViewBuilder private var browser: some View {
        Panel {
            HStack {
                Label(link.status, systemImage: "desktopcomputer").font(.headline)
                Spacer()
                if !link.connected { Button("Retry") { link.reconnect() } }
            }
            Subtitle(link.connected ? "Your edits sync with this Mac. It also runs Codex and the math tools." :
                        "You can still open saved work. Changes will sync when your Mac is available.")
        }
        SectionTitle("Workspaces")
        Panel {
            if link.spaces.isEmpty { Subtitle("No shared workspaces yet.") }
            ForEach(link.spaces) { item in
                Button {
                    if link.requiresMerge(item.id) { merging = item }
                    else { run { try await open(item) } }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "folder")
                        VStack(alignment: .leading, spacing: 4) {
                            Text(mathLabel: item.name).fontWeight(.medium).foregroundStyle(Theme.ink)
                            if link.includes(item.id) { Subtitle("Available offline") }
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.bold())
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }
                .disabled(!fromHome && item.id != workspace.folder?.id)
            }
        }
        if fromHome {
            SectionTitle("Create on Mac")
            Panel {
                TextField("Workspace name", text: $title).submitLabel(.done).onSubmit { create() }
                    .padding(12).background(Theme.paper, in: RoundedRectangle(cornerRadius: 9))
                Button("Create workspace", systemImage: "plus", action: create)
                    .buttonStyle(ActionStyle()).disabled(title.nonempty == nil)
            }.disabled(!link.connected)
        }
        Button("Forget this Mac", role: .destructive) { disconnect = true }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard !working else { return }
        working = true
        failure = nil
        Task {
            defer { working = false }
            do { try await action() } catch { failure = error.localizedDescription }
        }
    }

    private func create() {
        guard let name = title.nonempty else { return }
        run {
            let item = try await link.create(name)
            title = ""
            try await open(item)
        }
    }

    private func pair(_ value: PairingCode?) {
        entering = false
        code = ""
        guard let value else { failure = NearbyFailure.pairing.localizedDescription; return }
        run {
            if try await workspace.connect(value, fromHome: fromHome) == .opened { dismiss() }
        }
    }

    private func open(_ item: HostedSpace, merge: Bool = false) async throws {
        guard fromHome || workspace.folder?.id == item.id else { throw HostFailure.unavailable }
        try await workspace.openHosted(item, merging: merge)
        dismiss()
    }
}

private struct PairingCamera: UIViewControllerRepresentable {
    let receive: (PairingCode?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(receive: receive) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])])
        scanner.delegate = context.coordinator
        Task { @MainActor [weak scanner, weak coordinator = context.coordinator] in
            guard let scanner, let coordinator, coordinator.receive != nil else { return }
            do { try scanner.startScanning() }
            catch { coordinator.finish(scanner, text: nil) }
        }
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        coordinator.receive = nil
        scanner.delegate = nil
        scanner.stopScanning()
    }

    @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var receive: ((PairingCode?) -> Void)?
        init(receive: @escaping (PairingCode?) -> Void) { self.receive = receive }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let code) in items {
                if let value = code.payloadStringValue.flatMap(PairingCode.init) {
                    finish(scanner, text: value)
                    return
                }
            }
        }

        func dataScanner(_ scanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            finish(scanner, text: nil)
        }

        func finish(_ scanner: DataScannerViewController, text: PairingCode?) {
            guard let callback = receive else { return }
            receive = nil
            scanner.stopScanning()
            callback(text)
        }
    }
}
