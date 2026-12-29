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
