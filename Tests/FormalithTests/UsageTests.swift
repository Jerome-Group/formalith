import Foundation
import XCTest
import Providers
@testable import Formalith

final class UsageTests: XCTestCase {
    func testSyncedAndLocalHelpersCountOnceIncludingFailures() throws {
        var state = LibraryState()
        let chat = UUID()
        let primary = UsageEntry(id: UUID(), purpose: .answer, route: .subscription, chat: chat, profile: "Deep",
                                 samples: [TokenUsage(model: "gpt-6.3-astra", input: 100, output: 10)], status: "finished")
        var helper = UsageEntry(id: UUID(), purpose: .prediction, route: .subscription, chat: chat, assisting: primary.id,
                                samples: [TokenUsage(model: "gpt-6-luna", input: 40, output: 10)], status: "failed")
        var turn = Turn(id: primary.id, mode: .teach, question: "Help", status: .finished, usage: primary)
        turn.suggestionUsage = helper
        state.current[chat] = Saved(record: Record(id: chat, title: "Lesson", content: .conversation(Dialogue(turns: [turn]))),
                                    revision: "saved", date: .now, author: "Reader")
        for local in [[], [helper], [primary, helper, helper]] {
            let report = UsageReport(state: state, local: local)
            XCTAssertEqual(report.workspace.total, 160)
            XCTAssertEqual(report.subscription.total, 160)
            XCTAssertEqual(report.workspace.requests, 2)
            XCTAssertEqual(report.workspace.suggestions, 1)
            XCTAssertEqual(report.workspace.incomplete, 1)
            XCTAssertEqual(report.api.requests, 0)
            XCTAssertEqual(report.group(chat)?.totals.total, turn.responseTotals.total)
            XCTAssertEqual(try XCTUnwrap(report.workspace.equivalentUSD), 0.001209, accuracy: 1e-10)
        }
        helper.assisting = UUID()
        turn.suggestionUsage = helper
        XCTAssertEqual(turn.responseTotals.total, 110)
        helper.assisting = primary.id
        helper.id = primary.id
        turn.suggestionUsage = helper
        XCTAssertEqual(turn.responseTotals.total, 110)
    }

    func testRecentChoosesTheSmallestActiveWindowAndIgnoresFutureDates() throws {
        let today = Date(timeIntervalSince1970: 1_780_000_000)
        let calendar = Calendar(identifier: .gregorian)
        func entry(_ age: Int) -> UsageEntry {
            UsageEntry(id: UUID(), date: calendar.date(byAdding: .day, value: -age, to: today)!,
                       purpose: .answer, route: .subscription, status: "finished")
        }
        for (days, expected) in [(6, UsageWindow.Period.week), (7, .month), (29, .month), (30, .all)] {
            let window = UsageWindow.recent([entry(days), entry(-1)], now: today, calendar: calendar)
            XCTAssertEqual(window.period, expected)
            XCTAssertEqual(window.totals.requests, 1)
        }
    }

    func testDashboardGroupsByAccountAndActivityWithoutDuplicatingMixedModels() throws {
        let first = UsageEntry(id: UUID(), purpose: .answer, route: .subscription,
                               samples: [TokenUsage(model: "gpt-6.2-sol", input: 90, output: 10),
                                         TokenUsage(model: "gpt-6-luna", input: 190, output: 10)], status: "finished")
        let draft = UsageEntry(id: UUID(), purpose: .prediction, route: .api,
                               samples: [TokenUsage(model: "gpt-6-luna", total: 30)], status: "finished")
        let unknown = UsageEntry(id: UUID(), purpose: .retry, route: .subscription,
                                 samples: [TokenUsage(model: "unknown", total: 10)], status: "failed")
        let window = UsageWindow([first, draft, unknown], period: .month)
        XCTAssertEqual(window.totals.total, 340)
        XCTAssertEqual(window.activities.map(\.id), ["Answers", "Suggestions", "Retries"])
        XCTAssertEqual(window.accounts.map(\.totals.total), [310, 30])
        XCTAssertEqual(window.activities.map(\.totals.requests), [1, 1, 1])
        XCTAssertEqual(window.rows(by: .model).first?.id, "gpt-6-luna")
        XCTAssertEqual(window.rows(by: .model, metric: .cost).first?.id, "gpt-6.2-sol")
        XCTAssertNil(UsageWindow.Metric.cost.amount(UsageTotals(unknown)))
        let api = UsageWindow([first, draft, unknown], period: .week, route: .api)
        XCTAssertEqual(api.accounts.count, 1)
        XCTAssertEqual(api.totals.total, 30)
    }

    func testReadsWritesAndReasoningAreNotExtraTokens() throws {
        let sample = TokenUsage(model: "gpt-6.2-sol", input: 100, cached: 30, writes: 20, output: 40, reasoning: 15)
        let rates = try XCTUnwrap(StandardRates(sample.model))
        XCTAssertEqual(sample.count, 140)
        XCTAssertEqual(try XCTUnwrap(rates.usd(sample)), 553.0 / 1_000_000, accuracy: 1e-10)
        var longer = sample
        longer.input = 272_001
        XCTAssertEqual(try XCTUnwrap(rates.usd(longer)), (271951 * 4.0 + 6 + 100 + 600) / 1_000_000, accuracy: 1e-10)
        XCTAssertNil(StandardRates("gpt-6.2-sol-unpriced"))
    }

    func testSharedWorkIsCountedOncePerAncestorAndWorkspace() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = try Library(dir.appendingPathComponent("study"), create: true)
        let subject = try library.save(Record(title: "Analysis", content: .subject(Subject())))
        let topic = try library.save(Record(title: "Integration", content: .subject(Subject(parent: subject.id))))
        let a = try library.save(Record(title: "Integrals", content: .goal(Goal()), subjects: [topic.id]))
        let b = try library.save(Record(title: "Examples", content: .goal(Goal()), subjects: [topic.id]))
        let chat = UUID()
        let sample = TokenUsage(model: "gpt-6.2-sol", input: 100, cached: 30, writes: 20, output: 40, reasoning: 15)
        let session = UsageEntry(id: UUID(), purpose: .answer, route: .subscription, chat: chat, goal: a.id,
                                 samples: [sample, sample], status: "finished", seconds: 13, waiting: 7, tools: 1)
        let retry = UsageEntry(id: UUID(), purpose: .retry, route: .subscription, chat: chat, goal: b.id,
                               retryOf: session.id, samples: [sample], status: "finished")
        let turns = [session, retry].map { Turn(id: $0.id, mode: .teach, question: "Example", status: .finished,
                                                reportedTokens: $0.samples.reportedTotal, usage: $0) }
        _ = try library.save(Record(id: chat, title: "Worked examples", content: .conversation(Dialogue(turns: turns)), goals: [a.id, b.id]))
        let prediction = UsageEntry(id: UUID(), purpose: .prediction, route: .api, chat: chat, goal: a.id,
                                    samples: [TokenUsage(model: "unpriced", total: 22)], status: "cancelled")
        let journal = UsageJournal(library.id, root: dir)
        try journal.save(prediction)
        try journal.save(prediction)
        try journal.save(retry)
        let report = try UsageReport(state: library.read(), local: journal.read())
        XCTAssertEqual(report.workspace.total, 442)
        XCTAssertEqual(report.subscription.total, 420)
        XCTAssertEqual(report.api.total, 22)
        XCTAssertEqual(report.api.unpriced, 1)
        XCTAssertEqual(report.api.incomplete, 1)
        XCTAssertNil(report.api.equivalentUSD)
        XCTAssertEqual(report.workspace.tools, 1)
        XCTAssertEqual(report.workspace.requests, 3)
        XCTAssertEqual(report.workspace.rounds, 4)
        XCTAssertEqual(report.workspace.suggestions, 1)
        XCTAssertEqual(report.workspace.retries, 1)
        XCTAssertEqual(report.workspace.reasoning, 45)
        XCTAssertEqual(session.active, 6)
        for id in [chat, a.id, b.id, subject.id, topic.id] {
            XCTAssertEqual(report.groups.first { $0.id == id }?.totals.total, 442)
        }
    }

    func testProjectPriceIncludesItsCreationAndEditorButCountsOnlyOnce() throws {
        let work = Project(language: .script, root: "test.py", files: ["test.py": .text("print(1)")])
        let created = Saved(record: Record(title: "Enumeration", content: .project(work)), revision: "a", date: .now, author: "Agent")
        let row = TokenUsage(model: "gpt-6.2-sol", input: 8991, cached: 6414, writes: 0, output: 572, reasoning: 27)
        let run = UsageEntry(id: UUID(), purpose: .answer, route: .subscription, samples: [row], status: "finished")
        let turn = Turn(id: run.id, mode: .example, question: "Count lines", status: .finished, usage: run,
                        changes: [.init(created, reason: "Project"), .init(created, reason: "Edit")])
        let chat = Saved(record: Record(title: "Lines", content: .conversation(Dialogue(turns: [turn]))),
                         revision: "b", date: .now, author: "You")
        let insertion = UsageEntry(id: UUID(), purpose: .insertion, route: .api, material: created.id,
                                   samples: [.init(model: "gpt-6-luna", input: 20, output: 2)], status: "finished")
        var state = LibraryState()
        state.current = [chat.id: chat, created.id: created]
        let report = UsageReport(state: state, local: [insertion, run])
        let project = try XCTUnwrap(report.group(created.id))
        XCTAssertEqual(project.totals.total, 9585)
        XCTAssertEqual(report.workspace.total, project.totals.total)
        XCTAssertEqual(report.group(chat.id)?.totals.total, 9563)
        XCTAssertEqual(project.totals.suggestions, 1)
        let value = try XCTUnwrap(turn.recordedUsage.map(UsageTotals.init))
        XCTAssertEqual(try XCTUnwrap(value.equivalentUSD), 0.0115154, accuracy: 1e-10)
        XCTAssertEqual(value.priceLabel, "≈ US$0.01")
        XCTAssertTrue(value.tokenLabel.contains("tokens"))
        XCTAssertTrue(value.splitLabel.contains("in"))
        XCTAssertTrue(value.splitLabel.contains("out"))
        XCTAssertEqual(UsageTotals(insertion).priceLabel, "< US$0.01 · assumed split")
        XCTAssertEqual(report.totals(for: project, route: .api).total, 22)
        XCTAssertEqual(report.totals(for: project, route: .subscription).total, 9563)
    }

    func testPricesRoundOnlyAfterAddingTheUnroundedRequests() throws {
        var totals = UsageTotals()
        for _ in 0..<30 {
            totals.add(UsageEntry(id: UUID(), purpose: .insertion, route: .subscription,
                                  samples: [.init(model: "gpt-6.2-sol", input: 250, cached: 0, writes: 0, output: 10)], status: "finished"))
        }
        XCTAssertEqual(try XCTUnwrap(totals.equivalentUSD), 0.018, accuracy: 1e-10)
        XCTAssertEqual(totals.priceLabel, "≈ US$0.02")
        totals.equivalentUSD = 0
        XCTAssertEqual(totals.priceLabel, "≈ US$0.00")
        totals.equivalentUSD = 0.0099
        XCTAssertEqual(totals.priceLabel, "< US$0.01")
        totals.equivalentUSD = 1.2
        XCTAssertEqual(totals.priceLabel, "≈ US$1.20")
        totals.equivalentUSD = 1234.567
        XCTAssertEqual(totals.priceLabel, "≈ US$1,234.57")
    }

    func testLegacyTotalsAndPartialEstimatesDoNotInventReportedSplits() throws {
        let old = Turn(mode: .teach, question: "Why?", status: .finished, provider: "Codex · gpt-6.2-sol · low", reportedTokens: 160)
        let totals = UsageTotals(try XCTUnwrap(old.recordedUsage))
        XCTAssertTrue(totals.splitLabel.contains("unavailable"))
        XCTAssertTrue(totals.priceLabel.contains("assumed"))
        var unknown = old
        unknown.provider = "API · custom"
        let missing = UsageTotals(try XCTUnwrap(unknown.recordedUsage))
        XCTAssertTrue(missing.priceLabel.contains("unavailable"))
        var mixed = totals
        mixed.add(try XCTUnwrap(unknown.recordedUsage))
        XCTAssertTrue(mixed.priceLabel.contains("partial"))
        let draft = Turn(mode: .discuss, question: "Save for later", status: .finished)
        XCTAssertNil(draft.recordedUsage)
    }

    func testPartialCounterAndUnsupportedModelRemainVisible() throws {
        let entry = UsageEntry(id: UUID(), purpose: .answer, route: .subscription,
                               samples: [TokenUsage(model: "gpt-6.3-astra", total: 123), TokenUsage(model: "unknown")],
                               status: "failed")
        var totals = UsageTotals()
        totals.add(entry)
        XCTAssertEqual(totals.estimatedSplits, 1)
        XCTAssertEqual(totals.unpriced, 1)
        XCTAssertEqual(totals.total, 123)
        XCTAssertNil(totals.input)
        XCTAssertEqual(try XCTUnwrap(totals.equivalentUSD), 984 / 1_000_000, accuracy: 1e-10)
    }
}
