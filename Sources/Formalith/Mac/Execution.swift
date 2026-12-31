import CryptoKit
import Foundation
import Vault

struct RunReceipt: Sendable {
    let id: UUID
    let signature: String

    func previous(in library: Library) throws -> Saved? {
        if let receipt = try library.vault.receipt(id) {
            let original = try Saved(receipt)
            guard original.id == id, case .result(let started) = original.record.content, started.runRequest == signature else {
                throw VaultError.operationReused(id)
            }
            let current = try library.get(id)
            guard case .result(let result) = current.record.content, result.runRequest == signature else {
                throw Problem.message("The result changed. Inspect the saved history before starting another run.")
            }
            return current
        }
        return nil
    }

    func perform(in library: Library, target: Saved?, source: String, action: String, goal: UUID? = nil,
                 work: @Sendable (Runner) async throws -> RunOutput) async throws -> Saved {
        if let saved = try previous(in: library) { return saved }
        var initial = ResultRecord(input: target?.ref, source: source, action: action, state: .incomplete,
                                   diagnostics: "Execution requested. No final output has been saved. Check active jobs before starting another run.",
                                   runRequest: signature)
        var record = Record(id: id, title: target?.title ?? source.clipped(66), content: .result(initial),
                            goals: target?.record.goals ?? goal.map { [$0] } ?? [])
        let started = try library.save(record, author: "Tool", operation: id)
        do {
            try Task.checkCancellation()
            let output = try await work(Runner(library))
            try Task.checkCancellation()
            var result = output.result
            result.runRequest = signature
            record.content = .result(result)
        } catch {
            initial.state = Task.isCancelled || error is CancellationError ? .cancelled : .failed
            initial.diagnostics = error.localizedDescription
            initial.finished = Date()
            record.content = .result(initial)
        }
        return try library.save(record, base: started.revision, author: "Tool")
    }
}

extension CommandService {
    func executeOnce(_ request: Invocation, args: CommandArguments, goal: UUID?) async throws -> Reply {
        let receipt = try RunReceipt(id: request.operation, signature: Codec.encode(args.values).digest)
        if let current = try receipt.previous(in: library) {
            return try .success(RecordSummary(current, full: true))
        }
        let target: Saved?
        let source: String
        let action: String
        if request.command == "calculate" {
            target = nil
            let entered = try args.argument(1)
            source = CalculationInput(text: entered).local ?? entered
            action = "Calculation"
        } else {
            let item = try library.get(args.id(args.argument(1)))
            guard item.revision == (try args.required("base")), let project = item.record.content.project else {
                throw Problem.message("Select an executable project at its current revision.")
            }
            target = item
            source = item.record.text
            action = project.language.rawValue
        }

        let final = try await receipt.perform(in: library, target: target, source: source, action: action, goal: goal) { runner in
            if let target, request.command == "fix-build" {
                return try await runner.repair(target, review: args.values.contains("--review"), prepare: prepare)
            } else if let target { return try await runner.execute(target, kernel: args.option("kernel")) }
            else { return try await runner.calculate(source, goal: goal) }
        }
        return try .success(RecordSummary(final, full: true))
    }
}

extension Invocation {
    func importID(at index: Int) -> UUID {
        guard index != 0 else { return operation }
        let bytes = SHA256.hash(data: Data("formalith-import/\(operation)/\(index)".utf8))
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }
}

extension Record {
    func wasImported(as original: Record) -> Bool {
        guard case .source(var source) = content, case .source(let earlier) = original.content else { return self == original }
        guard source.units.count == earlier.units.count,
              source.catalogEvidence?.count == earlier.catalogEvidence?.count else { return false }
        for index in source.units.indices { source.units[index].id = earlier.units[index].id }
        if var evidence = source.catalogEvidence, let originalEvidence = earlier.catalogEvidence {
            for index in evidence.indices { evidence[index].observedAt = originalEvidence[index].observedAt }
            source.catalogEvidence = evidence
        }
        var normalized = self
        normalized.content = .source(source)
        return normalized == original
    }
}

actor CommandJob {
    private let service: CommandService
    private let request: Invocation
    private var worker: Task<Reply, Never>?
    private var cancelled = false

    init(_ service: CommandService, _ request: Invocation) {
        self.service = service
        self.request = request
    }

    func run() async -> Reply {
        let worker = Task { await service.handle(request) }
        self.worker = worker
        if cancelled { worker.cancel() }
        return await worker.value
    }

    func stop() {
        cancelled = true
        worker?.cancel()
    }

    func control(_ incoming: Invocation) async -> Reply {
        do {
            let id = request.operation
            switch incoming.command {
            case "observe", "doctor", "show", "list", "history", "receipt", "trace", "context", "storage", "validate":
                var observer = service
                observer.jobs = [id.uuidString]
                return await observer.handle(incoming)
            case "jobs":
                return try .success([["id": id.uuidString, "label": "CLI · " + request.command]])
            case "cancel":
                let args = CommandArguments(values: incoming.arguments, cwd: incoming.cwd)
                guard try args.id(args.argument(1)) == id else { throw Problem.message("No such active job.") }
                stop()
                return try .success(["cancelling": id.uuidString])
            default:
                throw Problem.message("The CLI is running \(request.command) · \(id). Wait for it to finish or cancel that job.")
            }
        } catch { return .failure(error, operation: incoming.operation) }
    }
}
