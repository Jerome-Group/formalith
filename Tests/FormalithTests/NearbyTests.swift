import CoreImage
import Foundation
import Providers
import XCTest
@testable import Formalith

@MainActor
final class NearbyTests: XCTestCase {
    private let workspace = UUID()
    private let record = Record(title: "Lines", content: .exercise(Exercise(prompt: "How many lines?", solution: "Unopened")))
    private let question = "Why divide?"

    private var request: NearbyQuestion {
        NearbyQuestion(workspace: workspace, record: record.id, revision: String(repeating: "a", count: 64),
                       passage: "Each line has q-1 nonzero vectors.", question: question)
    }

    func testCopyIsScopedAndContainsNoStudyMaterial() throws {
        let session = NearbySession(workspace: workspace)
        XCTAssertEqual(session.code.components(separatedBy: ".").count, 4)
        XCTAssertThrowsError(try NearbySession(code: session.code, workspace: UUID()))
        XCTAssertThrowsError(try NearbySession(code: session.code + ".", workspace: workspace))
        XCTAssertThrowsError(try NearbySession(code: "https://example.org", workspace: workspace))
        XCTAssertNotEqual(session.code, NearbySession(workspace: workspace).code)
        let scanned = try NearbySession(code: session.code, workspace: workspace)
        XCTAssertEqual(scanned.workspace, workspace)
        XCTAssertEqual(scanned.name, session.name)
    }

    func testCodeScansWithQuietZone() throws {
        let session = NearbySession(workspace: workspace)
        let code = try XCTUnwrap(session.pairingImage)
        let detector = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: nil))
        let scanned = detector.features(in: CIImage(cgImage: code)).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        XCTAssertEqual(scanned.count, 1)
        XCTAssertTrue(scanned.first == session.code)
    }

    func testOnlyReviewedPassageAndQuestionReachCodex() throws {
        let saved = Saved(record: record, revision: request.revision, date: Date(), author: "Human")
        var state = LibraryState()
        state.current[record.id] = saved
        for profile in MathProfile.allCases {
            let answer = try request.prepare(workspace: workspace, state: state, excluding: [], options: AgentOptions(profile: profile))
            XCTAssertEqual(answer.request.model, profile.choice.model)
            XCTAssertEqual(answer.request.effort, profile.choice.effort)
        }
        let options = AgentOptions(model: "reading", effort: "medium")
        let reply = try request.prepare(workspace: workspace, state: state, excluding: [], options: options)
        XCTAssertEqual(reply.request.route, .codexChatGPT)
        XCTAssertEqual(reply.request.tools, [])
        XCTAssertEqual(reply.request.model, "reading")
        XCTAssertEqual(reply.material, record.id)
        XCTAssertEqual(reply.request.input, [.text(request.passage), .text(question)])
        XCTAssertThrowsError(try request.prepare(workspace: UUID(), state: state, excluding: [], options: options))
        XCTAssertThrowsError(try request.prepare(workspace: workspace, state: state, excluding: [record.id], options: options))
        var api = options
        api.route = .openAICompatible(OpenAIEndpoint(baseURL: URL(string: "https://example.org/v1")!))
        XCTAssertThrowsError(try request.prepare(workspace: workspace, state: state, excluding: [], options: api))
        state.current[record.id]?.revision = "newer"
        XCTAssertThrowsError(try request.prepare(workspace: workspace, state: state, excluding: [], options: options))
    }

    func testPassageUsesOnlyThePairedHostsAdvertisedModels() throws {
        let saved = Saved(record: record, revision: request.revision, date: Date(), author: "Human")
        var state = LibraryState()
        state.current[record.id] = saved
        let options = AgentOptions(model: "reading", effort: "medium")
        let selected = HostModel(id: "gpt-6-luna", effort: "max")
        var message = request
        message.model = selected
        let wire = try Codec.decode(NearbyQuestion.self, Codec.encode(message))
        XCTAssertThrowsError(try wire.prepare(workspace: workspace, state: state, excluding: [], options: options))
        let stale = [HostModel(id: selected.id, effort: "low")]
        XCTAssertThrowsError(try wire.prepare(workspace: workspace, state: state, excluding: [], options: options, allowedModels: stale))
        let response = try wire.prepare(workspace: workspace, state: state, excluding: [], options: options, allowedModels: [selected])
        XCTAssertEqual(response.request.model, selected.id)
        XCTAssertEqual(response.request.effort, selected.effort)
        XCTAssertEqual(response.request.input, [.text(message.passage), .text(question)])
        XCTAssertTrue(response.request.tools.isEmpty)
    }

    func testResumeSavedPassageOnlyWhenItsContentsAndDrawingStillMatch() throws {
        let origin = Reference(record: record.id, revision: request.revision, quote: "Original wording.")
        let sketch = Reference(record: UUID(), revision: "ink")
        let first = Turn(mode: .discuss, question: question, passage: origin, status: .finished,
                         chatID: UUID(), sketch: sketch, submittedExcerpt: request.passage)
        let saved = try Codec.decode(Turn.self, Codec.encode(first))
        var retry = first
        retry.id = UUID()
        XCTAssertEqual(retry.resumingDraft(saved).id, first.id)
        XCTAssertEqual(retry.resumingDraft(saved).passage, origin)
        XCTAssertEqual(retry.resumingDraft(saved).submittedExcerpt, request.passage)
        retry.sketch = nil
        XCTAssertEqual(retry.resumingDraft(saved).id, retry.id)
        retry.sketch = sketch
        retry.submittedExcerpt = "Edited wording"
        XCTAssertEqual(retry.resumingDraft(saved).id, retry.id)
        retry.submittedExcerpt = request.passage
        retry.chatID = UUID()
        XCTAssertEqual(retry.resumingDraft(saved).id, retry.id)
    }

    func testSavedExchangeDistinguishesEditedTextFromItsSource() throws {
        let original = Reference(record: record.id, revision: request.revision, quote: "Original wording.")
        let reply = NearbyReply(answer: "Use the fibers.", model: "fixture", effort: "low")
        let turn = try request.exchange(reply, in: UUID(), origin: original)
        let reopened = try Codec.decode(Turn.self, Codec.encode(turn))
        XCTAssertEqual(reopened.passage, original)
        XCTAssertEqual(reopened.submittedExcerpt, request.passage)
        XCTAssertEqual(reopened.nextQuestions?.directions.count, 3)
        XCTAssertNil(reopened.usage)
        var moved = original
        moved.revision = "stale"
        XCTAssertThrowsError(try request.exchange(reply, in: UUID(), origin: moved))
        XCTAssertThrowsError(try request.exchange(reply, in: UUID(), origin: original, sketch: original))
    }

    func testQuestionFramesStayCompatibleAndCalculatorIsWorkspaceBound() throws {
        let old = try JSONEncoder().encode(request)
        guard case .question(let question) = try JSONDecoder().decode(NearbyMessage.self, from: old) else { return XCTFail() }
        XCTAssertEqual(question, request)
        let sent = try JSONEncoder().encode(NearbyMessage.question(request))
        XCTAssertEqual(try JSONDecoder().decode(NearbyQuestion.self, from: sent), request)
        let reading = NearbyCalculation(workspace: workspace, calculation: .interpret(.init(text: "Which term?")))
        XCTAssertThrowsError(try reading.validate(for: UUID()))
        let other = try JSONEncoder().encode(NearbyMessage.calculator(reading))
        XCTAssertThrowsError(try JSONDecoder().decode(NearbyQuestion.self, from: other))
        let invalid = NearbyCalculation(workspace: workspace, calculation: .evaluate("factor("))
        XCTAssertThrowsError(try invalid.validate(for: workspace))
        let photo = NearbyCalculation(workspace: workspace, calculation: .interpret(.init(image: Data())))
        XCTAssertThrowsError(try photo.validate(for: workspace))
    }

    func testPairedCalculationRejectsWrongStageOrWrongExpression() async throws {
        let host = try NearbyHost(workspace: workspace, loopback: true, calculator: { _ in
            .computed(ComputedValue(expression: "1+2", value: "3", latex: "3", environment: "Sample",
                                    started: Date(), finished: Date()))
        }) { _ in throw NearbyFailure.reply }
        defer { host.stop() }
        for step: NearbyCalculation.Step in [.interpret(.init(text: "What is two plus three?")), .evaluate("1+3")] {
            do {
                _ = try await host.session.calculate(step, loopback: true)
                XCTFail("A reply to a different request was displayed.")
            } catch { XCTAssertEqual(error as? NearbyFailure, .calculator) }
        }
    }

    func testPairedCalculationRunsOnMacOnlyAfterReview() async throws {
        guard ProcessInfo.processInfo.environment["FORMALITH_TEST_PYTHON"] != nil else { throw XCTSkip("Configure the Mac SymPy engine.") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = try Library(directory, create: true)
        var requests = 0
        let host = try NearbyHost(workspace: library.id, loopback: true, calculator: { request in
            requests += 1
            return try await request.perform(in: library.id, options: .init())
        }) { _ in throw NearbyFailure.reply }
        defer { host.stop() }
        let device = try NearbySession(code: host.session.code, workspace: library.id)
        let proposal = try await device.calculate(.interpret(.init(text: "Integrate x² from 0 to 1")), loopback: true)
        guard case .review(let reading) = proposal else { return XCTFail() }
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(reading.expression, "integrate(x^2, (x, 0, 1))")
        XCTAssertTrue(try library.read().active.isEmpty)
        let revised = "integrate(x^3, (x, 0, 1))"
        let value = try await device.calculate(.evaluate(revised), loopback: true)
        guard case .computed(let result) = value else { return XCTFail() }
        XCTAssertEqual(requests, 2)
        XCTAssertEqual(result.value, "1/4")
        XCTAssertEqual(result.latex, #"\frac{1}{4}"#)
        XCTAssertTrue(result.work?.contains(#"\int"#) == true)
        XCTAssertTrue(result.work?.contains(#"x^{3}"#) == true)
        XCTAssertTrue(try library.read().active.isEmpty)
        let saved = try result.save(in: library)
        let restored = try library.get(saved.id)
        guard case .result(let receipt) = restored.record.content, let key = receipt.files["value.tex"] else { return XCTFail() }
        XCTAssertEqual(receipt.source, revised)
        XCTAssertEqual(try library.vault.data(key), result.latex.utf8Data)
        XCTAssertTrue(try UsageJournal(library.id).read().isEmpty)
    }

    func testCalculatorOnSimulator() async throws {
        guard let device = ProcessInfo.processInfo.environment["FORMALITH_TEST_SIMULATOR"], UUID(uuidString: device) != nil else {
            throw XCTSkip("Use bin/mobile paired with a booted simulator.")
        }
        let simulator = try SimulatorApp(device)
        let nonce = UUID().uuidString
        let root = simulator.cache.appendingPathComponent(nonce)
        let code = root.appendingPathExtension("pair")
        let reply = root.appendingPathExtension("result")
        defer { for file in [root, code, reply] { try? FileManager.default.removeItem(at: file) } }
        try simulator.launch(["--check-pairing", nonce, "--formalith-audit", "--formalith-shelf-calculator"])
        let marker = try await simulator.waitFor(root)
        let id = try XCTUnwrap(UUID(uuidString: String(decoding: marker, as: UTF8.self)))
        var requests = 0
        let host = try NearbyHost(workspace: id, loopback: true, calculator: { message in
            requests += 1
            guard case .evaluate("integrate(x^3, (x, 0, 1))") = message.calculation else { throw NearbyFailure.expression }
            return try await message.perform(in: id, options: .init())
        }) { _ in throw NearbyFailure.reply }
        defer { host.stop() }
        try host.session.code.utf8Data.write(to: code, options: .atomic)
        let bytes = try await simulator.waitFor(reply)
        guard let receipt = try? Codec.decode(ComputedValue.self, bytes) else {
            return XCTFail(String(decoding: bytes, as: UTF8.self))
        }
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(receipt.value, "1/4")
        XCTAssertEqual(receipt.latex, #"\frac{1}{4}"#)
        XCTAssertTrue(receipt.work?.contains(#"x^{3}"#) == true)
    }

    func testPairedRequestAndStop() async throws {
        let host = try NearbyHost(workspace: workspace, loopback: true) { message in
            XCTAssertEqual(message, self.request)
            return NearbyReply(answer: "Count each line once.", model: "fixture", effort: "low")
        }
        defer { host.stop() }
        let session = try NearbySession(code: host.session.code, workspace: workspace)
        let result = try await session.ask(request, loopback: true)
        XCTAssertEqual(result.answer, "Count each line once.")
        host.stop()
        XCTAssertFalse(host.running)
    }

    func testNoSecondTurnWhileOneIsActiveAndStopCancels() async throws {
        let arrived = expectation(description: "Only the first question arrived")
        let released = expectation(description: "Mac stopped replying")
        let host = try NearbyHost(workspace: workspace, loopback: true) { _ in
            arrived.fulfill()
            do { try await Task.sleep(for: .seconds(15)) }
            catch { released.fulfill(); throw error }
            throw NearbyFailure.reply
        }
        defer { host.stop() }
        let first = Task { try await host.session.ask(request, loopback: true) }
        await fulfillment(of: [arrived], timeout: 6)
        do {
            _ = try await host.session.ask(request, loopback: true)
            XCTFail("Overlapping request ran")
        } catch NearbyFailure.busy {}
        host.stop()
        await fulfillment(of: [released], timeout: 5)
        do { _ = try await first.value; XCTFail("Stopped request returned") }
        catch NearbyFailure.disconnected {}
    }

    func testDisconnectCancelsWork() async throws {
        let sent = expectation(description: "Question arrived")
        let stopped = expectation(description: "Reply cancelled")
        let host = try NearbyHost(workspace: workspace, loopback: true) { _ in
            sent.fulfill()
            do { try await Task.sleep(for: .seconds(15)) }
            catch { stopped.fulfill(); throw error }
            throw NearbyFailure.disconnected
        }
        defer { host.stop() }
        let client = Task { try await host.session.ask(request, loopback: true) }
        await fulfillment(of: [sent], timeout: 6)
        client.cancel()
        do { _ = try await client.value; XCTFail("Cancelled request returned") } catch {}
        await fulfillment(of: [stopped], timeout: 5)
    }
}
