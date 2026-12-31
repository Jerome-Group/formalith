import Foundation
import Observation

/// One live control connection per foreground client. Only the immutable exchange is retried.
@MainActor @Observable
final class MacLink {
    private struct Bookmark: Codable {
        var credential: String
        var name: String
        var cached: [HostedSpace] = []
        var model: HostModel?
    }

    private let store: DeviceStore
    private let loopback: Bool
    let root: URL
    private var saved: Bookmark?
    private(set) var directory: HostDirectory?
    private(set) var connecting = false
    private(set) var problem: String?
    private(set) var lastExchange: Date?
    private(set) var selected: UUID?
    private(set) var syncing = Set<UUID>()
    @ObservationIgnored private var client: HostClient?
    @ObservationIgnored private var monitor: Task<Void, Never>?
    @ObservationIgnored private var session = UUID()
    @ObservationIgnored private var queue: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var transfers: [UUID: Task<ExchangeReceipt, Error>] = [:]
    @ObservationIgnored var prepare: ((UUID) throws -> Void)?
    @ObservationIgnored var didReceive: ((UUID) async -> Void)?

    init(store: DeviceStore, root: URL, loopback: Bool = false) {
        self.store = store
        self.root = root
        self.loopback = loopback
    }

    var services: HostServices? {
        guard let selected, includes(selected), directory?.workspaces.contains(where: { $0.id == selected }) == true else { return nil }
        return directory?.services
    }

    var override: HostModel? {
        guard let chosen = saved?.model, services?.choices.contains(chosen) == true else { return nil }
        return chosen
    }

    var model: HostModel? { override ?? services?.model }

    func choose(_ model: HostModel?) {
        guard var bookmark = saved else { return }
        bookmark.model = model
        do { try store.save(bookmark); saved = bookmark } catch { problem = error.localizedDescription }
    }

    var paired: Bool { saved != nil }
    var connected: Bool { directory != nil }
    var name: String { directory?.name ?? saved?.name ?? "Mac" }
    var cached: [HostedSpace] { saved?.cached ?? [] }
    var spaces: [HostedSpace] { directory?.workspaces ?? cached }
    var hostID: UUID? { client?.hostID }

    func includes(_ workspace: UUID) -> Bool { cached.contains { $0.id == workspace } }

    func location(_ workspace: UUID) -> URL {
        root.appendingPathComponent(workspace.uuidString, isDirectory: true)
    }

    var status: String {
        if !paired { return "Connect to Mac" }
        if connecting { return "Connecting to " + name }
        if !connected { return "Offline · " + name }
        if !syncing.isEmpty { return "Syncing with " + name }
        return name
    }

    func restore() throws {
        guard !paired, let bookmark = try store.read(Bookmark.self) else { return }
        client = try HostClient(credential: bookmark.credential, loopback: loopback)
        saved = bookmark
        reconnect()
    }

    func pair(_ code: String, as kind: ClientKind, excluding host: UUID? = nil) async throws {
        guard !paired, !connecting, let ticket = try? DeviceChannel(code: code, purpose: .invitation),
              ticket.scope != host else { throw HostFailure.ticket }
        connecting = true
        defer { connecting = false }
        let token = session
        let peer = try await HostClient.pair(code, kind: kind, loopback: loopback)
        guard session == token else { throw CancellationError() }
        let bookmark = Bookmark(credential: peer.credential, name: "Mac")
        try store.save(bookmark)
        client = peer
        saved = bookmark
        defer { if session == token { startListening() } }
        let initial = try await peer.list()
        guard session == token else { throw CancellationError() }
        received(initial)
    }

    func forget() throws {
        try store.remove()
        suspend()
        client = nil
        saved = nil
        selected = nil
        lastExchange = nil
        problem = nil
    }

    func suspend() {
        session = UUID()
        monitor?.cancel()
        monitor = nil
        for task in queue.values { task.cancel() }
        for task in transfers.values { task.cancel() }
        queue.removeAll()
        transfers.removeAll()
        syncing.removeAll()
        directory = nil
        connecting = false
    }

    func resume() {
        if monitor == nil, paired { startListening() }
    }

    func reconnect() {
        suspend()
        resume()
    }

    private func startListening() {
        guard let client, monitor == nil else { return }
        let token = session
        monitor = Task { [weak self] in
            var delay = 1
            while !Task.isCancelled, self?.session == token {
                self?.connecting = self?.connected != true
                do {
                    try await client.follow { [weak self] listing in
                        guard self?.session == token else { return }
                        self?.received(listing)
                    }
                } catch {
                    guard !Task.isCancelled, self?.session == token else { return }
                    if self?.connected == true { delay = 1 }
                    self?.connecting = false
                    self?.directory = nil
                    self?.problem = error.localizedDescription
                    do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                    delay = min(30, delay * 2)
                }
            }
        }
    }

    private func received(_ listing: HostDirectory) {
        let wasOffline = directory == nil
        connecting = false
        guard directory != listing else { return }
        directory = listing
        problem = nil
        if var bookmark = saved, bookmark.name != listing.name {
            bookmark.name = listing.name
            do { try store.save(bookmark); saved = bookmark } catch { problem = error.localizedDescription }
        }
        for item in cached where wasOffline || item.id == selected {
            if listing.workspaces.contains(where: { $0.id == item.id }) { localChange(item.id) }
        }
    }

    func select(_ id: UUID?) {
        selected = id
        if let id { localChange(id) }
    }

    func requiresMerge(_ id: UUID) -> Bool {
        !includes(id) && FileManager.default.fileExists(atPath: location(id).path)
    }

    func create(_ title: String, operation: UUID = UUID()) async throws -> HostedSpace {
        guard let client, connected else { throw HostFailure.offline }
        let token = session
        let item = try await client.create(title, operation: operation)
        guard session == token else { throw CancellationError() }
        return item
    }

    func open(_ item: HostedSpace, merging: Bool = false) async throws -> URL {
        let url = location(item.id)
        if includes(item.id), FileManager.default.fileExists(atPath: url.path) { return url }
        guard let client, connected else { throw HostFailure.offline }
        guard merging || !requiresMerge(item.id) else { throw HostFailure.declined }
        guard !syncing.contains(item.id) else { throw HostFailure.busy }
        let token = session
        syncing.insert(item.id)
        defer { if session == token { syncing.remove(item.id) } }
        try prepare?(item.id)
        _ = try await client.checkout(item, to: url)
        guard session == token, var bookmark = saved else { throw CancellationError() }
        bookmark.cached.removeAll { $0.id == item.id }
        bookmark.cached.insert(item, at: 0)
        try store.save(bookmark)
        saved = bookmark
        lastExchange = .now
        return url
    }

    func localChange(_ workspace: UUID) {
        guard includes(workspace), connected, spaces.contains(where: { $0.id == workspace }) else { return }
        queue[workspace]?.cancel()
        queue[workspace] = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(280)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.queue[workspace] = nil
            let token = self.session
            do { try await self.sync(workspace) }
            catch {
                guard self.session == token else { return }
                self.problem = error.localizedDescription
                if error as? HostFailure == .busy || error as? HostFailure == .offline {
                    do { try await Task.sleep(for: .seconds(3)) } catch { return }
                    if self.session == token, self.queue[workspace] == nil { self.localChange(workspace) }
                }
            }
        }
    }

    func online(_ workspace: UUID) throws -> HostClient {
        guard connected, let client else { throw HostFailure.offline }
        guard includes(workspace), spaces.contains(where: { $0.id == workspace }) else {
            throw HostFailure.unavailable
        }
        return client
    }

    func sync(_ id: UUID) async throws {
        let peer = try online(id)
        let token = session
        // A waiting edit may be newer than the previous checkpoint. Re-check once its transfer finishes.
        while let prior = transfers[id] {
            _ = try await prior.value
            guard token == session else { throw CancellationError() }
            try Task.checkCancellation()
        }
        guard token == session, !syncing.contains(id) else { throw HostFailure.busy }
        try Task.checkCancellation()
        try prepare?(id)
        let url = location(id)
        syncing.insert(id)
        let task = Task { () throws -> ExchangeReceipt in
            defer {
                if token == session { transfers[id] = nil; syncing.remove(id) }
            }
            let library = try Library(url)
            guard library.id == id else { throw HostFailure.unavailable }
            let receipt = try await peer.synchronize(library)
            guard token == session else { throw CancellationError() }
            lastExchange = .now
            problem = nil
            return receipt
        }
        transfers[id] = task
        let receipt = try await task.value
        guard token == session else { throw CancellationError() }
        if receipt.received > 0 { await didReceive?(id) }
    }
}
