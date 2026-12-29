import XCTest
@testable import Providers

final class MeterTests: XCTestCase {
    func testToolRoundSnapshotsUseDeltasOnlyWhenTheyReconcile() {
        func row(_ n: Int64) -> ProviderJSON {
            .object(["inputTokens": .integer(100 * n), "cachedInputTokens": .integer(40 * n),
                     "cacheWriteInputTokens": .integer(10 * n), "outputTokens": .integer(50 * n),
                     "reasoningOutputTokens": .integer(25 * n), "totalTokens": .integer(150 * n)])
        }
        var meter = CodexMeter()
        for n: Int64 in [1, 1, 2, 2] {
            meter.receive(.object(["total": row(n), "last": row(1)]), model: "model")
        }
        XCTAssertEqual(meter.slices.count, 2)
        XCTAssertEqual(meter.slices.reportedTotal, 300)
        XCTAssertEqual(meter.slices.last?.reasoning, 25)
        meter.receive(.object(["total": row(4), "last": row(1)]), model: "model")
        XCTAssertEqual(meter.slices.count, 1)
        XCTAssertTrue(meter.slices[0].combined)
        XCTAssertEqual(meter.slices.reportedTotal, 600)
        meter.receive(.object(["total": row(-1)]), model: "model")
        XCTAssertEqual(meter.slices.reportedTotal, 600)
    }

    func testStreamedAPIUsageAfterFinishAndIndependentToolRequests() throws {
        let json = #"{"choices":[],"usage":{"prompt_tokens":100,"completion_tokens":16,"total_tokens":116,"prompt_tokens_details":{"cached_tokens":20,"cache_write_tokens":4},"completion_tokens_details":{"reasoning_tokens":9}}}"#
        let chunk = try decodeProviderJSON(Data(json.utf8))
        var reply = APIReply()
        XCTAssertNil(try reply.consume(chunk))
        var meter = APIMeter()
        meter.start("main")
        for _ in 0..<2 { meter.receive(chunk["usage"], model: "main") }
        XCTAssertEqual(meter.slices.reportedTotal, 116)
        XCTAssertEqual(meter.slices[0].cached, 20)
        XCTAssertEqual(meter.slices[0].writes, 4)
        meter.start("main")
        XCTAssertNil(meter.slices.reportedTotal)
        meter.receive(chunk["usage"], model: "main")
        XCTAssertEqual(meter.slices.reportedTotal, 232)
        XCTAssertFalse(TokenUsage(model: "unknown", input: 10, cached: 10, writes: 1).valid)
        XCTAssertFalse(TokenUsage(model: "unknown", output: 2, reasoning: 4).valid)
        XCTAssertNil(TokenUsage(model: "unknown", total: Int64.max).count)
    }

    func testMissingAndMultiBucketAccountLimits() {
        XCTAssertTrue(ProviderCatalog(models: []).limits.isEmpty)
        let window: ProviderJSON = .object(["usedPercent": .integer(31), "resetsAt": .integer(1_810_000_000),
                                             "windowDurationMins": .integer(300)])
        let response: ProviderJSON = .object(["rateLimitsByLimitId": .object(["codex": .object(["primary": window])]),
                                               "rateLimits": .object(["primary": window, "secondary": window])])
        let catalog = ProviderCatalog(models: [], limits: response)
        XCTAssertEqual(catalog.limits.count, 1)
        XCTAssertEqual(catalog.limits.first?.remainingPercent, 69)
        XCTAssertEqual(catalog.limits.first?.reset?.timeIntervalSince1970, 1_810_000_000)
    }

    func testOnlyAnInheritedCodexDefaultCanFallBack() throws {
        let server = ProviderModel(id: "server", displayName: "server", efforts: ["low"], defaultEffort: "low", supportsImages: true, isDefault: true)
        let sol = ProviderModel(id: "gpt-6.2-sol", displayName: "Sol", efforts: ["low", "medium"], defaultEffort: "low", supportsImages: true, isDefault: false)
        XCTAssertEqual(try ProviderChoice.codex(in: [server, sol], model: nil, effort: nil).effort, "medium")
        XCTAssertEqual(try ProviderChoice.codex(in: [server], model: nil, effort: nil).model.id, "server")
        XCTAssertThrowsError(try ProviderChoice.codex(in: [server], model: sol.id, effort: nil))
        XCTAssertThrowsError(try ProviderChoice.codex(in: [server, sol], model: sol.id, effort: "ultra"))
    }
}
