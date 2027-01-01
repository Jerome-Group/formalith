import Foundation
import SwiftUI
import Vault

extension Kind {
    var label: String {
        switch self {
        case .subject: "Subject"
        case .goal: "Goal"
        case .source: "Source"
        case .note: "Note"
        case .annotation: "Annotation"
        case .conversation: "Chat"
        case .relation: "Connection"
        case .exercise: "Exercise"
        case .manuscript: "LaTeX manuscript"
        case .python: "Python"
        case .sage: "SageMath"
        case .notebook: "Notebook"
        case .lean: "Lean"
        case .result: "Result"
        case .proposal: "Proposal"
        }
    }

    var glyph: String {
        switch self {
        case .subject: "square.grid.2x2"
        case .goal: "scope"
        case .source: "book.closed"
        case .note: "note.text"
        case .annotation: "highlighter"
        case .conversation: "bubble.left.and.bubble.right"
        case .relation: "link"
        case .exercise: "pencil.and.list.clipboard"
        case .manuscript: "doc.text"
        case .python, .sage: "function"
        case .notebook: "text.document"
        case .lean: "checkmark.shield"
        case .result: "chart.xyaxis.line"
        case .proposal: "text.badge.checkmark"
        }
    }
}

struct WorkspaceFolder: Identifiable, Hashable {
    let id: UUID
    let name: String
}

enum Transfer: String, Identifiable {
    case open = "Open a workspace copy"
    case receive = "Merge changes from a copy"
    case send = "Export or update a workspace copy"
    case link = "Link a sync folder"
    case source = "Import a source"

    var id: Self { self }
    var isSource: Bool { self == .source }
}

struct WorkspaceSession: Sendable {
    let folder: WorkspaceFolder
    let state: LibraryState
    let overview: WorkspaceOverview
    let usage: UsageReport
    var linked = false
}

actor MobileDisk {
    private let directory: URL
    private let fm = FileManager.default
    private var library: Library?

    init(directory: URL) {
        self.directory = directory
    }

    func folders() throws -> [WorkspaceFolder] {
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        return try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            .compactMap { root in
                guard let id = UUID(uuidString: root.lastPathComponent),
                      let local = try? Library(root), local.id == id else { return nil }
                return folder(for: local)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func libraryURL(for id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    func open(_ id: UUID) throws -> WorkspaceSession {
        try activate(Library(libraryURL(for: id)))
    }

    func create(_ name: String) throws -> WorkspaceSession {
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let staging = directory.appendingPathComponent("." + UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        let seed = try Library(staging, create: true)
        try name.utf8Data.write(to: staging.appendingPathComponent("name.txt"), options: .atomic)
        let destination = directory.appendingPathComponent(seed.id.uuidString, isDirectory: true)
        try fm.moveItem(at: staging, to: destination)
        return try activate(Library(destination))
    }

    func transfer(_ action: Transfer, url: URL) throws -> WorkspaceSession {
        switch action {
        case .open:
            return try coordinated(url) { source in
                let incoming = try Library(source)
                try fm.createDirectory(at: directory, withIntermediateDirectories: true)
                let target = directory.appendingPathComponent(incoming.id.uuidString, isDirectory: true)
                if fm.fileExists(atPath: target.path) {
                    let existing = try Library(target)
                    return try activate(existing, state: existing.merge(source))
                }
                let local = try replica(of: incoming, at: target, name: source.lastPathComponent)
                return try activate(local, state: local.read())
            }
        case .receive:
            let current = try requireLibrary()
            return try coordinated(url) { source in
                try activate(current, state: current.merge(source))
            }
        case .send:
            let current = try requireLibrary()
            return try coordinated(url, forWriting: true) { parent in
                let target = parent.appendingPathComponent("Formalith-" + current.id.uuidString, isDirectory: true)
                if fm.fileExists(atPath: target.path) {
                    return try mergeBoth(current, at: target)
                }
                _ = try replica(of: current, at: target)
                return try activate(current)
            }
        case .link:
            let current = try requireLibrary()
            let bookmark = try coordinated(url) { other in
                let folder = try Library(other)
                guard folder.id == current.id, folder.root != current.root else {
                    throw Problem.message("Choose a separate copy of this workspace. Export a copy first if needed.")
                }
                return try other.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
            }
            try bookmark.write(to: syncLink(current.id), options: .atomic)
            return try activate(current)
        case .source:
            let current = try requireLibrary()
            return try coordinated(url) { file in
                let ext = file.pathExtension.lowercased()
                guard ext == "pdf" || Source.textFormats.contains(ext),
                      let record = try Catalog.importFile(file, into: current.vault).first else {
                    throw Problem.message("Choose a PDF, Markdown, TeX, Typst, reStructuredText or plain text file.")
                }
                try current.save(record)
                return try activate(current)
            }
        }
    }

    func hasSyncFolder(_ id: UUID) -> Bool { fm.fileExists(atPath: syncLink(id).path) }

    private func syncLink(_ id: UUID) -> URL {
        directory.appendingPathComponent(".sync-" + id.uuidString + ".bookmark")
    }

    private func mergeBoth(_ current: Library, at target: URL) throws -> WorkspaceSession {
        let external = try Library(target)
        guard external.id == current.id, external.root != current.root else {
            throw Problem.message("Select a different copy of this same workspace.")
        }
        var incoming = try current.merge(external.root)
        let outgoing = try external.merge(current.root)
        incoming.pending += outgoing.pending.map { "Destination copy · " + $0 }
        return try activate(current, state: incoming)
    }

    func sync(_ id: UUID) throws -> WorkspaceSession {
        let current = try requireLibrary()
        guard current.id == id else { throw Problem.message("The active workspace changed.") }
        let bookmark = try Data(contentsOf: syncLink(id))
        var stale = false
        let target = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale)
        guard !stale else { throw Problem.message("Choose the sync folder again to restore access.") }
        return try coordinated(target, forWriting: true) { try mergeBoth(current, at: $0) }
    }

    func disconnect(_ id: UUID) throws -> WorkspaceSession {
        let current = try requireLibrary()
        guard current.id == id else { throw Problem.message("The active workspace changed.") }
        try fm.removeItem(at: syncLink(id))
        return try activate(current)
    }

    func refresh() throws -> WorkspaceSession {
        try activate(requireLibrary())
    }

    func save(_ record: Record, base: String?, resolving heads: [String]? = nil) throws -> WorkspaceSession {
        let current = try requireLibrary()
        if let heads {
            try current.resolve(record, heads: heads)
        } else {
            try current.save(record, base: base)
        }
        return try activate(current)
    }

    func prepareLesson(_ draft: Turn, in chat: Saved, workspace: UUID) throws -> PlanLesson {
        let library = try requireLibrary()
        guard library.id == workspace else { throw HostFailure.stale }
        return try library.planLesson(draft, in: chat)
    }

    func saveAnswer(_ answer: PlanAnswer, for lesson: PlanLesson, seconds: Double) throws -> (WorkspaceSession, Saved) {
        let library = try requireLibrary()
        let saved = try library.savePlanAnswer(answer, for: lesson, seconds: seconds)
        return (try activate(library), saved)
    }

    func practiceQuestion(_ ref: Reference) throws -> PracticeQuestion {
        let library = try requireLibrary()
        let current = try library.get(ref.record)
        guard current.contains(ref) else { throw HostFailure.stale }
        return try library.practiceQuestion(current, attempt: ref.block)
    }

    func exerciseReadings(for ref: Reference) throws -> [ExerciseReading] {
        try requireLibrary().exerciseReadings(for: ref)
    }

    func drawing(for item: Saved) throws -> SketchDraft {
        try requireLibrary().sketchDraft(for: item)
    }

    func saveCalculation(_ result: ComputedValue, in workspace: UUID) throws -> (WorkspaceSession, Saved) {
        let library = try requireLibrary()
        guard library.id == workspace else { throw NearbyFailure.workspace }
        let item = try result.save(in: library)
        return (try activate(library), item)
    }

    func saveDrawing(_ draft: SketchDraft) throws -> (WorkspaceSession, Saved) {
        let library = try requireLibrary()
        let item = try library.saveSketch(draft)
        return (try activate(library), item)
    }

    func data(_ digest: String) throws -> Data {
        try requireLibrary().vault.data(digest)
    }

    func history(_ id: UUID) throws -> [Saved] {
        try requireLibrary().history(id)
    }

    func preview(_ sketch: Sketch, dark: Bool) throws -> CGImage {
        try requireLibrary().preview(sketch, dark: dark)
    }

    func preview(_ reference: Reference) throws -> ReferencePreview {
        try ReferencePreview.load(reference, in: requireLibrary())
    }

    func capture(_ range: ReadingRange) throws -> ChatReading {
        let library = try requireLibrary()
        let paper = try library.get(range.first.record)
        guard !paper.record.archived, paper.revision == range.first.revision else { throw HostFailure.stale }
        let pages = try library.pageImages(range.first, through: range.pages.upperBound)
        return ChatReading(passage: pages.first, companions: pages.rest)
    }

    func assignedReading(_ part: CourseReading.Part) throws -> ChatReading {
        try requireLibrary().assignedReading(part)
    }

    func courseExcerpt(_ reference: Reference) throws -> String? {
        try requireLibrary().courseExcerpt(reference)
    }

    func exact(_ reference: Reference) throws -> Saved {
        try requireLibrary().dereference(reference)
    }

    func annotate(_ passage: Reference, title: String, idea: String, question: String, snapshot: Data?) throws -> WorkspaceSession {
        let current = try requireLibrary()
        let source = try current.dereference(passage)
        var anchor = passage
        if let snapshot, anchor.region != nil {
            anchor.region?.snapshot = try current.vault.put(snapshot)
        }
        let annotation = Annotation(passage: anchor, idea: idea, question: question)
        try current.save(Record(title: title, content: .annotation(annotation), goals: source.record.goals,
                                subjects: source.record.subjects))
        return try activate(current)
    }

    func exportProject(_ saved: Saved, to parent: URL) throws -> URL {
        guard case .project(let project) = saved.record.content else { throw Problem.message("Choose a project.") }
        let files = try requireLibrary().files(project)
        return try coordinated(parent, forWriting: true) { parent in
            let stamp = UUID().uuidString.prefix(8)
            let title = String(saved.title.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : " " }.prefix(66)).trimmed
            let target = parent.appendingPathComponent((title.nonempty ?? "Project") + "–" + stamp, isDirectory: true)
            try fm.createDirectory(at: target, withIntermediateDirectories: false)
            do {
                for (name, data) in files {
                    let path = target.appendingPathComponent(name)
                    try fm.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try data.write(to: path, options: .atomic)
                }
            } catch {
                try? fm.removeItem(at: target)
                throw error
            }
            return target
        }
    }

    private func folder(for library: Library) -> WorkspaceFolder {
        let name = try? String(contentsOf: library.root.appendingPathComponent("name.txt"), encoding: .utf8)
        return WorkspaceFolder(id: library.id, name: name?.nonempty ?? "Workspace " + library.id.uuidString.prefix(8))
    }

    private func activate(_ opened: Library, state: LibraryState? = nil) throws -> WorkspaceSession {
        let state = try state ?? opened.reconcile()
        library = opened
        return WorkspaceSession(folder: folder(for: opened), state: state, overview: WorkspaceOverview(state),
                                usage: UsageReport(state: state, local: []),
                                linked: fm.fileExists(atPath: syncLink(opened.id).path))
    }

    private func requireLibrary() throws -> Library {
        guard let library else { throw Problem.message("Open a workspace first.") }
        return library
    }

    private func replica(of source: Library, at destination: URL, name: String? = nil) throws -> Library {
        let staging = destination.deletingLastPathComponent()
            .appendingPathComponent("Formalith-transfer-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        try fm.copyItem(at: source.root.appendingPathComponent("workspace.json"), to: staging.appendingPathComponent("workspace.json"))
        if let name { try name.utf8Data.write(to: staging.appendingPathComponent("name.txt"), options: .atomic) }
        let replica = try Library(staging)
        let state = try replica.merge(source.root)
        guard state.pending.isEmpty else {
            throw Problem.message("The copy is incomplete. Make its files available offline and try again. " + state.pending.prefix(2).joined(separator: " "))
        }
        try fm.moveItem(at: staging, to: destination)
        return try Library(destination)
    }

    private func coordinated<T>(_ url: URL, forWriting: Bool = false, body: (URL) throws -> T) throws -> T {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let coordinator = NSFileCoordinator()
        var coordinatorError: NSError?
        var result: Result<T, Error>?
        let read: (URL) -> Void = { location in result = Result { try body(location) } }
        if forWriting {
            coordinator.coordinate(writingItemAt: url, options: .forMerging, error: &coordinatorError, byAccessor: read)
        } else {
            coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinatorError, byAccessor: read)
        }
        if let result { return try result.get() }
        throw coordinatorError ?? Problem.message("Files could not grant access to that location.")
    }
}

@MainActor @Observable
final class MobileWorkspace {
    let disk: MobileDisk
    var folder: WorkspaceFolder?
    var folders: [WorkspaceFolder] = []
    var state = LibraryState()
    private(set) var overview = WorkspaceOverview(LibraryState())
    var usage: UsageReport?
    var busy = false
    var alert: String?
    var notice: String?
    var transfer: Transfer?
    var nearbySession: NearbySession?
    var services: HostServices? {
        guard let id = folder?.id, (try? link.online(id)) != nil else { return nil }
        return link.directory?.services
    }

    var mac: MacAssistant? {
        if let id = folder?.id, services?.calculations == true, let peer = try? link.online(id) {
            return .host(peer, id)
        }
        return nearbySession.map(MacAssistant.guest)
    }

    var tutor: MacAssistant? {
        if services?.model != nil { return mac }
        return nearbySession.map(MacAssistant.guest)
    }
    let link: MacLink
    let plan: ChatGPTPlan
    var showingDevices = false
    var showingPlan = false
    var fromMac: Bool { folder.map { link.includes($0.id) } ?? false }
    var drawing: SketchDraft?
    private(set) var linked = false
    private(set) var syncStatus = ""
    private var updating: UUID?
    var syncing: Bool { updating != nil }
    private let preferences: UserDefaults
    private(set) var recent: [UUID] = []
    private var started = false

    private var recentKey: String { "opened." + (folder?.id.uuidString ?? "") }

    func opened(_ item: Saved) {
        guard folder != nil, state.current[item.id]?.revision == item.revision, !item.record.archived,
              recent.first != item.id else { return }
        recent = [item.id] + recent.filter { $0 != item.id }.prefix(7)
        preferences.set(recent.map(\.uuidString), forKey: recentKey)
    }

    var continuing: [Saved] {
        var candidates = recent.compactMap { state.current[$0] }.filter { !$0.record.archived }
        let live = state.active.filter { item in
            if let chat = item.record.content.conversation { return !chat.turns.isEmpty }
            return [.goal, .source, .note, .exercise, .manuscript, .lean, .python, .sage, .notebook].contains(item.kind)
        }
        let distinct = [Kind.conversation, .goal, .source, .exercise, .note]
        candidates += distinct.compactMap { kind in live.first { $0.kind == kind } }
        candidates += live
        var seen = Set<UUID>()
        var items: [Saved] = []
        for item in candidates where seen.insert(item.id).inserted {
            items.append(item)
            if items.count == 5 { break }
        }
        return items
    }
    private let fixture: Bool
    private let verify: Bool

    init() {
        let root = URL.applicationSupportDirectory
        #if DEBUG
        fixture = ProcessInfo.processInfo.arguments.contains("--formalith-demo")
        verify = ProcessInfo.processInfo.arguments.contains("--formalith-verify")
        #else
        fixture = false
        verify = false
        #endif
        let audit = fixture && ProcessInfo.processInfo.arguments.contains("--formalith-audit")
        var domain = audit ? "org.formalith.Mobile.audit" : fixture ? "org.formalith.Mobile.demo" : "org.formalith.Mobile"
        #if DEBUG && targetEnvironment(simulator)
        let run = ProcessInfo.processInfo.environment["FORMALITH_TEST_RUN"].flatMap(UUID.init(uuidString:))
        if fixture, let run { domain = "org.formalith.Mobile.test." + run.uuidString }
        #endif
        preferences = UserDefaults(suiteName: domain) ?? .standard
        let folder = audit ? "Formalith-Audit" : fixture ? "Formalith-Demo" : "Formalith"
        var storage = root.appendingPathComponent(folder, isDirectory: true)
        var loopback = false
        #if DEBUG && targetEnvironment(simulator)
        if fixture, let run {
            storage = URL.cachesDirectory.appendingPathComponent("Study-" + run.uuidString, isDirectory: true)
        }
        if let request = Self.hostCheck {
            storage = request.appendingPathComponent("Replica", isDirectory: true)
            loopback = true
        }
        #endif
        disk = MobileDisk(directory: storage)
        #if DEBUG && targetEnvironment(simulator)
        let route = ProcessInfo.processInfo.arguments.last ?? ""
        if loopback || (audit && ["--formalith-plan-chat", "--formalith-plan-ask", "--formalith-plan-account"].contains(route)) {
            plan = .sample()
        } else {
            plan = ChatGPTPlan(store: fixture ? .memory() : DeviceStore("plan", defaults: preferences))
        }
        #else
        plan = ChatGPTPlan(store: DeviceStore("plan", defaults: preferences))
        #endif
        link = MacLink(store: fixture ? .memory() : DeviceStore("peer", defaults: preferences), root: storage, loopback: loopback)
    }

    func start() async {
        guard !started else { return }
        started = true
        configureLink()
        do { try plan.restore() } catch { alert = error.localizedDescription }
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        #if targetEnvironment(simulator)
        if let request = Self.hostCheck {
            await checkMac(request)
            return
        }
        #endif
        if fixture, args.contains("--formalith-welcome") { return }
        if fixture, args.dropLast().last == "--formalith-transfer", let raw = args.last, let id = UUID(uuidString: raw) {
            await MobileDisk.verifyTransfer(id)
            return
        }
        #endif
        do {
            folders = try await disk.folders()
            if let raw = preferences.string(forKey: "activeWorkspace"), let id = UUID(uuidString: raw),
               folders.contains(where: { $0.id == id }) {
                accept(try await disk.open(id))
            } else if let first = folders.first {
                accept(try await disk.open(first.id))
            } else if fixture {
                try await demo()
            }
        } catch {
            alert = error.localizedDescription
        }
        #if DEBUG
        if verify, fixture {
            let receipt = URL.applicationSupportDirectory.appendingPathComponent("Formalith-verify.json")
            do {
                var evidence = try await disk.verifyJourney()
                evidence["offlineMath"] = try await MathText.verifyOfflineMath()
                try Codec.encode(evidence, pretty: true).write(to: receipt, options: .atomic)
            } catch {
                let message = ["error": error.localizedDescription]
                try? Codec.encode(message).write(to: receipt, options: .atomic)
            }
        }
        #endif
    }

    private func configureLink() {
        link.prepare = { [weak self] id in
            guard let self else { throw HostFailure.offline }
            if self.folder?.id == id && self.linked {
                throw Problem.message("Disconnect the sync folder before connecting this workspace to your Mac.")
            }
        }
        link.didReceive = { [weak self] id in
            guard let self, self.folder?.id == id else { return }
            do {
                let updated = try await self.disk.refresh()
                if self.folder?.id == id, updated.folder.id == id { self.accept(updated, sync: false) }
            } catch { self.alert = error.localizedDescription }
        }
        do { try link.restore() } catch { alert = error.localizedDescription }
    }

    func openHosted(_ item: HostedSpace, merging: Bool = false) async throws {
        guard !busy else { throw HostFailure.busy }
        guard !(await disk.hasSyncFolder(item.id)) else {
            throw Problem.message("Disconnect the sync folder in Workspace before connecting this copy to the host Mac.")
        }
        busy = true
        defer { busy = false }
        _ = try await link.open(item, merging: merging)
        accept(try await disk.open(item.id))
        folders = try await disk.folders()
    }

    func run(_ operation: () async throws -> WorkspaceSession) async -> Bool {
        guard !busy else { return false }
        busy = true
        defer { busy = false }
        do {
            accept(try await operation())
            folders = try await disk.folders()
            return true
        } catch {
            alert = error.localizedDescription
            return false
        }
    }

    func syncNow() {
        guard let id = folder?.id, linked else { return }
        let ticket = UUID()
        updating = ticket
        syncStatus = "Checking the shared folder…"
        Task {
            do {
                let merged = try await disk.sync(id)
                guard updating == ticket, folder?.id == id else { return }
                accept(merged, sync: false)
                if let issue = merged.state.pending.first { syncStatus = "Waiting for files · " + issue }
                else if !merged.state.conflicts.isEmpty { syncStatus = "Conflicting changes need review below." }
                else { syncStatus = "Checked both copies at " + Date().formatted(date: .omitted, time: .shortened) }
            } catch {
                guard updating == ticket, folder?.id == id else { return }
                syncStatus = "Saved locally. Couldn’t sync · " + error.localizedDescription
            }
            if updating == ticket { updating = nil }
        }
    }

    func accept(_ session: WorkspaceSession, sync: Bool = true) {
        let changed = folder != session.folder
        if changed {
            nearbySession = nil
            link.select(session.folder.id)
        }
        folder = session.folder
        if changed { recent = preferences.stringArray(forKey: recentKey)?.compactMap(UUID.init(uuidString:)) ?? [] }
        state = session.state
        overview = session.overview
        usage = session.usage
        #if DEBUG
        if fixture, ProcessInfo.processInfo.arguments.contains("--formalith-with-usage") {
            usage = UsageReport(state: session.state, local: MobileDisk.sampleUsage)
        }
        #endif
        preferences.set(session.folder.id.uuidString, forKey: "activeWorkspace")
        linked = session.linked
        if changed || !linked { syncStatus = ""; updating = nil }
        if linked && sync { syncNow() }
        else if sync && fromMac { link.localChange(session.folder.id) }
    }

    func perform(_ action: Transfer, url: URL) {
        Task {
            if await run({ try await disk.transfer(action, url: url) }) {
                if !action.isSource, let first = state.pending.first {
                    notice = nil
                    alert = "The transfer is incomplete. Make both folders available offline and retry. " + first
                    return
                }
                notice = switch action {
                case .open: "Available offline"
                case .source: "Source added to the library"
                case .receive: "Changes merged"
                case .send: "Workspace copy updated"
                case .link: "Sync folder connected"
                }
            }
        }
    }

    func demo() async throws {
        accept(try await disk.makeDemo())
        folders = try await disk.folders()
    }
}
