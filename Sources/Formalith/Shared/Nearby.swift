import CryptoKit
import Foundation
import Network
import Security

struct NearbyQuestion: Codable, Equatable, Sendable {
    static let passageLimit = 12_000
    static let questionLimit = 3_000

    let workspace: UUID
    let record: UUID
    let revision: String
    let passage: String
    let question: String
    var sketchPNG: Data?
    var model: HostModel?

    func exchange(_ reply: NearbyReply, in chat: UUID, origin: Reference, sketch: Reference? = nil) throws -> Turn {
        guard record == origin.record, revision == origin.revision else { throw NearbyFailure.unavailable }
        guard (sketch == nil) == (sketchPNG == nil),
              sketchPNG == nil || reply.receivedSketch == true else { throw NearbyFailure.sketch }
        return Turn(mode: .discuss, question: question, answer: reply.answer, passage: origin, status: .finished,
                    provider: "Codex · " + reply.model, chatID: chat, sketch: sketch, submittedExcerpt: passage)
    }

    func validate(for id: UUID) throws {
        guard id == workspace else { throw NearbyFailure.workspace }
        if let sketchPNG, !Sketch.isPreview(sketchPNG) { throw NearbyFailure.sketch }
        guard !passage.trimmed.isEmpty, passage.utf8.count <= Self.passageLimit,
              !question.trimmed.isEmpty, question.utf8.count <= Self.questionLimit else { throw NearbyFailure.length }
    }
}

struct NearbyReply: Codable, Sendable {
    let answer: String
    let model: String
    let effort: String?
    var usage: UsageTotals?
    var receivedSketch: Bool?
}

enum NearbyFailure: String, LocalizedError, Codable {
    case pairing, workspace, length, disconnected, unavailable, busy, account, reply, sketch
    case image, expression, calculator

    var errorDescription: String? {
        switch self {
        case .image: "Attach a smaller image and try again."
        case .expression: "SymPy couldn’t evaluate this expression. Check the variables, parentheses and function names."
        case .calculator: "No calculation returned. Check that your Mac has the latest Formalith and its Python tools."
        case .pairing: "Use the pairing code shown in Formalith on your Mac."
        case .workspace: "Open the same workspace on both devices and pair again."
        case .length: "Select a shorter passage and enter a short question."
        case .disconnected: "No reply from your Mac. Check that both devices share a network and allow Local Network for Formalith. On the Mac, check that Formalith can accept incoming connections. If pairing ended, use a new code."
        case .unavailable: "This version is missing, in conflict or excluded on the Mac. Check the record and merge any changes."
        case .busy: "The Mac is already answering a question. Try again in a moment."
        case .account: "Select the Codex subscription and check sign-in on the Mac."
        case .sketch: "The sketch could not be read. Update both apps and save the sketch again before asking."
        case .reply: "The Mac could not complete this answer. Check Codex on the Mac."
        }
    }
}

enum NearbyResponse: Codable {
    case success(NearbyReply)
    case calculation(CalculationResponse)
    case failure(NearbyFailure)
}

struct DeviceChannel: Sendable {
    enum Purpose: String, Sendable {
        case reading = "Formalith1"
        case invitation = "Formalith2"
        case device = "FormalithDevice2"
    }

    let purpose: Purpose
    let scope: UUID
    let id: UUID
    var name: String { id.uuidString }
    private let key: SymmetricKey

    init(_ purpose: Purpose, scope: UUID) {
        self.purpose = purpose
        self.scope = scope
        id = UUID()
        key = SymmetricKey(size: .bits256)
    }

    var code: String {
        let material = key.withUnsafeBytes { Data($0).base64EncodedString() }
        return [purpose.rawValue, scope.uuidString, name, material].joined(separator: ".")
    }

    init(code: String, purpose: Purpose) throws {
        let parts = code.trimmed.components(separatedBy: ".")
        guard parts.count == 4, parts[0] == purpose.rawValue, let id = UUID(uuidString: parts[1]),
              let service = UUID(uuidString: parts[2]), let bytes = Data(base64Encoded: parts[3]),
              bytes.count == 32 else { throw NearbyFailure.pairing }
        self.purpose = purpose
        scope = id
        self.id = service
        key = SymmetricKey(data: bytes)
    }

    func parameters(loopback: Bool) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let identity = Data((purpose == .reading ? "Formalith v1" : purpose.rawValue).utf8)
        sec_protocol_options_add_pre_shared_key(tls.securityProtocolOptions,
            key.withUnsafeBytes { DispatchData(bytes: $0) } as __DispatchData,
            identity.withUnsafeBytes { DispatchData(bytes: $0) } as __DispatchData)
        sec_protocol_options_append_tls_ciphersuite(tls.securityProtocolOptions,
            tls_ciphersuite_t(rawValue: TLS_PSK_WITH_AES_128_GCM_SHA256)!)
        let options = NWParameters(tls: tls)
        options.acceptLocalOnly = true
        if loopback { options.requiredInterfaceType = .loopback }
        return options
    }

    func connect(loopback: Bool) -> NWConnection {
        let service = NWEndpoint.service(name: name, type: NearbySession.service, domain: "local.", interface: nil)
        let connection = NWConnection(to: service, using: parameters(loopback: loopback))
        connection.start(queue: .global(qos: .userInitiated))
        return connection
    }
}

enum PairingCode: Sendable {
    case invitation(String)
    case guest(String)

    init?(_ text: String) {
        let value = text.trimmed
        if (try? DeviceChannel(code: value, purpose: .invitation)) != nil {
            self = .invitation(value)
        } else if (try? DeviceChannel(code: value, purpose: .reading)) != nil {
            self = .guest(value)
        } else {
            return nil
        }
    }
}

struct NearbySession: Sendable {
    static let service = "_formalith._tcp"
    private let channel: DeviceChannel

    var workspace: UUID { channel.scope }
    var name: String { channel.name }
    var code: String { channel.code }

    init(workspace: UUID) {
        channel = DeviceChannel(.reading, scope: workspace)
    }

    init(code: String, workspace: UUID) throws {
        channel = try DeviceChannel(code: code, purpose: .reading)
        guard channel.scope == workspace else { throw NearbyFailure.workspace }
    }

    func parameters(loopback: Bool) -> NWParameters { channel.parameters(loopback: loopback) }

    func ask(_ message: NearbyQuestion, loopback: Bool = false) async throws -> NearbyReply {
        guard case .success(let result) = try await exchange(.question(message), loopback: loopback) else { throw NearbyFailure.reply }
        if message.sketchPNG != nil, result.receivedSketch != true { throw NearbyFailure.sketch }
        return result
    }

    func calculate(_ step: NearbyCalculation.Step, loopback: Bool = false) async throws -> CalculationResponse {
        let message = NearbyCalculation(workspace: workspace, calculation: step)
        guard case .calculation(let result) = try await exchange(.calculator(message), loopback: loopback) else {
            throw NearbyFailure.calculator
        }
        return try result.checked(for: step)
    }

    private func exchange(_ message: NearbyMessage, loopback: Bool) async throws -> NearbyResponse {
        try message.validate(for: workspace)
        let connection = channel.connect(loopback: loopback)
        do {
            defer { connection.cancel() }
            try await connection.withDeadline(.seconds(12)) { try await connection.writeFrame(message) }
            let response: NearbyResponse = try await connection.withDeadline(.seconds(100)) { try await connection.readFrame() }
            try Task.checkCancellation()
            if case .failure(let failure) = response { throw failure }
            return response
        } catch {
            try Task.checkCancellation()
            throw error as? NearbyFailure ?? NearbyFailure.disconnected
        }
    }
}

extension NWConnection {
    func withDeadline<T: Sendable>(_ time: Duration, _ perform: @Sendable @escaping () async throws -> T) async throws -> T {
        try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: T.self) { group in
                group.addTask { try await perform() }
                group.addTask {
                    try await Task.sleep(for: time)
                    throw NearbyFailure.disconnected
                }
                defer { group.cancelAll() }
                do {
                    guard let first = try await group.next() else { throw CancellationError() }
                    return first
                } catch {
                    self.cancel()
                    throw error
                }
            }
        } onCancel: { self.cancel() }
    }

    func writeFrame(_ message: some Encodable, limit: Int = 65_536) async throws {
        let data = try JSONEncoder().encode(message)
        guard data.count <= (message is NearbyMessage ? 4_000_000 : limit) else { throw NearbyFailure.length }
        let header = withUnsafeBytes(of: UInt32(data.count).bigEndian) { Data($0) }
        try await writeBytes(header + data)
    }

    func writeBytes(_ bytes: Data) async throws {
        try await withCheckedThrowingContinuation { (pending: CheckedContinuation<Void, Error>) in
            send(content: bytes, completion: .contentProcessed { error in
                if let error { pending.resume(throwing: error) }
                else { pending.resume() }
            })
        }
    }

    func readFrame<T: Decodable>(limit: Int = 65_536) async throws -> T {
        let length = try await readBytes(4).reduce(0) { $0 * 256 + Int($1) }
        guard (1...(T.self == NearbyMessage.self ? 4_000_000 : limit)).contains(length) else { throw NearbyFailure.length }
        return try JSONDecoder().decode(T.self, from: try await readBytes(length))
    }

    func readBytes(_ count: Int) async throws -> Data {
        var bytes = Data()
        while bytes.count < count {
            let remaining = count - bytes.count
            let chunk: Data = try await withCheckedThrowingContinuation { pending in
                receive(minimumIncompleteLength: 1, maximumLength: remaining) { data, _, _, _ in
                    if let data, !data.isEmpty { pending.resume(returning: data) }
                    else { pending.resume(throwing: NearbyFailure.disconnected) }
                }
            }
            bytes.append(chunk)
        }
        return bytes
    }
}
