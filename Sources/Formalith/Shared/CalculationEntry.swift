import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import Engines
#else
import PhotosUI
#endif

struct CalculationDraft: Equatable {
    var input = CalculationInput() {
        didSet {
            guard input != oldValue else { return }
            reading = input.localReading()
            failure = nil
            if oldValue.image != input.image { image = input.image.flatMap(CalculationImage.preview) }
        }
    }
    private(set) var image: CGImage?
    var reading: CalculationReading? {
        didSet { expression = reading?.expression ?? "" }
    }
    var expression = "" {
        didSet { exact = ExactNumber.evaluate(expression) }
    }
    private(set) var exact: ExactNumber?
    var failure: String?

    var formula: String? {
        guard let formula = expression.nonempty, CalculatorLanguage.symbols(in: formula) != nil else { return nil }
        return formula
    }

    var edited: Bool { reading?.expression != nil && expression != reading?.expression }
    var checking: Bool { reading?.expression != nil && (reading?.model != nil || input.text.trimmed != reading?.expression) }

    static func == (a: Self, b: Self) -> Bool {
        a.input == b.input && a.reading == b.reading && a.expression == b.expression && a.failure == b.failure
    }
}

struct CalculationEntry: View {
    @Binding var draft: CalculationDraft
    let busy: Bool
    let assistant: String
    var host: String?
    var pair: (() -> Void)?
    let draw: () -> Void
    let interpret: (CalculationInput) -> Void
    let calculate: (String) -> Void
    let stop: () -> Void
    @FocusState private var entering: Bool
    @State private var picker = false
    @State private var loading = false
    #if os(iOS)
    @State private var photo: PhotosPickerItem?
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            editor
                .disabled(busy || loading)
            if let issue = draft.failure {
                Label(issue, systemImage: "exclamationmark.circle").foregroundStyle(Theme.warning)
                    .font(.callout).textSelection(.enabled)
            }
            if draft.input.tooLong {
                Text("Shorten your question to 4,096 bytes.").foregroundStyle(Theme.warning)
            } else if draft.reading?.expression == nil, let reading = draft.reading {
                clarification(reading)
            } else if draft.checking {
                preview
            }
            if !draft.input.empty && !draft.input.tooLong && draft.reading?.variables == nil {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) { destination.fixedSize(); Spacer(minLength: 0); primary.fixedSize() }
                    VStack(alignment: .leading, spacing: 9) { destination; primary }
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.border))
        .fileImporter(isPresented: $picker, allowedContentTypes: [.image]) { result in
            load { try CalculationImage.load(result.get()) }
        }
        #if os(macOS)
        .onAppear { entering = true }
        .onDrop(of: [.image], isTargeted: nil) { items in attach(items) }
        .onPasteCommand(of: [.image]) { _ = attach($0) }
        #else
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            load {
                guard let data = try await item.loadTransferable(type: Data.self) else { throw Problem.message("Choose another photo.") }
                return try CalculationImage.prepare(data)
            }
        }
        #endif
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let image = draft.image {
                HStack(alignment: .top) {
                    Image(decorative: image, scale: 1).resizable().scaledToFit().frame(maxHeight: 205)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    Spacer(minLength: 0)
                    Button("Remove image", systemImage: "xmark.circle.fill") { draft.input.image = nil }
                        .labelStyle(.iconOnly).buttonStyle(ActionStyle(.plain))
                }
            }
            TextField(draft.image == nil ? "Ask a question or type an expression" : "What should I calculate? (optional)",
                      text: $draft.input.text, axis: .vertical)
                .textFieldStyle(.plain).lineLimit(2...7).focused($entering)
                .autocorrectionDisabled().accessibilityLabel("Calculation or question")
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
            ViewThatFits(in: .horizontal) {
                inputTools
                inputTools.labelStyle(.iconOnly)
            }
        }
    }

    private var inputTools: some View {
        HStack(spacing: 14) {
            #if os(macOS)
            Button("Image", systemImage: "photo") { picker = true }
            Button("Paste image", systemImage: "doc.on.clipboard") { pasteImage() }
            #else
            PhotosPicker(selection: $photo, matching: .images) { Label("Photo", systemImage: "photo") }
            Button("Files", systemImage: "folder") { picker = true }.labelStyle(.iconOnly)
            #endif
            Button("Draw", systemImage: "pencil.tip", action: draw)
            DictationButton(draft: $draft.input.text) { entering = true }.labelStyle(.iconOnly)
            Spacer(minLength: 0)
            if loading { ProgressView().controlSize(.small) }
            if !draft.input.empty {
                Button("Clear", systemImage: "xmark.circle") { draft = CalculationDraft(); entering = true }
                    .labelStyle(.iconOnly)
                    #if os(macOS)
                    .reviewControl("clear-calculation")
                    #endif
            }
        }.buttonStyle(.borderless).font(.callout).foregroundStyle(Theme.accent)
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            if draft.edited {
                Label("Edited expression", systemImage: "pencil").font(.callout).foregroundStyle(Theme.accent)
            } else if let text = draft.reading?.message {
                Text(text).font(.callout).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            }
            TextField("Review expression", text: $draft.expression, axis: .vertical)
                .lineLimit(1...6).font(.body.monospaced()).textFieldStyle(.plain)
                .padding(11).background(Theme.paper, in: RoundedRectangle(cornerRadius: 9))
                .disabled(busy).accessibilityLabel("Review expression").autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
            if draft.formula == nil {
                Text("Check parentheses and function names. Use * for multiplication.").font(.caption).foregroundStyle(Theme.warning)
            }
        }
    }

    private func clarification(_ reading: CalculationReading) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(reading.message).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
            if let names = reading.variables {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 55, maximum: 176), alignment: .leading)], alignment: .leading) {
                    ForEach(names, id: \.self) { variable in
                        Button(variable) { draft.reading = draft.input.localReading(choosing: variable) }
                            .buttonStyle(ActionStyle()).disabled(busy)
                    }
                }
            } else {
                Text("Edit the question above, then try again.").font(.callout).foregroundStyle(Theme.secondary)
            }
        }
    }

    private var destination: some View {
        Group {
            if draft.reading?.expression != nil {
                if let model = draft.reading?.model, !draft.edited {
                    Text("\(model) suggested this expression. Check it before running.")
                } else if draft.exact != nil {
                    Text("Exact arithmetic on this device.")
                } else if let host {
                    Text("Runs with SymPy on \(host).")
                } else {
                    #if os(macOS)
                    Text("Runs locally with SymPy. Saved in Results.")
                    #else
                    Text("Only this expression goes to SymPy on your Mac.")
                    #endif
                }
            } else if busy {
                Text("Reading with \(assistant)…")
            } else {
                Text(draft.image == nil ? "Only this question goes to \(assistant)." : "This image and any question go to \(assistant).")
            }
        }.font(.footnote).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var primary: some View {
        if busy {
            HStack { ProgressView().controlSize(.small); Button("Stop", action: stop).buttonStyle(ActionStyle()) }
        } else if let pair {
            Button("Pair with Mac", systemImage: "desktopcomputer", action: pair).buttonStyle(ActionStyle(.primary))
        } else if draft.reading?.expression != nil {
            Button("Calculate", systemImage: "equal") {
                if let value = draft.formula { entering = false; calculate(value) }
            }
            .buttonStyle(ActionStyle(.primary)).disabled(draft.formula == nil || loading)
            .keyboardShortcut(.return, modifiers: [.command])
            #if os(macOS)
            .reviewControl("calculate", value: draft.expression)
            #endif
        } else {
            Button("Interpret", systemImage: "text.viewfinder") {
                entering = false
                interpret(draft.input)
            }
            .buttonStyle(ActionStyle(.primary)).disabled(loading)
            #if os(macOS)
            .reviewControl("read-calculation")
            #endif
        }
    }

    private func load(_ bytes: @escaping @Sendable () async throws -> Data) {
        guard !loading, !busy else { return }
        loading = true
        draft.failure = nil
        Task {
            defer { loading = false }
            do { draft.input.image = try await bytes() }
            catch { draft.failure = error.localizedDescription }
        }
    }

    #if os(macOS)
    private func pasteImage() {
        guard let data = NSPasteboard.general.data(forType: .png) ?? NSPasteboard.general.data(forType: .tiff) else {
            draft.failure = "Copy an image or screenshot first."
            return
        }
        load { try CalculationImage.prepare(data) }
    }

    private func attach(_ items: [NSItemProvider]) -> Bool {
        guard !busy, !loading, let item = items.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }) else { return false }
        load {
            let data: Data = try await withCheckedThrowingContinuation { continuation in
                item.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { bytes, error in
                    if let bytes { continuation.resume(returning: bytes) }
                    else { continuation.resume(throwing: error ?? Problem.message("Cannot attach this image.")) }
                }
            }
            return try CalculationImage.prepare(data)
        }
        return true
    }
    #endif
}

struct CalculationExamples: View {
    var title = "Try an example"
    var choices = CalculationInput.examples
    let select: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 12)], alignment: .leading, spacing: 11) {
                ForEach(choices, id: \.0) { example in
                    Button {
                        select(example.1)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(example.0).font(.callout.weight(.semibold)).foregroundStyle(Theme.accent)
                            Text(mathLabel: example.1).font(.callout).multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(13).frame(maxWidth: .infinity, minHeight: 70, alignment: .leading)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    #if os(macOS)
                    .reviewControl("example-" + example.0.lowercased())
                    #else
                    .accessibilityIdentifier("example-" + example.0.lowercased())
                    #endif
                }
            }
        }
    }
}
