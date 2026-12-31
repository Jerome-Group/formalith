import Foundation
import Network
import Vault

enum ClientKind: String, Codable, Sendable {
    case iPhone, iPad, mac = "Mac"
    var icon: String {
        switch self {
        case .iPhone: "iphone"
        case .iPad: "ipad"
        case .mac: "laptopcomputer"
        }
    }
}

struct HostedSpace: Codable, Identifiable, Sendable, Equatable {
    let id: UUID
    let name: String
}

struct HostDirectory: Codable, Equatable, Sendable {
    let name: String
    let workspaces: [HostedSpace]
    let cursor: UUID
    var services: HostServices?
    var answering: [UUID]?
}

enum HostFailure: String, Codable, LocalizedError, Sendable {
    case ticket, offline, unavailable, name, busy, storage, incomplete, version, limit, declined, stale, operation, account

    var errorDescription: String? {
        switch self {
        case .stale: "The work changed. Check the latest version before trying again."
        case .operation: "The Mac could not finish this request. Check the saved conversation or result before retrying."
        case .account: "Check the host’s Codex sign-in, model and Devices settings."
        case .ticket: "Use a new invitation from Devices on the host Mac. Codes expire in five minutes."
        case .offline: "Can’t reach the Mac. Open Formalith on the same network and allow Local Network on both devices."
        case .unavailable: "This Mac is no longer sharing that workspace. Your saved work is still on this device."
        case .name: "Choose a unique name, up to 120 bytes, without a leading dot, slash or colon."
        case .busy: "The workspace is busy on the Mac. Try again after the current operation."
        case .storage: "Check free space and folder access on the Mac."
        case .incomplete: "The full revision or its attachments haven’t arrived. Retry once all files are available."
        case .version: "Update Formalith on both devices and reconnect."
        case .limit: "This exceeds the transfer limit. Open a smaller workspace or use a folder copy."
        case .declined: "The host did not allow this operation."
        }
    }
}

enum HostRequest: Codable, Sendable {
    case pair(ClientKind)
    case list, follow
    case work(HostWork)
    case cancel(UUID)
    case sync(UUID, String)
    case create(String, UUID)
}

enum HostReply: Codable, Sendable {
    case event(HostEvent)
    case result(HostResult)
    case unchanged
    case compare
    case parts(Int)
    case paired(String)
    case directory(HostDirectory)
    case created(HostedSpace)
    case failure(HostFailure)
}

extension NWConnection {
    func hostReply() async throws -> HostReply {
        let reply: HostReply = try await readFrame()
        if case .failure(let problem) = reply { throw problem }
        return reply
    }
}

struct HostClient: Sendable {
    private let channel: DeviceChannel
    private let loopback: Bool

    var id: UUID { channel.id }
    var hostID: UUID { channel.scope }
    var credential: String { channel.code }

    init(credential: String, loopback: Bool = false) throws {
        channel = try DeviceChannel(code: credential, purpose: .device)
        self.loopback = loopback
    }

    static func pair(_ code: String, kind: ClientKind, loopback: Bool = false) async throws -> HostClient {
        guard code.utf8.count < 512, let ticket = try? DeviceChannel(code: code, purpose: .invitation) else {
            throw HostFailure.ticket
        }
        let connection = ticket.connect(loopback: loopback)
        defer { connection.cancel() }
        do {
            let credential = try await connection.withDeadline(.seconds(9)) {
                try await connection.writeFrame(HostRequest.pair(kind))
                guard case .paired(let secret) = try await connection.hostReply() else { throw HostFailure.ticket }
                return secret
            }
            let client = try HostClient(credential: credential, loopback: loopback)
            guard client.hostID == ticket.scope, client.id != ticket.id else { throw HostFailure.ticket }
            return client
        } catch {
            try Task.checkCancellation()
            throw error as? HostFailure ?? .offline
        }
    }

    func list() async throws -> HostDirectory {
        try await request(.list) { connection in
            guard case .directory(let result) = try await connection.hostReply() else { throw HostFailure.version }
            return result
        }
    }

    func follow(_ receive: @escaping @MainActor @Sendable (HostDirectory) -> Void) async throws {
        try await request(.follow, timeout: .seconds(86_400)) { connection in
            while !Task.isCancelled {
                let reply = try await connection.withDeadline(.seconds(38)) { try await connection.hostReply() }
                guard case .directory(let directory) = reply else { throw HostFailure.version }
                try Task.checkCancellation()
                await receive(directory)
            }
        }
    }

    func create(_ name: String, operation: UUID = UUID()) async throws -> HostedSpace {
        try await request(.create(name, operation)) { connection in
            guard case .created(let space) = try await connection.hostReply() else { throw HostFailure.version }
            return space
        }
    }

    func request<T: Sendable>(_ request: HostRequest, timeout: Duration = .seconds(8),
                              receive: @Sendable @escaping (NWConnection) async throws -> T) async throws -> T {
        let connection = channel.connect(loopback: loopback)
        defer { connection.cancel() }
        do {
            try await connection.withDeadline(.seconds(5)) { try await connection.writeFrame(request, limit: 4_000_000) }
            return try await connection.withDeadline(timeout) { try await receive(connection) }
        } catch {
            try Task.checkCancellation()
            if let failure = error as? HostFailure { throw failure }
            if let issue = error as? VaultCheckpoint.TransferFailure { throw HostFailure.transfer(issue) }
            if error is VaultError { throw HostFailure.incomplete }
            if error is CocoaError { throw HostFailure.storage }
            if error is DecodingError { throw HostFailure.version }
            throw HostFailure.offline
        }
    }
}
