import Foundation
import Network
import Vault

struct ExchangeReceipt: Sendable, Equatable {
    let sent: Int64
    let received: Int64
    static let unchanged = ExchangeReceipt(sent: 0, received: 0)
}

extension HostFailure {
    static func transfer(_ error: VaultCheckpoint.TransferFailure) -> Self {
        switch error {
        case .limit: .limit
        case .noSpace: .storage
        default: .incomplete
        }
    }
}

extension HostClient {
    func checkout(_ space: HostedSpace, to url: URL) async throws -> ExchangeReceipt {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            let local = try Library(url)
            guard local.id == space.id else { throw HostFailure.unavailable }
            return try await synchronize(local)
        }
        let parent = url.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let stage = parent.appendingPathComponent(".download-" + UUID().uuidString)
        defer { try? fm.removeItem(at: stage) }
        _ = try Vault.makeReplica(of: space.id, at: stage)
        let local = try Library(stage)
        let receipt = try await synchronize(local)
        guard try local.read().pending.isEmpty else { throw HostFailure.incomplete }
        try Data(space.name.utf8).write(to: stage.appendingPathComponent("name.txt"), options: .atomic)
        try Task.checkCancellation()
        try fm.moveItem(at: stage, to: url)
        return receipt
    }

    func synchronize(_ library: Library) async throws -> ExchangeReceipt {
        let index = try library.vault.checkpoint()
        return try await request(.sync(library.id, index.stamp), timeout: .seconds(600)) { connection in
            switch try await connection.hostReply() {
            case .unchanged: return .unchanged
            case .compare: break
            default: throw HostFailure.version
            }
            try await connection.writeParts(index.parts)
            let sending = try await connection.readParts()
            try await index.send(sending) { try await connection.writeBytes($0) }
            let receiving = try await connection.readParts()
            try await connection.importParts(receiving, into: index)
            return ExchangeReceipt(sent: sending.bytes, received: receiving.bytes)
        }
    }
}

private extension Array where Element == VaultPart {
    var bytes: Int64 { reduce(0) { $0 + $1.size } }
}

extension NWConnection {
    private static let page = 256

    fileprivate func writeParts(_ parts: [VaultPart]) async throws {
        try await writeFrame(HostReply.parts(parts.count))
        for offset in stride(from: 0, to: parts.count, by: Self.page) {
            try await writeFrame(Array(parts[offset...].prefix(Self.page)))
        }
    }

    fileprivate func readParts() async throws -> [VaultPart] {
        guard case .parts(let count) = try await hostReply(), (0...VaultCheckpoint.maximumParts).contains(count) else {
            throw HostFailure.limit
        }
        var result: [VaultPart] = []
        while result.count < count {
            let page: [VaultPart] = try await readFrame()
            guard page.count == min(Self.page, count - result.count) else { throw HostFailure.incomplete }
            result.append(contentsOf: page)
        }
        return result
    }

    fileprivate func importParts(_ parts: [VaultPart], into index: VaultCheckpoint) async throws {
        try await index.receive(parts, validate: { _ = try Saved($0) }) { try await self.readBytes($0) }
    }

    #if os(macOS)
    func exchange(in library: Library, comparing remote: String,
                  policy: @MainActor @Sendable () -> DeviceMergePolicy,
                  published: @MainActor @Sendable () async -> Void) async throws {
        do {
            let index = try library.vault.checkpoint()
            if remote == index.stamp {
                try await writeFrame(HostReply.unchanged)
                return
            }
            try await writeFrame(HostReply.compare)
            let peer = try await readParts()
            let needed = try index.missing(from: peer)
            try await writeParts(needed)
            if !needed.isEmpty {
                let previous = try library.read()
                let initial = await policy()
                try await importParts(needed, into: index)
                let final = await policy()
                do {
                    try initial.restricted(by: final).reconcile(library, old: previous, changed: Set(needed.compactMap(\.record)))
                } catch {
                    await published()
                    throw error
                }
                await published()
            }
            let updated = needed.isEmpty ? index : try library.vault.checkpoint()
            let known = Set(peer)
            let returning = updated.parts.filter { !known.contains($0) }
            try await writeParts(returning)
            try await updated.send(returning) { try await self.writeBytes($0) }
        } catch let error as VaultCheckpoint.TransferFailure { throw HostFailure.transfer(error) }
        catch is VaultError { throw HostFailure.incomplete }
    }
    #endif
}
