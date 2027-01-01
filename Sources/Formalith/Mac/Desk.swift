import AppKit
import Combine
import SwiftUI

@MainActor
final class Desk: ObservableObject {
    static let shared = Desk()
    @Published var nearbyHost: NearbyHost?
    @Published var library: Library?
    private(set) var contentGeneration = 0
    @Published var state = LibraryState() {
        didSet { contentGeneration &+= 1; overviewCache = nil; updateUsage() }
    }
    private var overviewCache: WorkspaceOverview?
    var overview: WorkspaceOverview {
        if let overviewCache { return overviewCache }
        let result = WorkspaceOverview(state)
        overviewCache = result
        return result
    }
    @Published private(set) var usage: UsageReport?
    private var usageTask: Task<Void, Never>?
    private var usageObserver: AnyCancellable?
    private var catalogObserver: AnyCancellable?
    private var localReceipts: [UsageEntry]?
    @Published var navigation = NavigationSet() {
        didSet {
            if let library, !isolated, navigation != oldValue, let data = try? Codec.encode(navigation) {
                UserDefaults.standard.set(data, forKey: "navigator.\(library.id)")
            }
        }
    }
    @Published var location = Location()
    @Published var referencePane: ReferenceReading?
    let focusSource = PassthroughSubject<Reference, Never>()
    @Published var tabs: [Screen] = []
    @Published var layout = PaneLayout()
    @Published var lastDocument: UUID?
    @Published var lastOpened: UUID?
    @Published var viewport = CGSize(width: 1600, height: 970)
    @Published var focusMode = false
    var reopenWindow: (() -> Void)?
    var launchPresentationPending = true
    var fullScreenTransitionDeadline: ContinuousClock.Instant?
    var inspector: Inspector { get { layout.inspector } set { layout.inspector = newValue } }
    var unsent: [ComposerKey: UnsentMessage] = [:]
    @Published var panel: Panel?
    @Published var focusMessage = false

    var starting: Bool { location.screen == .home && state.current.isEmpty }

    func begin(_ kind: Kind) {
        if kind == .conversation { newChat(expanded: true) }
        else { panel = .create(kind) }
    }

    func focusAgent() {
        if !starting, selected?.kind != .conversation { inspect = true }
        inspector = .chat
        focusMessage = true
    }
    @Published var notice: Notice?
    @Published var activeChat: UUID?
    @Published var pendingCourseChat: Record?
    var composerKey: ComposerKey { ComposerKey(goal: goal, chat: activeChat ?? pendingCourseChat?.id) }
    @Published var linkedWorkspaces: [WorkspaceBrief] = []
    var isWorkspaceChat: Bool { chat?.record.content.conversation?.workspace == true }
    @Published var preparedQuestion: Turn?
    @Published var sketch: Reference?
    @Published var drawing: SketchDraft?
    @Published var replyingTo: Reference?
    @Published var readAlong: [Reference] = []
    @Published var attachment: Reference? {
        didSet {
            if oldValue != attachment {
                if replyingTo != nil { replyingTo = nil }
                if !readAlong.isEmpty { readAlong = [] }
            }
        }
    }
    @Published var extraContext: Set<UUID> = [] {
        didSet { if let ref = replyingTo, !extraContext.contains(ref.record) { replyingTo = nil } }
    }
    @Published var excludedContext: Set<UUID> = []
    @Published var readingPages = [UUID: Int]()
    var readingViewport: ((Reference) -> ReadingViewport?)?
    var returningViewport: ReadingViewport?

    var hostLimitsAccess: Bool { connectedSpace != nil && link.services?.fullAccess != true }
    var effectiveAccess: AgentOptions.Access { hostLimitsAccess ? .scoped : access }

    var openMaterial: Reference? {
        guard effectiveAccess == .full, preparedQuestion == nil, attachment == nil, extraContext.isEmpty, retryOf == nil, let item = selected,
              !item.record.archived, !excludedContext.contains(item.id), !item.record.refers(to: excludedContext) else { return nil }
        let anchor = location.anchor.flatMap { $0.record == item.id ? $0 : nil }
        switch item.record.content {
        case .source(let source):
            guard source.readingPages > 0 else { return item.ref }
            let page = min(max(1, readingPages[item.id] ?? anchor?.page ?? 1), source.readingPages)
            return item.reference(page: page, unit: source.uniqueUnit(on: page, preferred: anchor?.unit)?.id)
        case .note(let note):
            let block = note.blocks.first { $0.id == activeBlock } ?? note.blocks.first { $0.id == anchor?.block }
            return item.reference(block: block?.id)
        case .project(let project):
            return item.reference(file: anchor?.file ?? project.root, line: anchor?.line)
        case .exercise(let exercise):
            return mode == .hint ? item.reference(quote: exercise.prompt) : item.ref
        case .result, .annotation: return item.ref
        default: return nil
        }
    }

    var nextContext: ContextRequest {
        var request = ContextRequest(goal: modelGoal, selection: attachment ?? openMaterial, chat: activeChat,
                       additional: extraContext, excluded: excludedContext, companions: readAlong, question: composer.trimmed,
                       fullWorkspace: effectiveAccess == .full, linkedWorkspaces: isWorkspaceChat ? linkedWorkspaces : [], sketch: sketch)
        if isWorkspaceChat, let activeChat {
            request.chore = Question(chat: activeChat, goal: request.goal, text: request.question, mode: mode,
                                     selection: request.selection, additional: request.additional, excluded: request.excluded,
                                     companions: request.companions, options: AgentOptions(access: effectiveAccess, literature: literature),
                                     workspaceChat: true, linkedWorkspaces: request.linkedWorkspaces, sketch: sketch).chore
        }
        return request
    }
    var visibleReadings: [Reference] {
        let request = nextContext
        return readAlong.filter { !request.excludes($0.record) }
    }
    @Published var composer = "" {
        didSet {
            if composer.isEmpty {
                if preparedQuestion != nil { preparedQuestion = nil }
                retryOf = nil
            }
        }
    }
    weak var transcript: ChatScroll.Probe?
    var chatPositions: [UUID: ChatPosition] = [:]
    var predictionCadence = PredictionCadence()
    var retryOf: UUID?
    @Published var mode: TutorMode = .discuss
    @Published var additions: [Addition] = []
    var decisions: [UUID: CheckedContinuation<Bool, Never>] = [:]
    @Published var access = AgentOptions.defaultAccess
    @Published var literature = false
    @Published var streaming: [UUID: String] = [:]
    @Published var activity: [UUID: String] = [:]
    @Published var answering: [UUID: AnswerClock] = [:]
    @Published var jobs: [Job] = []
    @Published var installation: UUID?
    @Published var installationMessage = ""
    @Published var saveError: String?
    @Published var dirty: Set<UUID> = []
    @Published var status = ""
    @Published var loading = false
    @Published var lastSync: Date?
    @Published var trust: Set<String> = []
    @Published var activeBlock: UUID?
    @Published var highlight: Reference?
    @Published var passagePrompt: PassagePrompt?
    @Published var clip: Reference?
    lazy var workspaces = WorkspaceList(defaults: isolated ? nil : .standard)
    private lazy var devices = isolated ? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) :
        URL.applicationSupportDirectory.appendingPathComponent("Formalith", isDirectory: true)
    lazy var host = MacHost(store: isolated ? .memory() : DeviceStore("host", defaults: .standard),
                            directory: devices.appendingPathComponent("Hosted Workspaces", isDirectory: true),
                            name: isolated ? "Study Mac" : Host.current().localizedName ?? "Mac")
    lazy var link = MacLink(store: isolated ? .memory() : DeviceStore("peer", defaults: .standard),
                            root: devices.appendingPathComponent("Connected", isDirectory: true))
    var connectedSpace: HostedSpace? {
        guard let library, link.location(library.id).path == library.root.path else { return nil }
        return link.cached.first { $0.id == library.id }
    }
    var quitting = false
    func stopEditors() {
        for session in projectSessions.values { session.end() }
    }

    private var projectSessions: [UUID: ProjectSession] = [:]
    func endSession(_ screen: Screen) {
        if let id = screen.record, let session = projectSessions.removeValue(forKey: id) { session.end() }
    }

    func currentFile(_ id: UUID) -> String? { projectSessions[id]?.path.nonempty }

    func session(_ id: UUID) -> ProjectSession {
        if let value = projectSessions[id] { return value }
        if projectSessions.count >= 8, let old = projectSessions.first(where: { $0.value.job == nil && $0.key != id }) {
            old.value.end()
            projectSessions.removeValue(forKey: old.key)
        }
        let value = ProjectSession()
        projectSessions[id] = value
        return value
    }
    var writer: Writer?
    var visibleMap: MapSnapshot?
    var mapViews = [String: MapCamera]()
    var backStack: [Visit] = []
    var forwardStack: [Visit] = []
    private var timer: Task<Void, Never>?
    private var autosave: Task<Void, Never>?
    private var noticeTimer: Task<Void, Never>?
    private var epoch = 0
    private var initial = true
    private let isolated: Bool

    init(isolated: Bool = CommandLine.arguments.contains("--gui")) {
        self.isolated = isolated
    }

    deinit { timer?.cancel() }
    var goal: UUID? { location.goal }
    var selected: Saved? { location.screen.record.flatMap { state.current[$0] } }
    var chat: Saved? { activeChat.flatMap { state.current[$0] } }
    var title: String { connectedSpace?.name ?? library.map { WorkspaceList.displayName($0.root) } ?? "Formalith" }

    func store() throws -> Library {
        guard let library else { throw Problem.message("Open a workspace first.") }
        return library
    }

    private func updateUsage() {
        usageTask?.cancel()
        guard let id = library?.id else { usage = nil; return }
        usageTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            guard let self else { return }
            let saved = state
            let cached = localReceipts
            do {
                let (local, report) = try await Task.detached(priority: .utility) {
                    let local = try cached ?? UsageJournal(id).read()
                    return (local, UsageReport(state: saved, local: local))
                }.value
                guard !Task.isCancelled, library?.id == id else { return }
                localReceipts = local
                usage = report
            } catch {
                if !Task.isCancelled { usage = nil }
            }
        }
    }

    func start() {
        guard initial else { return }
        initial = false
        startDevices()
        if !isolated {
            catalogObserver = AccountModels.shared.$catalog.dropFirst().receive(on: RunLoop.main)
                .sink { [weak self] _ in self?.host.changed() }
        }
        usageObserver = NotificationCenter.default.publisher(for: UsageJournal.changed).receive(on: RunLoop.main)
            .sink { [weak self] notice in
                guard let self, let workspace = self.library?.id, notice.object as? URL == UsageJournal(workspace).folder else { return }
                self.localReceipts = nil
                self.updateUsage()
            }
        if let index = CommandLine.arguments.firstIndex(of: "--gui") {
            if CommandLine.arguments.indices.contains(index + 1) { open(URL(fileURLWithPath: CommandLine.arguments[index + 1])) }
        } else if !workspaces.showAtLaunch,
                  let id = UserDefaults.standard.string(forKey: "lastConnectedWorkspace").flatMap(UUID.init(uuidString:)), link.includes(id) {
            open(link.location(id))
        } else if let recent = workspaces.startup {
            open(recent)
        }
    }

    private var showingWorkspaces: Bool {
        if case .workspaces = panel { return true }
        return false
    }

    func showWorkspaces() {
        guard panel == nil, !loading else { return }
        workspaces.feedback = nil
        if library == nil { visit(.home) }
        else { panel = .workspaces }
    }

    func choose(create: Bool) {
        guard !loading else { return }
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.canCreateDirectories = create
        picker.allowsMultipleSelection = !create
        picker.prompt = create ? "Create workspace here" : "Open"
        picker.message = create
            ? "Choose an empty folder. If you use cloud storage, keep the whole folder available offline."
            : "Select one workspace to open it or several to add to Workspaces. Each folder must contain workspace.json."
        guard picker.runModal() == .OK, let url = picker.urls.first else { return }
        let urls = picker.urls
        if urls.count == 1 { open(url, create: create); return }
        showWorkspaces()
        loading = true
        Task {
            defer { loading = false }
            do { try await workspaces.add(urls) }
            catch { workspaceError(error) }
        }
    }

    private func workspaceError(_ error: Error) {
        if (library == nil && location.screen != .settings) || showingWorkspaces {
            workspaces.feedback = .problem(error.localizedDescription)
        } else {
            report(error, title: "Couldn’t open workspace")
        }
    }

    func open(_ url: URL, create: Bool = false) {
        guard !loading else { return }
        if library?.root.path == url.standardizedFileURL.resolvingSymlinksInPath().path {
            if showingWorkspaces { panel = nil }
            return
        }
        guard jobs.isEmpty else { workspaceError(Problem.message("Finish or cancel running work before switching folders.")); return }
        do { try flush() } catch { workspaceError(error); return }
        loading = true
        Task { [self] in
            defer { loading = false }
            do {
                let (lib, lease, snapshot) = try await Task.detached(priority: .userInitiated) {
                    if !FileManager.default.fileExists(atPath: url.path) {
                        throw Problem.message("Can’t find “\(url.lastPathComponent)”. Reconnect its drive or use Open Folder to locate it.")
                    }
                    if create {
                        let keys: [URLResourceKey] = [.isDirectoryKey]
                        let URLs = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys)
                        if !URLs.allSatisfy({ $0.lastPathComponent == ".DS_Store" }) {
                            throw Problem.message("Create a new empty folder for the workspace. To reopen an existing workspace, use Open.")
                        }
                    }
                    let lib = try Library(url, create: create)
                    guard let lease = try Writer(library: lib) else {
                        throw Problem.message("Another instance is writing to this workspace. Switch to its window or retry after the active command ends.")
                    }
                    return try (lib, lease, lib.reconcile())
                }.value
                try lease.serve { [weak self] request in
                    guard let self else { return .failure(Problem.message("The workspace has closed.")) }
                    return await self.receive(request)
                }
                try flush()
                guard jobs.isEmpty else { throw Problem.message("Finish running work before switching folders.") }
                timer?.cancel()
                saveArrangement()
                writer = lease
                stopNearby()
                library = lib
                usage = nil
                localReceipts = nil
                state = snapshot
                announceCitations(snapshot, earlier: [])
                announceEditions(snapshot.records(.source), onOpen: true)
                epoch += 1
                location = Location()
                referencePane = nil
                tabs = []
                mapViews = [:]
                backStack = []
                forwardStack = []
                panel = nil
                composer = ""
                attachment = nil
                clip = nil
                highlight = nil
                passagePrompt = nil
                extraContext = []
                excludedContext = []
                activeBlock = nil
                readingPages = [:]
                readingViewport = nil
                returningViewport = nil
                unsent = [:]
                chatPositions = [:]
                preparedQuestion = nil
                retryOf = nil
                activeChat = nil
                pendingCourseChat = nil
                linkedWorkspaces = []
                drawing = nil
                sketch = nil
                mode = .discuss
                access = AgentOptions.defaultAccess
                literature = false
                navigation = NavigationSet.load(workspace: lib.id)
                loadArrangement(nil)
                trust = []
                stopEditors()
                projectSessions.removeAll()
                let connected = connectedSpace
                if connected == nil { workspaces.opened(lib.root) }
                if !isolated { UserDefaults.standard.set(connected?.id.uuidString, forKey: "lastConnectedWorkspace") }
                link.select(connected?.id)
                lastSync = Date()
                saveError = nil
                lastOpened = isolated ? nil : Device.option("selection.\(lib.id)").flatMap(UUID.init(uuidString:))
                timer = Task { [weak self] in
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .seconds(8)) } catch { return }
                        await self?.refresh()
                    }
                }
            } catch { workspaceError(error) }
        }
    }

    func remember() {
        guard let item = selected, !item.record.archived, ![.relation, .proposal].contains(item.kind) else { return }
        lastOpened = item.id
        if let library, !isolated {
            UserDefaults.standard.set(item.id.uuidString, forKey: "selection.\(library.id)")
        }
    }

    func report(_ error: Error, title: String = "Formalith") {
        guard !(error is CancellationError) else { return }
        notice = Notice(title: title, message: error.localizedDescription)
    }

    func tell(_ message: String) {
        noticeTimer?.cancel()
        status = message
        noticeTimer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            self?.status = ""
        }
    }

    func attempt(_ action: () throws -> Void) {
        do { try action() } catch { report(error) }
    }

    @discardableResult
    func perform(_ label: String, record: UUID? = nil, finish: (@MainActor () -> Void)? = nil,
                 action: @escaping @MainActor (Library) async throws -> Void) -> UUID {
        let id = UUID()
        let worker = Task {
            defer {
                jobs.removeAll { $0.id == id }
                finish?()
            }
            do {
                guard !quitting else { throw CancellationError() }
                try Task.checkCancellation()
                try flush()
                let lib = try store()
                try await action(lib)
            } catch { report(error, title: label) }
        }
        jobs.append(Job(id: id, label: label, record: record, cancel: { worker.cancel() }))
        return id
    }

    func refresh(_ explicit: Bool = false) async {
        guard let library, dirty.isEmpty, !loading else { return }
        let before = epoch
        do {
            let snapshot = try await Task.detached(priority: .utility) { try library.reconcile() }.value
            guard epoch == before, dirty.isEmpty, self.library === library else { return }
            let old = state.citationReviews
            let changedBooks = snapshot.records(.source).filter {
                $0.record.content.source?.original != state.current[$0.id]?.record.content.source?.original
            }
            adopt(snapshot)
            announceEditions(changedBooks)
            lastSync = Date()
            if explicit { tell(snapshot.pending.isEmpty ? "Checked local changes" : "Waiting for \(snapshot.pending.count) files") }
            announceCitations(snapshot, earlier: old)
        } catch {
            if explicit { report(error) }
            else { status = "Folder unavailable · \(error.localizedDescription)" }
        }
    }

    private func announceCitations(_ snapshot: LibraryState, earlier: [CitationChange]) {
        let policy = UserDefaults.standard.string(forKey: "citation.alerts") ?? "Review only"
        guard policy != "None" else { return }
        let added = snapshot.citationReviews.filter { !earlier.contains($0) }
        if !added.isEmpty {
            tell("Check \(added.count) changed citation\(added.count == 1 ? "" : "s") in Review")
        } else if policy == "Every change", !snapshot.refreshedKeys.isEmpty {
            tell("Updated bibliography · " + snapshot.refreshedKeys.joined(separator: ", ").clipped(120))
        }
    }

    func announceEditions(_ books: [Saved], onOpen: Bool = false) {
        let policy = UserDefaults.standard.string(forKey: "citation.alerts") ?? "Review only"
        guard policy != "None" else { return }
        let links = books.flatMap { $0.record.content.source?.editionLinks ?? [] }
        let unresolved = links.filter { $0.route == .choose }.count
        let matched = links.filter(\.matched).count
        var alerts = [String]()
        if !onOpen && policy == "Every change" && matched > 0 { alerts.append("Matched pages · \(matched)") }
        if unresolved > 0 { alerts.append("Compare editions in Review · \(unresolved)") }
        if !alerts.isEmpty { tell(alerts.joined(separator: "    ")) }
    }

    func adopt(_ snapshot: LibraryState) {
        epoch += 1
        var snapshot = snapshot
        for id in dirty { snapshot.current[id] = state.current[id] }
        if snapshot.admitted != state.admitted, let id = library?.id, host.shares.contains(where: { $0.id == id }) {
            host.changed()
        }
        if snapshot.current != state.current || snapshot.admitted != state.admitted || snapshot.conflicts != state.conflicts || snapshot.pending != state.pending ||
            snapshot.citationReviews != state.citationReviews { state = snapshot }
    }

    func accept(_ item: Saved) {
        epoch += 1
        state.admitted[item.id, default: []].insert(item.revision)
        if !dirty.contains(item.id) { state.current[item.id] = item }
        if let id = library?.id {
            if host.shares.contains(where: { $0.id == id }) { host.changed() }
            if connectedSpace != nil { link.localChange(id) }
        }
    }

    @discardableResult
    func add(_ record: Record, author: String = "You", navigate: Bool = true) throws -> Saved {
        let item = try store().save(record, author: author)
        accept(item)
        if navigate { panel = nil; visit(.item(item.id)) }
        return item
    }

    func mutate(_ id: UUID, _ body: (inout Record) -> Void) {
        guard var item = state.current[id] else { return }
        let before = item.record
        body(&item.record)
        guard item.record != before else { return }
        state.current[id] = item
        epoch += 1
        dirty.insert(id)
        autosave?.cancel()
        autosave = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(680))
                try self?.flush()
            } catch is CancellationError {} catch { self?.saveError = error.localizedDescription }
        }
    }

    func flush(assisted: UUID? = nil, by author: String = "You") throws {
        guard !dirty.isEmpty else { return }
        let lib = try store()
        for id in Array(dirty) {
            guard let current = state.current[id] else { throw Problem.message("Unsaved record unavailable.") }
            do {
                let value = try lib.save(current.record, base: current.revision, author: id == assisted ? author : "You")
                dirty.remove(id)
                accept(value)
            } catch {
                saveError = error.localizedDescription
                throw error
            }
        }
        saveError = nil
    }

    func recover(_ id: UUID, copy: Bool) {
        attempt {
            guard dirty.contains(id), let item = state.current[id] else { return }
            let lib = try store()
            var recovered: Saved?
            if copy {
                var record = item.record
                record.id = UUID()
                record.title = "Recovered · " + (item.title.nonempty ?? item.kind.label)
                recovered = try lib.save(record, author: "Recovered draft")
            }
            let snapshot = try lib.reconcile()
            dirty.remove(id)
            adopt(snapshot)
            if dirty.isEmpty { saveError = nil }
            if let recovered { visit(.item(recovered.id)) }
        }
    }

    func binding<T>(_ item: Saved, _ key: WritableKeyPath<Record, T>) -> Binding<T> {
        Binding(get: { (self.state.current[item.id]?.record ?? item.record)[keyPath: key] },
                set: { newValue in self.mutate(item.id) { $0[keyPath: key] = newValue } })
    }

    func fields<T>(_ item: Saved, _ key: WritableKeyPath<Content, T?>, _ fallback: T) -> Binding<T> {
        Binding(get: { self.state.current[item.id]?.record.content[keyPath: key] ?? fallback },
                set: { value in self.mutate(item.id) { $0.content[keyPath: key] = value } })
    }

    func receive(_ request: Invocation) async -> Reply {
        do {
            let library = try store()
            guard !quitting else { throw Problem.message("Formalith is closing this workspace.") }
            guard request.workspace == library.id, request.root == library.root.path, let writer else {
                throw Problem.message("The active workspace changed.")
            }
            let args = CommandArguments(values: request.arguments, cwd: request.cwd)
            switch request.command {
            case "window":
                let width = try args.argument(1)
                if let action = WindowReviewAction(rawValue: width) {
                    return try await reviewWindow(action, instance: request.instance, route: args.values.dropFirst(2).first)
                }
                if width == "workspaces" || width == "resume" {
                    if width == "workspaces" {
                        try await changeWindow("show")
                        showWorkspaces()
                    } else if showingWorkspaces {
                        panel = nil
                    }
                    return try .success(["workspaces": showingWorkspaces])
                }
                if ["show", "close", "fullscreen", "normal"].contains(width) {
                    try await changeWindow(width)
                    return try .success(["visible": windowVisible, "fullScreen": fullScreen])
                }
                if width == "fit" { try fitWindow() }
                else {
                    guard let x = Int(width), let y = Int(try args.argument(2)) else {
                        throw Problem.message("Use window fit or window WIDTH HEIGHT in points.")
                    }
                    try fitWindow(CGSize(width: x, height: y))
                }
                await Task.yield()
                return try .success(display)
            case "views":
                return try .success(navigationCommand(args))
            case "select":
                if request.arguments == ["select", "--home"] {
                    visit(.home)
                    return try .success(["home": true])
                }
                if request.arguments == ["select", "--back"] {
                    back()
                    return try .success(["back": true])
                }
                if request.arguments == ["select", "--map"] {
                    visit(.map(nil))
                    try await changeWindow("show")
                    return try .success(["map": "workspace"])
                }
                let ref = try select(args)
                try await changeWindow("show")
                return try .success(["selection": ref.record.uuidString, "anchor": ref.locator])
            case "jobs":
                return try .success(jobs.map { ["id": $0.id.uuidString, "label": $0.label] })
            case "cancel":
                let id = try args.id(args.argument(1))
                guard let job = jobs.first(where: { $0.id == id }) else { throw Problem.message("No such active job.") }
                job.cancel()
                return try .success(["cancelling": id.uuidString])
            default: break
            }
            let service = CommandService(library: library, instance: writer.instance, owner: "desktop",
                                         selection: location.screen.record, reference: referencePane?.ref, map: visibleMap, transcript: transcript?.snapshot, layout: display, fullScreen: fullScreen, windowVisible: windowVisible, jobs: jobs.map { $0.id.uuidString }, prepare: { [weak self] in
                guard let self, !self.quitting, self.library === library else { throw CancellationError() }
                try self.flush()
            })
            if ["doctor", "observe", "validate", "receipt", "list", "show", "versions", "diff", "history", "context", "models"].contains(request.command) {
                return await service.handle(request)
            }
            if request.command != "search" { try flush() }
            guard !jobs.contains(where: { $0.id == request.operation }) else { throw Problem.message("This operation is already running.") }
            let worker = Task { await service.handle(request) }
            jobs.append(Job(id: request.operation, label: "CLI · " + request.command, record: nil, cancel: { worker.cancel() }))
            defer { jobs.removeAll { $0.id == request.operation } }
            let result = await worker.value
            if request.command == "search" { return result }
            do { try flush() } catch { saveError = error.localizedDescription }
            await refresh()
            return result
        } catch { return .failure(error, operation: request.operation) }
    }
}
