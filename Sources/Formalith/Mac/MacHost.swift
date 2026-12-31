import Combine
import Foundation
import Network
import Providers
import Vault

@MainActor
final class MacHost: ObservableObject {
    struct Device: Codable, Identifiable {
        let id: UUID
        let kind: ClientKind
        let added: Date
        fileprivate let credential: String
    }

    struct Share: Codable, Identifiable {
        let id: UUID
        let root: URL
        let creation: UUID?
        var space: HostedSpace { HostedSpace(id: id, name: root.lastPathComponent) }
    }

    private struct Book: Codable {
        let id: UUID
        var paused = false
        var sharingTools: Bool?
        var devices: [Device] = []
        var shares: [Share] = []
        var pendingCreation: Share?
    }

    struct Invitation {
        let code: String
        let expires: Date
    }

    let name: String
    let directory: URL
    private let store: DeviceStore
    private let loopback: Bool
    @Published private var book = Book(id: UUID())
    @Published private(set) var invitation: Invitation?
    @Published private(set) var failure: String?
    var devices: [Device] { book.devices }
    var shares: [Share] { book.shares }
    var paused: Bool { book.paused }
    var allowsWork: Bool { book.sharingTools ?? true }
    var hosting: Bool { !listeners.isEmpty }
    var hostID: UUID { book.id }
    var mergePolicy: @MainActor @Sendable () -> DeviceMergePolicy = { DeviceMergePolicy(.load()) }
    var options: @Sendable () -> AgentOptions = { AgentOptions.load() }
    var catalog: () -> [ProviderModel] = { [] }
    var exclusions: () -> Set<UUID> = { [] }
    var preferences: StudyPreferences?
    var approve: (Addition) async -> Bool = { _ in false }
    var answer: (Library, Question, AgentHooks) async throws -> Answer = { library, question, hooks in
        try await Session(library: library, hooks: hooks).ask(question)
    }
    var active: [UUID: HostJob] = [:]
    var canStart: (HostWork) -> Bool = { _ in true }
    var onStart: ((HostJob) -> Void)?
    var onFinish: ((HostJob) -> Void)?
    var onCreation: ((URL) -> Void)?
    var activeWriter: ((Library) throws -> Writer?)?
    var onChange: ((Library) async -> Void)?
    var onInvitationEnd: (() -> Void)?

    private var cursor = UUID()
    private var updates: [UUID: AsyncStream<Void>.Continuation] = [:]
    private var listeners: [UUID: DeviceListener] = [:]
    private var pending: DeviceListener?
    private var expiration: Task<Void, Never>?
    private var restored = false

    init(store: DeviceStore, directory: URL, name: String, loopback: Bool = false) {
        self.store = store
        self.directory = directory
        self.name = String(name.prefix(80))
        self.loopback = loopback
    }

    func resume() throws {
        try restore()
        guard !paused else { return }
        do {
            if let creation = book.pendingCreation { _ = try finishCreation(creation) }
            for device in devices where listeners[device.id] == nil {
                let channel = try DeviceChannel(code: device.credential, purpose: .device)
                guard channel.scope == book.id, channel.id == device.id else { throw HostFailure.ticket }
                try listen(channel)
            }
            failure = nil
        } catch {
            stop()
            failure = error.localizedDescription
            throw error
        }
    }

    private func restore() throws {
        guard !restored else { return }
        if let saved = try store.read(Book.self) { book = saved }
        restored = true
    }

    private func update(_ change: (inout Book) -> Void) throws {
        try restore()
        var next = book
        change(&next)
        try store.save(next)
        book = next
        changed()
    }

    func changed() {
        cursor = UUID()
        for channel in updates.values { channel.yield() }
    }

    private func follow(_ connection: NWConnection) async throws {
        let key = UUID()
        let (events, stream) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        updates[key] = stream
        defer { updates[key] = nil; stream.finish() }
        stream.yield()
        let heartbeat = Task {
            while !Task.isCancelled {
                try await Task.sleep(for: .seconds(25))
                stream.yield()
            }
        }
        defer { heartbeat.cancel() }
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { _ = try await connection.readBytes(1) }
            group.addTask { @MainActor in
                for await _ in events {
                    try Task.checkCancellation()
                    try await connection.writeFrame(HostReply.directory(self.listing))
                }
            }
            defer { group.cancelAll(); connection.cancel() }
            _ = try await group.next()
        }
    }

    func stop() {
        endInvitation()
        for listener in listeners.values { listener.stop() }
        listeners.removeAll()
    }

    func setAllowsWork(_ value: Bool) throws {
        try update { $0.sharingTools = value }
        if !value { for task in active.values { task.cancel() } }
    }

    func setPaused(_ paused: Bool) throws {
        try update { $0.paused = paused }
        if paused { stop() } else { try resume() }
    }

    func revoke(_ id: UUID) throws {
        try update { $0.devices.removeAll { $0.id == id } }
        listeners.removeValue(forKey: id)?.stop()
    }

    func share(_ library: Library) throws {
        try restore()
        if let existing = shares.first(where: { $0.id == library.id }) {
            guard existing.root.path == library.root.path else { throw HostFailure.unavailable }
            return
        }
        guard shares.count < 120 else { throw HostFailure.limit }
        try update { $0.shares.append(Share(id: library.id, root: library.root, creation: nil)) }
    }

    func hide(_ id: UUID) throws {
        try update { $0.shares.removeAll { $0.id == id } }
        for listener in listeners.values { listener.cancelRequests() }
    }

    func library(_ id: UUID) throws -> Library {
        guard !paused, let space = shares.first(where: { $0.id == id }),
              let local = try? Library(space.root), local.id == id, local.root.path == space.root.path else {
            throw HostFailure.unavailable
        }
        return local
    }

    private func create(_ title: String, operation: UUID) throws -> HostedSpace {
        let value = title.trimmed
        guard !value.isEmpty, value.utf8.count <= 120, !value.hasPrefix("."),
              value.rangeOfCharacter(from: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)) == nil else {
            throw HostFailure.name
        }
        if let creation = book.pendingCreation { _ = try finishCreation(creation) }
        if let previous = shares.first(where: { $0.creation == operation }) {
            guard previous.space.name == value else { throw HostFailure.name }
            return previous.space
        }
        guard shares.count < 120 else { throw HostFailure.limit }
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let target = directory.appendingPathComponent(value, isDirectory: true)
        guard !fm.fileExists(atPath: target.path) else { throw HostFailure.name }
        let share = Share(id: UUID(), root: target.resolvingSymlinksInPath(), creation: operation)
        try update { $0.pendingCreation = share }
        return try finishCreation(share)
    }

    private func finishCreation(_ pending: Share) throws -> HostedSpace {
        let fm = FileManager.default
        guard pending.root.deletingLastPathComponent().path == directory.resolvingSymlinksInPath().path else {
            throw HostFailure.unavailable
        }
        if !fm.fileExists(atPath: pending.root.path) {
            let stage = directory.appendingPathComponent(".workspace-" + UUID().uuidString)
            defer { try? fm.removeItem(at: stage) }
            _ = try Vault.makeReplica(of: pending.id, at: stage)
            do { try fm.moveItem(at: stage, to: pending.root) }
            catch CocoaError.fileWriteFileExists { }
        }
        guard let saved = try? Library(pending.root), saved.id == pending.id, saved.root.path == pending.root.path else {
            try update { $0.pendingCreation = nil }
            throw HostFailure.name
        }
        try update {
            $0.shares.append(pending)
            $0.pendingCreation = nil
        }
        onCreation?(saved.root)
        return pending.space
    }

    @discardableResult
    func invite() throws -> Invitation {
        try resume()
        guard !paused, devices.count < 12 else { throw HostFailure.declined }
        endInvitation()
        let ticket = DeviceChannel(.invitation, scope: book.id)
        let details = Invitation(code: ticket.code, expires: Date().addingTimeInterval(300))
        pending = try DeviceListener(channel: ticket, loopback: loopback, onFailure: { [weak self] in
            guard self?.pending?.id == ticket.id else { return }
            self?.endInvitation()
            self?.failure = HostFailure.offline.localizedDescription
        }) { [weak self] request, connection in
            guard let self, case .pair(let kind) = request, self.pending?.id == ticket.id,
                  self.invitation != nil, Date() < details.expires, !self.paused else { throw HostFailure.ticket }
            self.invitation = nil
            defer { if self.pending?.id == ticket.id { self.endInvitation() } }
            let device = DeviceChannel(.device, scope: ticket.scope)
            try self.listen(device)
            do {
                try self.update {
                    $0.devices.append(Device(id: device.id, kind: kind, added: .now, credential: device.code))
                }
            } catch {
                self.listeners.removeValue(forKey: device.id)?.stop()
                throw error
            }
            try await connection.writeFrame(HostReply.paired(device.code))
        }
        invitation = details
        expiration = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(300)) } catch { return }
            if self?.pending?.id == ticket.id { self?.endInvitation() }
        }
        return details
    }

    func endInvitation() {
        expiration?.cancel()
        pending?.stop()
        pending = nil
        invitation = nil
        onInvitationEnd?()
        onInvitationEnd = nil
    }

    private func listen(_ channel: DeviceChannel) throws {
        listeners[channel.id] = try DeviceListener(channel: channel, loopback: loopback, onFailure: { [weak self] in
            self?.listeners.removeValue(forKey: channel.id)?.stop()
            self?.failure = HostFailure.offline.localizedDescription
        }) { [weak self] request, connection in
            guard let self, self.listeners[channel.id] != nil, !self.paused else { throw HostFailure.declined }
            try await self.accept(request, from: channel.id, over: connection)
        }
    }

    private var listing: HostDirectory {
        HostDirectory(name: name, workspaces: shares.map(\.space), cursor: cursor, services: services,
                      answering: active.values.compactMap(\.chat).sorted { $0.uuidString < $1.uuidString })
    }

    func acquire(_ library: Library) throws -> Writer {
        guard let writer = try activeWriter?(library) ?? Writer(library: library) else { throw HostFailure.busy }
        return writer
    }

    private func accept(_ request: HostRequest, from client: UUID, over connection: NWConnection) async throws {
        let reply: HostReply
        switch request {
        case .pair: throw HostFailure.ticket
        case .cancel(let id):
            active.values.first { $0.client == client && $0.id == id }?.cancel()
            reply = .unchanged
        case .work(let work):
            reply = try await .result(execute(work, from: client, over: connection))
        case .list: reply = .directory(listing)
        case .follow: return try await follow(connection)
        case .sync(let id, let stamp):
            let target = try library(id)
            let writer = try acquire(target)
            defer { withExtendedLifetime(writer) {} }
            try await connection.exchange(in: target, comparing: stamp, policy: mergePolicy) {
                self.changed()
                await self.onChange?(target)
            }
            return
        case .create(let name, let id): reply = try .created(create(name, operation: id))
        }
        try await connection.writeFrame(reply)
    }
}

@MainActor
private final class DeviceListener {
    let id: UUID
    private let listener: NWListener
    private var tasks = [UUID: Task<Void, Never>]()
    private var active = true

    init(channel: DeviceChannel, loopback: Bool, onFailure: @escaping @MainActor () -> Void,
         respond: @escaping @MainActor (HostRequest, NWConnection) async throws -> Void) throws {
        id = channel.id
        listener = try NWListener(using: channel.parameters(loopback: loopback))
        listener.service = NWListener.Service(name: channel.name, type: NearbySession.service)
        listener.stateUpdateHandler = { [weak self] state in
            if case .failed = state {
                Task { @MainActor in if self?.active == true { onFailure() } }
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in
                guard let self, self.active, self.tasks.count < 6 else { connection.cancel(); return }
                let task = UUID()
                connection.start(queue: .global(qos: .userInitiated))
                self.tasks[task] = Task {
                    defer { self.tasks[task] = nil; connection.cancel() }
                    do {
                        let request: HostRequest = try await connection.withDeadline(.seconds(12)) {
                            try await connection.readFrame(limit: 4_000_000)
                        }
                        try Task.checkCancellation()
                        let deadline: Duration
                        if case .follow = request { deadline = .seconds(86_400) } else { deadline = .seconds(600) }
                        try await connection.withDeadline(deadline) {
                            do { try await respond(request, connection) }
                            catch {
                                try Task.checkCancellation()
                                try await connection.writeFrame(HostReply.failure(error as? HostFailure ?? .storage))
                            }
                        }
                    } catch { return }
                }
            }
        }
        listener.start(queue: .global(qos: .userInitiated))
    }

    func cancelRequests() {
        for task in tasks.values { task.cancel() }
    }

    func stop() {
        active = false
        listener.cancel()
        cancelRequests()
    }

    deinit { listener.cancel() }
}
