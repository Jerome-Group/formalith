import Engines
import SwiftUI

@MainActor
final class ProjectSession: ObservableObject {
    @Published var path = ""
    @Published var showing = ViewMode.source
    @Published var footer = false
    @Published var latest: RunOutput?
    @Published var job: UUID?
    @Published var live = false
    @Published var insight: LeanFeedback?
    @Published var inspecting = false
    @Published var issue: String?
    @Published var partial = false
    private var reviewed: Project?

    func trust(_ project: Project) { reviewed = project }

    func permits(_ project: Project) -> Bool {
        reviewed?.language == project.language && reviewed?.root == project.root && reviewed?.files == project.files
    }

    func typing(in project: Project, path: String, text: String) {
        if permits(project) { reviewed?.files[path] = .text(text) }
    }

    func invalidateIfNeeded(_ project: Project) {
        guard reviewed != nil, !permits(project) else { return }
        reviewed = nil
        live = false
        cancelInspection()
        insight = nil
        issue = "Project files changed outside the editor. Review them before running again."
    }
    @Published private(set) var buildScheduled = false
    @Published var version = ""
    private var inspection: Task<Void, Never>?
    private var typingDelay: Task<Void, Never>?
    private var server: LeanEditor?
    private var header = [String]()
    private var serverID = UUID()
    private static var workers: [UUID: Task<Void, Never>] = [:]

    private func begin(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let id = UUID()
        let task = Task {
            defer { Self.workers.removeValue(forKey: id) }
            await work()
        }
        Self.workers[id] = task
        return task
    }

    static var hasWorkers: Bool { !workers.isEmpty }

    static func drain() async {
        let tasks = Array(workers.values)
        tasks.forEach { $0.cancel() }
        for task in tasks { await task.value }
    }
    private var auto: Task<Void, Never>?
    private var token = UUID()
    private var nextBuild = false
    var actual: Saved?
    let cursor = EditorCursor()
    let reader = ReaderController()

    enum ViewMode: String, CaseIterable { case source = "Source", split = "Split", preview = "PDF", notebook = "Cells" }
    func setup(_ item: Saved, anchor: Reference?) {
        guard let project = item.record.content.project else { return }
        if path.isEmpty {
            path = project.writingFile
            if project.language == .manuscript { showing = .split }
            if project.language == .notebook { showing = .notebook }
        }
        if project.files[path] == nil { path = project.root }
        if let anchor, anchor.record == item.id, let name = anchor.file, project.files[name] != nil {
            jump(name, line: anchor.line ?? 1)
        }
    }

    func showFile(_ file: String) {
        if showing == .preview { showing = .split }
        if showing == .notebook { showing = .source }
        path = file
    }

    func jump(_ file: String, line: Int, column: Int = 1) {
        showFile(file)
        DispatchQueue.main.async { [weak self] in self?.cursor.jump(file: file, line: line, column: column) }
    }

    func end() {
        pause()
        reviewed = nil
        live = false
    }

    func pause() {
        cancelInspection()
        cursor.assistance.dismiss()
        cancelBuildDelay()
        reader.onDoubleClick = nil
    }

    func run(_ id: UUID, desk: Desk, through: Int? = nil, kernel: String? = nil, automatic: Bool = false, openPreview: Bool = false) {
        guard job == nil else { if automatic { nextBuild = true }; return }
        cancelBuildDelay()
        if automatic && !needsBuild(id, desk: desk) { return }
        desk.attempt {
            try desk.flush()
            let input = try desk.store().get(id)
            guard let project = input.record.content.project else { return }
            if automatic {
                guard project.language == .manuscript, desk.selected?.revision == input.revision,
                      needsBuild(id, desk: desk) else { return }
            }
            if project.language != .manuscript && !permits(project) { throw Problem.message("Review the project before running its code.") }
            let label = project.language == .manuscript ? "Build" : project.language == .lean ? "Check" : "Run"
            issue = nil
            let jobID = desk.perform("\(label) · \(input.title)", record: id, finish: { [self] in
                job = nil
                if nextBuild {
                    nextBuild = false
                    if !Task.isCancelled { run(id, desk: desk, automatic: true) }
                }
            }) { [self] library in
                let output: RunOutput
                let saved: Saved
                if let workspace = desk.connectedSpace {
                    guard kernel == nil else { throw Problem.message("Use the project’s saved kernel when running on the host Mac.") }
                    let run = HostProject(item: id, revision: input.revision, through: through)
                    saved = try await desk.link.perform(HostWork(workspace: workspace.id, action: .execute(run))) { [desk] event in
                        if case .progress(let message) = event { await desk.tell(message) }
                    }
                    guard case .result(let result) = saved.record.content, result.input?.record == input.id,
                          result.input?.revision == input.revision else { throw HostFailure.stale }
                    output = RunOutput(record: saved.record)
                } else {
                    output = try await Runner(library).execute(input, through: through, kernel: kernel)
                    saved = try desk.add(output.record, author: "Tool", navigate: false)
                }
                actual = saved
                version = input.revision
                latest = output
                if project.language == .manuscript {
                    partial = false
                    if !automatic { showing = openPreview && output.result.state == .completed ? .preview : .split }
                    footer = output.result.state != .completed
                } else {
                    footer = project.language != .notebook || output.result.state != .completed
                }
                desk.tell("\(output.result.action) · \(output.result.state.rawValue)")
            }
            job = jobID
        }
    }

    func repair(_ id: UUID, desk: Desk) {
        guard job == nil else { return }
        cancelBuildDelay()
        issue = nil
        footer = true
        job = desk.perform("Fix build", record: id, finish: { [self] in
            job = nil
            if nextBuild { queueBuild(id, desk: desk, enabled: !Task.isCancelled) }
        }) { [self] library in
            let input = try library.get(id)
            let output = try await Runner(library).repair(input, review: AgentOptions.load().reviewChanges) {
                guard !desk.quitting && desk.library === library else { throw CancellationError() }
                try desk.flush()
            }
            let current = try library.get(id)
            if current.revision == output.result.input?.revision {
                desk.accept(current)
            }
            actual = try desk.add(output.record, author: "Tool", navigate: false)
            version = output.result.input?.revision ?? input.revision
            latest = output
            partial = false
            showing = .split
            desk.tell(output.result.output.components(separatedBy: "\n").first ?? "Repair finished")
            await desk.refresh()
        }
    }

    private func cancelBuildDelay() {
        auto?.cancel()
        auto = nil
        nextBuild = false
        buildScheduled = false
    }

    private func needsBuild(_ id: UUID, desk: Desk) -> Bool {
        guard !desk.quitting, let item = desk.selected, item.id == id, item.kind == .manuscript,
              !item.record.archived, desk.state.conflicts[id] == nil, desk.state.waiting[id] == nil,
              Device.canTypeset else { return false }
        if desk.dirty.contains(id) { return true }
        return !desk.state.results(for: id).contains { saved, result in
            result.input?.revision == item.revision && desk.state.conflicts[saved.id] == nil && desk.state.waiting[saved.id] == nil
        }
    }

    func queueBuild(_ id: UUID, desk: Desk, enabled: Bool, delay: Duration = .milliseconds(950)) {
        cancelBuildDelay()
        guard enabled, needsBuild(id, desk: desk) else { return }
        buildScheduled = true
        auto = Task { [weak self, weak desk] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, let desk else { return }
            self.auto = nil
            self.buildScheduled = false
            guard self.needsBuild(id, desk: desk) else { return }
            self.run(id, desk: desk, automatic: true)
        }
    }

    func cancelInspection() {
        typingDelay?.cancel()
        inspection?.cancel()
        server = nil
        serverID = UUID()
        token = UUID()
        inspecting = false
    }

    func inspect(_ item: Saved, wait: Bool) {
        guard let project = item.record.content.project, permits(project), path.hasSuffix(".lean"),
              let text = project.files[path]?.text else { return }
        typingDelay?.cancel()
        let line = cursor.line, column = cursor.column, file = path
        let requestID = UUID()
        token = requestID
        issue = nil
        insight = nil
        inspecting = true
        footer = true
        typingDelay = Task { [weak self] in
            if wait {
                do { try await Task.sleep(for: .milliseconds(230)) } catch { return }
            }
            guard let self, self.token == requestID, self.permits(project), self.path == file else { return }
            let imports = text.components(separatedBy: .newlines).filter { $0.contains("import ") }
            if let server = self.server, self.header == imports, self.live {
                server.update(id: requestID, text: text, line: line, column: column)
                return
            }
            self.startServer(requestID, project: project, file: file, text: text, line: line, column: column, imports: imports)
        }
    }

    private func startServer(_ request: UUID, project: Project, file: String, text: String, line: Int, column: Int, imports: [String]) {
        inspection?.cancel()
        let generation = UUID()
        serverID = generation
        header = imports
        let modules = project.files.filter { $0.key.hasSuffix(".lean") }.compactMapValues { $0.text?.utf8Data }
        let editor = live ? LeanEditor(initial: request) { [weak self] ticket, feedback in
            Task { @MainActor in
                guard let self, self.serverID == generation, self.token == ticket else { return }
                self.insight = feedback
                self.inspecting = false
            }
        } : nil
        server = editor
        inspection = begin { [weak self] in
            defer {
                if self?.serverID == generation {
                    self?.server = nil
                    if self?.token == request || editor != nil { self?.inspecting = false }
                }
            }
            do {
                let budget = editor == nil ? RunLimits(timeout: 135) : RunLimits(timeout: 1200, maximumOutputBytes: 32 * 1024 * 1024)
                let result = try await Device.engines.inspectLean(source: text, project: Device.leanProject, line: line, column: column,
                                                                  path: file, files: modules, editor: editor, limits: budget)
                try Task.checkCancellation()
                guard let self, self.serverID == generation else { return }
                if self.token == request { self.insight = result.feedback }
                if !result.run.succeeded, editor != nil {
                    self.issue = result.diagnostics.last?.message ?? "Lean stopped. Move the cursor to restart live checks."
                }
            } catch {
                if !Task.isCancelled, self?.serverID == generation { self?.issue = error.localizedDescription }
            }
        }
    }
}
