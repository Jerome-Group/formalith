@preconcurrency import AVFoundation
import Combine
import Foundation
@preconcurrency import Speech

@MainActor
final class DictationSession: ObservableObject {
    enum Phase: Equatable {
        case preparing, recording, transcribing, ready, missingLanguage, failed
    }

    @Published private(set) var phase = Phase.preparing
    @Published private(set) var raw = ""
    @Published private(set) var message = ""
    private var job: Task<Void, Never>?
    private var current: UUID?
    private var cancelDecoder: (() -> Void)?
    private var microphone: VoiceInput?

    var busy: Bool { phase == .recording || phase == .preparing || phase == .transcribing }

    func start(file: URL? = nil, download: Bool = false) {
        cancel()
        let id = UUID()
        current = id
        raw = ""
        message = download ? "Preparing the on-device language…" : "Preparing dictation…"
        phase = .preparing
        job = Task { [weak self] in
            guard let self else { return }
            let access = file?.startAccessingSecurityScopedResource() == true
            defer { if access { file?.stopAccessingSecurityScopedResource() } }
            do {
                if #available(iOS 26, macOS 26, *), SpeechTranscriber.isAvailable,
                   let locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current) {
                    try await modern(locale: locale, file: file, download: download, id: id)
                } else {
                    try await legacy(file: file, id: id)
                }
                guard current == id, phase != .missingLanguage else { return }
                finish(error: nil)
            } catch {
                guard current == id else { return }
                finish(error: error)
            }
        }
    }

    func stop() {
        guard phase == .recording else { return }
        phase = .transcribing
        message = "Finishing the transcript…"
        microphone?.stop()
        microphone = nil
    }

    func cancel() {
        current = nil
        job?.cancel()
        job = nil
        microphone?.stop()
        microphone = nil
        cancelDecoder?()
        cancelDecoder = nil
    }

    private func finish(error: Error?) {
        microphone?.stop()
        microphone = nil
        cancelDecoder = nil
        job = nil
        current = nil
        if let error {
            message = (raw.isEmpty ? "" : "Partial transcript. ") + error.localizedDescription
        } else {
            message = raw.isEmpty ? "No speech detected. Try again or choose an audio file." : ""
        }
        phase = raw.isEmpty ? .failed : .ready
    }

    private func listen(_ receive: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
                        finish: @escaping () -> Void) async throws {
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            throw Problem.message("Allow microphone access for Formalith in Privacy & Security, or choose an audio file.")
        }
        try Task.checkCancellation()
        let input = VoiceInput()
        microphone = input
        try input.start(receive: receive, finish: finish)
        phase = .recording
        message = "Listening on this device…"
    }

    @available(iOS 26, macOS 26, *)
    private func modern(locale: Locale, file: URL?, download: Bool, id: UUID) async throws {
        let module = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        let installed = await SpeechTranscriber.installedLocales
        try Task.checkCancellation()
        if !installed.contains(where: { $0.identifier == locale.identifier }) {
            guard download else {
                phase = .missingLanguage
                message = "Apple’s local speech model for \(locale.localizedString(forIdentifier: locale.identifier) ?? locale.identifier) needs a download."
                return
            }
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
                cancelDecoder = { request.progress.cancel() }
                try await request.downloadAndInstall()
            }
        }
        try Task.checkCancellation()
        let analyzer = SpeechAnalyzer(modules: [module])
        cancelDecoder = { Task { await analyzer.cancelAndFinishNow() } }
        let updates = Task {
            var transcript = Transcript()
            for try await result in module.results {
                guard self.current == id else { return }
                transcript.receive(String(result.text.characters), final: result.isFinal)
                self.raw = transcript.raw
            }
        }
        do {
            let last: CMTime?
            if let file {
                message = "Transcribing on this device…"
                phase = .transcribing
                last = try await analyzer.analyzeSequence(from: AVAudioFile(forReading: file))
            } else {
                guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
                    throw Problem.message("This device does not have a compatible speech format.")
                }
                try await analyzer.prepareToAnalyze(in: format)
                try Task.checkCancellation()
                let (audio, continuation) = AsyncThrowingStream<AnalyzerInput, Error>.makeStream(bufferingPolicy: .bufferingOldest(120))
                let converter = VoiceConverter(format: format, continuation: continuation)
                try await listen({ converter.receive($0) }, finish: { continuation.finish() })
                last = try await analyzer.analyzeSequence(audio)
            }
            if let last { try await analyzer.finalizeAndFinish(through: last) }
            else { await analyzer.cancelAndFinishNow() }
            try await updates.value
        } catch {
            updates.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }
    }

    private func legacy(file: URL?, id: UUID) async throws {
        guard let service = SFSpeechRecognizer(locale: .current), service.supportsOnDeviceRecognition else {
            throw Problem.message("On-device dictation is unavailable for this language. Check the device’s dictation language and offline support.")
        }
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        try Task.checkCancellation()
        guard status == .authorized else { throw Problem.message("Allow Speech Recognition for Formalith in Privacy & Security.") }
        let request: SFSpeechRecognitionRequest
        if let file {
            message = "Transcribing on this device…"
            phase = .transcribing
            request = SFSpeechURLRecognitionRequest(url: file)
        } else { request = SFSpeechAudioBufferRecognitionRequest() }
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        let (events, continuation) = AsyncThrowingStream<String, Error>.makeStream()
        let task = service.recognitionTask(with: request) { result, error in
            if let result {
                continuation.yield(result.bestTranscription.formattedString)
                if result.isFinal { continuation.finish() }
            }
            if let error { continuation.finish(throwing: error) }
        }
        cancelDecoder = { task.cancel(); continuation.finish() }
        defer { task.cancel() }
        if let buffers = request as? SFSpeechAudioBufferRecognitionRequest {
            try await listen({ buffers.append($0) }, finish: { buffers.endAudio() })
        }
        for try await text in events {
            guard current == id else { return }
            raw = text
        }
    }
}

@MainActor
private final class VoiceInput {
    private let engine = AVAudioEngine()
    private var end: (() -> Void)?
    private var interruption: NSObjectProtocol?
    #if os(iOS)
    private var active = false
    #endif

    func start(receive: @escaping @Sendable (AVAudioPCMBuffer) -> Void, finish: @escaping () -> Void) throws {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement)
        try session.setActive(true)
        active = true
        #endif
        let node = engine.inputNode
        let format = node.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0, node.inputFormat(forBus: 0).channelCount > 0 else {
            throw Problem.message("Connect a microphone and try again.")
        }
        end = finish
        node.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in receive(buffer) }
        engine.prepare()
        try engine.start()
        interruption = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                               object: engine, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.stop() }
        }
    }

    func stop() {
        if let interruption { NotificationCenter.default.removeObserver(interruption); self.interruption = nil }
        if let end {
            self.end = nil
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            end()
        }
        #if os(iOS)
        if active {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            active = false
        }
        #endif
    }
}

@available(iOS 26, macOS 26, *)
final class VoiceConverter: @unchecked Sendable {
    private let format: AVAudioFormat
    private let continuation: AsyncThrowingStream<AnalyzerInput, Error>.Continuation
    private var converter: AVAudioConverter?

    init(format: AVAudioFormat, continuation: AsyncThrowingStream<AnalyzerInput, Error>.Continuation) {
        self.format = format
        self.continuation = continuation
    }

    func receive(_ buffer: AVAudioPCMBuffer) {
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
            converter?.primeMethod = .none
        }
        let size = ceil(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 32
        guard let converter, let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(size)) else {
            continuation.finish(throwing: Problem.message("Cannot convert this microphone’s audio format."))
            return
        }
        var supplied = false
        var error: NSError?
        let result = converter.convert(to: output, error: &error) { _, status in
            guard !supplied else { status.pointee = .noDataNow; return nil }
            supplied = true
            status.pointee = .haveData
            return buffer
        }
        if let error { continuation.finish(throwing: error); return }
        guard result != .error else { continuation.finish(throwing: Problem.message("Audio conversion stopped.")); return }
        guard output.frameLength > 0 else { return }
        if case .dropped = continuation.yield(AnalyzerInput(buffer: output)) {
            continuation.finish(throwing: Problem.message("Speech recognition fell behind. Review the partial transcript."))
        }
    }
}
