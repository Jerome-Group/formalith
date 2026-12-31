import SwiftUI
import UniformTypeIdentifiers

struct DictationButton: View {
    @Binding var draft: String
    var inserted: () -> Void = {}
    @State private var showing = false
    @State private var choosingFile = false
    @State private var file: URL?
    @State private var failure: String?

    var body: some View {
        Menu {
            Button("Dictate now", systemImage: "mic") { start() }
            Button("Transcribe audio file…", systemImage: "waveform") { choosingFile = true }
        } label: {
            #if os(macOS)
            Image(systemName: "mic").font(.system(size: 14)).frame(width: 20, height: 25)
            #else
            Label("Dictate", systemImage: "mic")
            #endif
        } primaryAction: { start() }
        #if os(macOS)
        .menuStyle(.borderlessButton).fixedSize()
        .popover(isPresented: $showing) { review.frame(width: 495) }
        #else
        .sheet(isPresented: $showing) { review.presentationDetents([.large]) }
        #endif
        .accessibilityLabel("Dictate or transcribe audio")
        .help("Dictate on this device or choose an audio file")
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.audio]) { result in
            switch result {
            case .success(let url): file = url; showing = true
            case .failure(let error): failure = error.localizedDescription
            }
        }
        .alert("Cannot open audio", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") { failure = nil }
        } message: { Text(failure ?? "") }
    }

    private var review: some View {
        DictationReview(file: file) { text in
            draft = Transcript.inserting(text, into: draft)
            showing = false
            inserted()
        }
    }

    private func start() {
        file = nil
        showing = true
    }
}

struct DictationReview: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @AppStorage("dictation.cleanup") private var cleanByDefault = true
    @StateObject private var session = DictationSession()
    @State private var clean = true
    @State private var edited = ""
    @State private var touched = false
    let file: URL?
    let insert: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(file == nil ? "Dictation" : "Transcribe audio", systemImage: "waveform").font(.headline)
                Spacer()
                Button { session.cancel(); dismiss() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).accessibilityLabel("Close dictation").keyboardShortcut(.cancelAction)
            }
            if let file { Text(file.lastPathComponent).font(.caption).lineLimit(1).truncationMode(.middle) }
            if !session.message.isEmpty {
                HStack(alignment: .firstTextBaseline) {
                    if session.phase == .recording { Image(systemName: "record.circle.fill").foregroundStyle(.red) }
                    else if session.busy { ProgressView().controlSize(.small) }
                    Text(session.message).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            }
            if session.phase == .ready {
                Picker("Transcript", selection: $clean) {
                    Text("Original").tag(false)
                    Text("Cleaned").tag(true)
                }.pickerStyle(.segmented).labelsHidden()
                if clean {
                    TextEditor(text: Binding(get: { edited }, set: { touched = true; edited = $0 }))
                        .font(.body).lineSpacing(4)
                        .padding(6).overlay(RoundedRectangle(cornerRadius: 8).stroke(.secondary.opacity(0.25)))
                        .accessibilityLabel("Edit cleaned transcript")
                } else {
                    transcript
                }
                Text(clean ? "Local cleanup adjusts spacing, pauses and sentence breaks. Check mathematical names and symbols."
                           : "Original speech recognition, before cleanup.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if session.busy {
                transcript
            }
            Text("Audio stays on this device. Only the text you insert will be added to the draft.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Cancel") { session.cancel(); dismiss() }
                Spacer()
                switch session.phase {
                case .preparing, .transcribing: EmptyView()
                case .recording:
                    Button("Stop", systemImage: "stop.fill") { session.stop() }.buttonStyle(.borderedProminent)
                case .missingLanguage:
                    Button("Download language") { session.start(file: file, download: true) }.buttonStyle(.borderedProminent)
                case .failed:
                    Button("Try again") { session.start(file: file) }.buttonStyle(.borderedProminent)
                case .ready:
                    Button("Insert") { insert(clean ? edited : session.raw) }
                        .buttonStyle(.borderedProminent).disabled((clean ? edited : session.raw).nonempty == nil)
                }
            }
        }
        .padding(20)
        #if os(macOS)
        .frame(height: session.busy || session.phase == .ready ? 375 : 215)
        #endif
        .onAppear { clean = cleanByDefault; session.start(file: file) }
        .onDisappear { session.cancel() }
        .onChange(of: session.phase) { _, state in
            if state == .ready { edited = Transcript.clean(session.raw); touched = false }
        }
        .task(id: session.phase == .ready && clean && !touched) {
            guard session.phase == .ready, clean, !touched else { return }
            let initial = Transcript.clean(session.raw)
            guard let formatted = await Transcript.punctuate(initial),
                  !Task.isCancelled, !touched, edited == initial else { return }
            edited = formatted
        }
        .onChange(of: phase) { _, value in
            if value == .background, file == nil {
                if session.phase == .recording { session.stop() }
                else if session.phase == .preparing { session.cancel(); dismiss() }
            }
        }
    }

    private var transcript: some View {
        ScrollViewReader { scroll in
            ScrollView {
                Text(verbatim: session.raw).lineSpacing(4).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).id("words")
            }.onChange(of: session.raw) { _, _ in scroll.scrollTo("words", anchor: .bottom) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(10).background(.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
    }
}
