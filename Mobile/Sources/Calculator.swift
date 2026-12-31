import SwiftUI

struct MobileCalculator: View {
    @Environment(MobileWorkspace.self) private var workspace
    @State private var draft = CalculationDraft()
    @State private var drawing: SketchDraft?
    @State private var pairing = false
    @State private var request: Task<Void, Never>?
    @State private var answer: ComputedValue?
    @State private var saved: UUID?

    var body: some View {
        Page(maxWidth: 795) {
            VStack(alignment: .leading, spacing: 5) {
                SectionTitle("Check a calculation")
                Subtitle("Calculate fractions, powers and combinations here. Connect to your Mac for algebra, drawings or photos.")
            }
            CalculationEntry(draft: $draft, busy: request != nil,
                             assistant: MathProfile.routineModel + " · " + MathProfile.routineEffort + " on your Mac",
                             pair: workspace.mac == nil && draft.exact == nil ? { pairing = true } : nil,
                             draw: { drawing = workspace.newDrawing() },
                             interpret: { send(.interpret($0)) }, calculate: calculate, stop: { request?.cancel() })
            if let answer, answer.expression == draft.formula {
                Panel {
                    Label(answer.onDevice ? "Computed here" : "Computed on Mac", systemImage: "checkmark.circle")
                        .foregroundStyle(Theme.accent).font(.headline)
                    MathText("$$\n" + (answer.work ?? answer.latex) + "\n$$")
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(answer.value)
                    Button("Copy result", systemImage: "doc.on.doc") { UIPasteboard.general.string = answer.value }.font(.callout)
                    if let saved {
                        NavigationLink("View in Results", value: Destination.record(saved)).buttonStyle(ActionStyle())
                    } else {
                        Button("Save in Results", systemImage: "tray.and.arrow.down") { save(answer) }
                            .buttonStyle(ActionStyle()).disabled(workspace.busy)
                    }
                }
            }
            if draft.input.empty {
                CalculationExamples(title: "On this device", choices: CalculationInput.arithmeticExamples) {
                    draft.input = CalculationInput(text: $0)
                }
                CalculationExamples(title: "With your Mac", choices: CalculationInput.symbolicExamples) {
                    draft.input = CalculationInput(text: $0)
                }
            }
            if workspace.nearbySession != nil {
                Menu("Mac connection", systemImage: "desktopcomputer") {
                    Button("Pair again") { pairing = true }
                    Button("Forget code", role: .destructive) { workspace.nearbySession = nil }
                }.disabled(request != nil)
            }
            NavigationLink(value: Destination.shelf(.results)) {
                Label("Previous results", systemImage: "clock.arrow.circlepath")
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: $pairing) { PairMac() }
        .fullScreenCover(item: $drawing) { page in
            MobileSketchPad(draft: page, label: "Save & attach") { item in
                drawing = nil
                guard let digest = item?.record.content.note?.sketch?.preview else { return }
                Task {
                    do {
                        let data = try await workspace.disk.data(digest)
                        draft.input.image = try CalculationImage.prepare(data)
                    } catch { draft.failure = error.localizedDescription }
                }
            }
        }
        .onChange(of: draft.expression) { _, value in
            if answer?.expression != value { answer = nil; saved = nil }
        }
        .onDisappear { request?.cancel() }
        #if DEBUG
        #if targetEnvironment(simulator)
        .task { await verifyPairingIfRequested() }
        #endif
        .onAppear {
            let args = ProcessInfo.processInfo.arguments
            if args.contains("--formalith-demo"), args.contains("--formalith-calculator-review") {
                draft.input = CalculationInput(text: "Integrate x² from 0 to 1")
            }
        }
        #endif
    }

    #if DEBUG && targetEnvironment(simulator)
    private func verifyPairingIfRequested() async {
        let args = CommandLine.arguments
        guard args.contains("--formalith-demo"), args.contains("--formalith-audit"),
              let index = args.firstIndex(of: "--check-pairing"), args.indices.contains(index + 1),
              let run = UUID(uuidString: args[index + 1]), let folder = workspace.folder else { return }
        let root = URL.cachesDirectory.appendingPathComponent(run.uuidString)
        let code = root.appendingPathExtension("pair")
        let reply = root.appendingPathExtension("result")
        do {
            try folder.id.uuidString.utf8Data.write(to: root, options: .atomic)
            let limit = ContinuousClock.now + .seconds(25)
            while ContinuousClock.now < limit && !FileManager.default.fileExists(atPath: code.path) {
                try await Task.sleep(for: .milliseconds(120))
            }
            let key = try String(contentsOf: code, encoding: .utf8)
            try FileManager.default.removeItem(at: code)
            workspace.nearbySession = try NearbySession(code: key, workspace: folder.id)
            draft.input.text = "Integrate x² from 0 to 1"
            guard draft.expression == "integrate(x^2, (x, 0, 1))" else { throw NearbyFailure.expression }
            draft.expression = "integrate(x^3, (x, 0, 1))"
            guard let revised = draft.formula else { throw NearbyFailure.expression }
            send(.evaluate(revised))
            await request?.value
            guard let answer, answer.expression == revised else {
                throw Problem.message(draft.failure ?? "The device displayed no result.")
            }
            try Codec.encode(answer).write(to: reply, options: .atomic)
        } catch {
            try? error.localizedDescription.utf8Data.write(to: reply, options: .atomic)
        }
    }
    #endif

    private func calculate(_ formula: String) {
        guard request == nil, formula == draft.formula else { return }
        if let local = ComputedValue.local(formula) {
            draft.failure = nil
            saved = nil
            answer = local
        } else {
            send(.evaluate(formula))
        }
    }

    private func send(_ step: NearbyCalculation.Step) {
        guard let mac = workspace.mac, request == nil, workspace.folder?.id == mac.workspace else { return }
        let input = draft.input
        draft.failure = nil
        answer = nil
        saved = nil
        request = Task {
            defer { request = nil }
            do {
                let response = try await mac.calculate(step)
                guard input == draft.input, !Task.isCancelled, workspace.folder?.id == mac.workspace,
                      workspace.mac?.identity == mac.identity else { return }
                switch response {
                case .review(let reading): draft.reading = reading
                case .computed(let result):
                    if draft.formula == result.expression { answer = result }
                }
            } catch {
                if !Task.isCancelled, input == draft.input { draft.failure = error.localizedDescription }
            }
        }
    }

    private func save(_ result: ComputedValue) {
        guard let id = workspace.folder?.id else { return }
        Task {
            _ = await workspace.run {
                let (session, item) = try await workspace.disk.saveCalculation(result, in: id)
                if answer?.started == result.started, answer?.expression == result.expression { saved = item.id }
                return session
            }
        }
    }
}
