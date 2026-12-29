import CryptoKit
import Foundation
import Network
import Security

struct NearbyQuestion: Codable, Equatable, Sendable {
    let workspace: UUID
    let record: UUID
    let revision: String
    let passage: String
    let question: String

    func validate(for id: UUID) throws {
        guard id == workspace else { throw NearbyFailure.workspace }
        guard !passage.trimmed.isEmpty, passage.utf8.count <= 12_000,
              !question.trimmed.isEmpty, question.utf8.count <= 3_000 else { throw NearbyFailure.length }
    }
}

struct NearbyReply: Codable, Sendable {
    let answer: String
    let model: String
    let effort: String?
    var usage: UsageTotals?
}

enum NearbyFailure: String, LocalizedError, Codable {
    case pairing, workspace, length, disconnected, unavailable, busy, account, reply

    var errorDescription: String? {
        switch self {
        case .pairing: "Use the pairing code shown in Formalith on your Mac."
        case .workspace: "Open the same workspace on both devices and pair again."
        case .length: "Select a shorter passage and enter a short question."
        case .disconnected: "No reply from your Mac. Check that both devices share a network and allow Local Network for Formalith. On the Mac, check that Formalith can accept incoming connections. If pairing ended, use a new code."
        case .unavailable: "This version is missing, in conflict or excluded on the Mac. Check the record and merge any changes."
        case .busy: "The Mac is already answering a question. Try again in a moment."
        case .account: "Select the Codex subscription and check sign-in on the Mac."
        case .reply: "The Mac could not complete this answer. Check Codex on the Mac."
        }
    }
}

enum NearbyResponse: Codable {
    case success(NearbyReply)
    case failure(NearbyFailure)
}

struct NearbySession: Sendable {
    static let service = "_formalith._tcp"
    let workspace: UUID
    let name: String
    private let key: SymmetricKey

    init(workspace: UUID) {
        self.workspace = workspace
        name = UUID().uuidString
        key = SymmetricKey(size: .bits256)
    }

    var code: String {
        let material = key.withUnsafeBytes { Data($0).base64EncodedString() }
        return ["Formalith1", workspace.uuidString, name, material].joined(separator: ".")
    }

    init(code: String, workspace: UUID) throws {
        let parts = code.trimmed.components(separatedBy: ".")
        guard parts.count == 4, parts[0] == "Formalith1", let id = UUID(uuidString: parts[1]),
              let service = UUID(uuidString: parts[2]), let bytes = Data(base64Encoded: parts[3]),
              bytes.count == 32 else { throw NearbyFailure.pairing }
        guard id == workspace else { throw NearbyFailure.workspace }
        self.workspace = id
        name = service.uuidString
        key = SymmetricKey(data: bytes)
    }

    func parameters(loopback: Bool) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let identity = Data("Formalith v1".utf8)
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

    func ask(_ message: NearbyQuestion, loopback: Bool = false) async throws -> NearbyReply {
        try message.validate(for: workspace)
        let service = NWEndpoint.service(name: name, type: Self.service, domain: "local.", interface: nil)
        let connection = NWConnection(to: service, using: parameters(loopback: loopback))
        connection.start(queue: .main)
        do {
            defer { connection.cancel() }
            try await connection.withDeadline(.seconds(12)) { try await connection.writeFrame(message) }
            let response: NearbyResponse = try await connection.withDeadline(.seconds(100)) { try await connection.readFrame() }
            try Task.checkCancellation()
            switch response {
            case .success(let result): return result
            case .failure(let failure): throw failure
            }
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

    func writeFrame(_ message: some Encodable) async throws {
        let data = try JSONEncoder().encode(message)
        guard data.count <= 65_536 else { throw NearbyFailure.length }
        let header = withUnsafeBytes(of: UInt32(data.count).bigEndian) { Data($0) }
        try await withCheckedThrowingContinuation { (pending: CheckedContinuation<Void, Error>) in
            send(content: header + data, completion: .contentProcessed { error in
                if let error { pending.resume(throwing: error) }
                else { pending.resume() }
            })
        }
    }

    func readFrame<T: Decodable>() async throws -> T {
        let length = try await readBytes(4).reduce(0) { $0 * 256 + Int($1) }
        guard (1...65_536).contains(length) else { throw NearbyFailure.length }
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
