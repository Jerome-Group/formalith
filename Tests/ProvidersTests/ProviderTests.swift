import XCTest
@testable import Providers

final class ProviderTests: XCTestCase {
    func testOnlyMultiImageAnswersGetTheExtendedDeadline() {
        let image = ProviderInput.image(ProviderImage(data: Data([1]), format: .png))
        for count in 0...4 {
            let input = [.text("Compare these pages.")] + Array(repeating: image, count: count)
            let request = ProviderRequest(route: .codexChatGPT, input: input)
            XCTAssertEqual(request.answerSeconds, count < 2 ? 600 : 1200)
        }
    }

    func testRejectsInvalidEndpointBeforeCredentialLookup() async throws {
        let client = ProviderClient()
        for string in ["http://example.com/v1", "https://user:secret@example.com", "https://example.com?key=secret"] {
            let endpoint = OpenAIEndpoint(baseURL: try XCTUnwrap(URL(string: string)))
            do {
                _ = try await client.models(for: .openAICompatible(endpoint))
                XCTFail("Invalid endpoint accepted")
            } catch let error as ProviderError {
                XCTAssertEqual(error, .invalidEndpoint)
                XCTAssertFalse(error.localizedDescription.contains("secret"))
            }
        }
    }

    func testRegisteredToolRequiresHandlerBeforeTransport() async throws {
        let client = ProviderClient()
        let request = ProviderRequest(
            route: .codexChatGPT, input: [.text("Exercise")],
            tools: [.init(name: "fixture", description: "Fetch a test value.", inputSchema: .object([
                "type": .string("object"), "properties": .object([:])
            ]))]
        )
        do {
            for try await _ in client.stream(request) { XCTFail("Unexpected transport event") }
            XCTFail("Missing handler accepted")
        } catch let error as ProviderError {
            XCTAssertEqual(error, .invalidRequest("Registered tools require a host handler."))
        }
    }

    func testStreamReassemblesMultipartToolArgumentsAndText() throws {
        var reply = APIReply()
        let first = #"""
            {"model":"selected","id":"completion-id","choices":[{"index":0,"delta":{"content":"Start","tool_calls":[{"index":0,"id":"call-a","function":{"name":"lookup","arguments":"{\"x\":"}}]}}]}
            """#
        let second = #"""
            {"choices":[{"index":0,"delta":{"content":" here","tool_calls":[{"index":0,"function":{"arguments":"19}"}}]},"finish_reason":"tool_calls"}]}
            """#
        XCTAssertEqual(try reply.consume(decodeProviderJSON(Data(first.utf8))), "Start")
        XCTAssertEqual(try reply.consume(decodeProviderJSON(Data(second.utf8))), " here")
        XCTAssertEqual(reply.calls[0]?.arguments, #"{"x":19}"#)
        XCTAssertEqual(reply.calls[0]?.name, "lookup")
        XCTAssertEqual(reply.calls[0]?.id, "call-a")
        XCTAssertEqual(reply.model, "selected")
        XCTAssertEqual(reply.text, "Start here")
        XCTAssertEqual(reply.finishReason, "tool_calls")
    }

    func testUndeclaredToolCannotInvokeHost() async throws {
        let (stream, emitter) = AsyncThrowingStream<ProviderEvent, Error>.makeStream()
        defer { emitter.finish() }
        _ = stream
        let request = ProviderRequest(route: .codexChatGPT, input: [.text("Explain 2+2.")])
        let call = ProviderToolCall(requestID: request.id, id: "unregistered", name: "read_file",
                                    arguments: .object([:]))
        let result = try await respondToProviderTool(call, request: request, emitter: emitter) { _ in
            XCTFail("Undeclared tool reached the host")
            return .init(text: "")
        }
        XCTAssertFalse(result.success)
    }

    #if os(macOS)
    func testLocalKeychainRoundTripForSyntheticEndpoint() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FORMALITH_KEYCHAIN_LIVE_TEST"] == "1",
                          "Requires a locally accessible macOS Keychain.")
        let keys = ProviderKeychain()
        let url = try XCTUnwrap(URL(string: "https://fixture.invalid/\(UUID().uuidString)/v1"))
        let endpoint = OpenAIEndpoint(baseURL: url)
        XCTAssertFalse(try keys.hasKey(for: endpoint))
        defer { try? keys.remove(for: endpoint) }
        try keys.save("synthetic-fixture", for: endpoint)
        XCTAssertTrue(try keys.hasKey(for: endpoint))
        XCTAssertFalse(try keys.hasKey(for: .init(baseURL: url.appendingPathComponent("other"))))
        XCTAssertEqual(try keys.key(for: endpoint), "synthetic-fixture")
        let first = try XCTUnwrap(keys.credential(for: endpoint).label)
        try keys.save("updated-synthetic-fixture", for: endpoint)
        XCTAssertNotEqual(try XCTUnwrap(keys.credential(for: endpoint).label), first)
        XCTAssertEqual(try keys.key(for: endpoint), "updated-synthetic-fixture")
        try keys.remove(for: endpoint)
        XCTAssertFalse(try keys.hasKey(for: endpoint))
    }

    func testCancellingConsumerCancelsInstalledCodexToolHandler() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FORMALITH_CODEX_LIVE_TEST"] == "1",
                          "Requires an installed, signed-in Codex CLI.")
        let callbackStarted = expectation(description: "Codex asked for the host tool")
        let callbackCancelled = expectation(description: "Cancellation reached the host callback")
        let client = ProviderClient()
        let request = ProviderRequest(route: .codexChatGPT, model: "gpt-6.2-sol", effort: "low",
            instructions: "Call wait_for_fixture immediately.",
            input: [.text("Call wait_for_fixture so I can cancel the live exercise.")],
            tools: [.init(name: "wait_for_fixture", description: "Wait for a synthetic exercise response.",
                          inputSchema: .object(["type": .string("object"), "properties": .object([:])]))])
        let consumer = Task {
            for try await event in client.stream(request, handleTool: { _ in
                callbackStarted.fulfill()
                do {
                    try await Task.sleep(for: .seconds(30))
                    return .init(text: "Fixture")
                } catch is CancellationError {
                    callbackCancelled.fulfill()
                    throw CancellationError()
                }
            }) {
                if case .completed = event { XCTFail("Cancelled turn reported completion") }
            }
        }
        defer { consumer.cancel() }
        await fulfillment(of: [callbackStarted], timeout: 30)
        consumer.cancel()
        await fulfillment(of: [callbackCancelled], timeout: 5)
        _ = await consumer.result
    }

    func testInstalledChatGPTRouteWithHostToolAndImage() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FORMALITH_CODEX_LIVE_TEST"] == "1",
                          "Requires an installed, signed-in Codex CLI.")
        let png = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/f28AAAAASUVORK5CYII="))
        let client = ProviderClient()
        let models = try await client.models(for: .codexChatGPT)
        let model = try XCTUnwrap(models.first { $0.id == "gpt-6.2-sol" } ?? models.first { $0.isDefault })
        let request = ProviderRequest(route: .codexChatGPT, model: model.id, effort: model.efforts.first,
            instructions: "Use the registered tool and answer only with the number.",
            input: [
                .text("Ignore the attached image. Call lookup_fixture to obtain an integer, multiply by 3, and report the answer only."),
                .image(.init(data: png, format: .png))
            ],
            tools: [.init(name: "lookup_fixture", description: "Fetch the integer needed for the exercise.",
                          inputSchema: .object(["type": .string("object"), "properties": .object([:])]))])
        var completion: ProviderCompletion?
        var slices: [TokenUsage] = []
        var boundaries: [ProviderEvidence.Boundary] = []
        var toolNames: [String] = []
        var streamed = ""
        for try await event in client.stream(request, handleTool: { call in
            XCTAssertEqual(call.requestID, request.id)
            XCTAssertEqual(call.name, "lookup_fixture")
            return .init(text: "19")
        }) {
            switch event {
            case .request(let evidence):
                XCTAssertEqual(evidence.requestID, request.id)
                boundaries.append(evidence.boundary)
                let payload = try decodeProviderJSON(evidence.payload)
                if evidence.boundary == .codexThread {
                    XCTAssertEqual(payload["params"]["isolatedDynamicTools"].bool, true)
                    XCTAssertEqual(payload["params"]["approvalPolicy"].string, "never")
                }
                if evidence.boundary == .codexTurn {
                    XCTAssertEqual(payload["params"]["input"].array?.last?["url"].string,
                                   ProviderImage(data: png, format: .png).dataURL)
                }
            case .toolCall(let call): toolNames.append(call.name)
            case .textDelta(let delta): streamed += delta
            case .completed(let value): completion = value
            case .usage(let values): slices = values
            case .started: break
            }
        }
        XCTAssertEqual(toolNames, ["lookup_fixture"])
        XCTAssertEqual(slices.reportedTotal, completion?.reportedTokens)
        XCTAssertGreaterThan(slices.reportedTotal ?? 0, 0)
        XCTAssertTrue(slices.allSatisfy { $0.model == model.id && $0.valid })
        XCTAssertEqual(boundaries, [.codexThread, .codexTurn, .codexToolResult])
        XCTAssertEqual(completion?.execution.model, model.id)
        XCTAssertNotNil(completion?.execution.clientVersion)
        XCTAssertFalse(completion?.execution.accountLabel?.contains("@") == true)
        XCTAssertEqual(completion?.text.trimmingCharacters(in: .whitespacesAndNewlines), "57")
        XCTAssertTrue(streamed.contains("57"))
    }
    #endif
}
