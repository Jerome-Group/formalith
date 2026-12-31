import Foundation
import Providers
import Vault

extension Duration {
    var inSeconds: Double {
        let (seconds, attoseconds) = components
        return Double(seconds) + Double(attoseconds) / 1e18
    }
}

extension UsageEntry {
    init(request: ProviderRequest, purpose: Purpose, chat: UUID? = nil, goal: UUID? = nil, material: UUID? = nil) {
        self.init(id: request.id, purpose: purpose, route: request.route == .codexChatGPT ? .subscription : .api,
                  chat: chat, goal: goal, material: material)
    }

    mutating func observe(_ event: ProviderEvent) {
        switch event {
        case .started(let actual):
            model = actual.model
            effort = actual.effort
        case .usage(let updated): samples = updated
        case .toolCall: tools += 1
        default: break
        }
    }
}

struct UsageJournal: Sendable {
    static let changed = Notification.Name("Formalith.UsageRecorded")
    let folder: URL

    init(_ workspace: UUID, root: URL = Device.support) {
        folder = root.appendingPathComponent("Usage", isDirectory: true).appendingPathComponent(workspace.uuidString, isDirectory: true)
    }

    func save(_ entry: UsageEntry) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Codec.encode(entry).write(to: folder.appendingPathComponent(entry.id.uuidString + ".json"), options: .atomic)
        NotificationCenter.default.post(name: Self.changed, object: folder)
    }

    func read(_ id: UUID) throws -> UsageEntry {
        try Codec.decode(UsageEntry.self, Data(contentsOf: folder.appendingPathComponent(id.uuidString + ".json")))
    }

    func read() throws -> [UsageEntry] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.map { try Codec.decode(UsageEntry.self, Data(contentsOf: $0)) }
    }
}
