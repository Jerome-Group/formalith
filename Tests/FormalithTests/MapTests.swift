import Foundation
import XCTest
@testable import Formalith

final class MapTests: XCTestCase {
    private var state = LibraryState()

    private func add(_ name: String, _ content: Content, goals: [UUID] = [], subjects: [UUID] = []) -> Saved {
        let item = Saved(record: Record(title: name, content: content, goals: goals, subjects: subjects),
                         revision: UUID().uuidString, date: Date(), author: "You")
        state.current[item.id] = item
        return item
    }

    func testOverviewDrillsDownWithoutLosingUnfiledWorkOrScope() throws {
        let broad = add("Algebra", .subject(Subject()))
        let area = add("Representations", .subject(Subject(parent: broad.id)))
        let goal = add("Count flags", .goal(Goal()), subjects: [area.id])
        let note = add("Local notation", .note(Note()), goals: [goal.id], subjects: [area.id])
        let loose = add("Unfiled", .exercise(Exercise()))
        let top = MapGraph(state: state, root: nil)
        XCTAssertEqual(Set(top.nodes.map(\.item.id)), [broad.id, loose.id])
        XCTAssertEqual(MapGraph(state: state, root: nil, query: "notation").nodes.map(\.item.id), [note.id])
        XCTAssertEqual(MapGraph(state: state, root: broad.id).nodes.map(\.item.id), [area.id])
        XCTAssertTrue(MapGraph(state: state, root: area.id).nodes.contains { $0.item.id == goal.id })
        let before = MapGraph(state: state, root: goal.id)
        let key = try XCTUnwrap(before.nodes.first { $0.item.id == note.id }?.id)
        state.current[note.id]?.record.importance[goal.id.uuidString] = 5
        state.current[note.id]?.revision = "revised"
        let changed = try XCTUnwrap(MapGraph(state: state, root: goal.id).nodes.first { $0.id == key })
        XCTAssertEqual(changed.emphasis, 5)
        XCTAssertTrue(ContextAttention(question: "", reading: nil).match(changed.item, in: goal.id).reasons.contains("Importance 5/5"))
        XCTAssertEqual(MapGraph(state: state, root: note.id).ancestors.map(\.id), [broad.id, area.id, goal.id])
    }

    func testAReplyLeadsToTheWorkAcceptedByTheReader() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = try Library(dir, create: true)
        var turn = Turn(mode: .teach, question: "Give me a problem", answer: "Awaiting review.")
        let candidate = Record(title: "Count the lines", content: .exercise(Exercise(prompt: "How many?")))
        let proposal = try library.submit(candidate, target: nil, explanation: "Practice", role: "draft",
                                          turn: turn.id, review: true)
        turn.changes = [Turn.Change(proposal, reason: "Practice")]
        let chat = try library.save(Record(title: "Lesson", content: .conversation(Dialogue(turns: [turn]))))
        func outcomes() throws -> [UUID] {
            MapGraph(state: try library.read(), root: chat.id, anchor: chat.reference(block: turn.id))
                .nodes.map(\.item.id).filter { $0 != chat.id }
        }
        XCTAssertEqual(try outcomes(), [])
        let exercise = try XCTUnwrap(library.review(proposal, accept: true))
        XCTAssertEqual(try outcomes(), [exercise.id])
        XCTAssertEqual(try library.get(chat.id).revision, chat.revision)

        let change = try XCTUnwrap(turn.changes?.first)
        var legacy = try library.read()
        let decision = try XCTUnwrap(legacy.current[proposal.id])
        var review = try XCTUnwrap(decision.record.content.proposal)
        XCTAssertEqual(review.applied, exercise.ref)
        review.applied = nil
        let original = try Codec.decode(Proposal.self, Codec.encode(review))
        legacy.current[proposal.id]?.record.content = .proposal(original)
        XCTAssertEqual(change.destination(in: legacy).ref, exercise.ref)
        var edited = exercise.record
        edited.title = "A different problem"
        let later = try library.save(edited, base: exercise.revision)
        legacy.current[exercise.id] = later
        XCTAssertEqual(change.destination(in: legacy).ref, decision.ref)
        XCTAssertEqual(try change.destination(in: library.read()).ref, exercise.ref)
        review.applied = chat.ref
        legacy.current[proposal.id]?.record.content = .proposal(review)
        XCTAssertEqual(change.destination(in: legacy).ref, decision.ref)

        let other = try library.submit(Record(title: "Alternative", content: .note(Note())), target: nil,
                                       explanation: "Not requested", role: "draft", turn: turn.id, review: true)
        let second = Turn.Change(other, reason: "Alternative")
        XCTAssertEqual(try second.destination(in: library.read()).action, "Review")
        try library.review(other, accept: false)
        let declined = try second.destination(in: library.read())
        XCTAssertEqual(declined.action, "Declined")
        XCTAssertEqual(declined.ref, try library.get(other.id).ref)
    }

    func testPinCoordinatesSurviveRelaunchAndLeaveOtherLabelsReadable() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let storage = MapPins(key: "first", defaults: defaults)
        let old = MapLayout(size: CGSize(width: 817, height: 500), center: "home", nodes: (0..<10).map(String.init), pins: [:])
        let right = try XCTUnwrap(old.next(from: "home", dx: 1, dy: 0))
        let fixed = try XCTUnwrap(old.points[right])
        storage.save([right: fixed])
        let reused = MapPins(key: "first", defaults: defaults).read()
        XCTAssertEqual(reused[right], fixed)
        XCTAssertTrue(MapPins(key: "other", defaults: defaults).read().isEmpty)
        for size in [CGSize(width: 817, height: 466), CGSize(width: 1030, height: 812), CGSize(width: 1420, height: 1180)] {
            let plan = MapLayout(size: size, center: "home", nodes: (0..<MapLayout.pageSize(size)).map(String.init), pins: reused)
            XCTAssertEqual(plan.points[right], fixed)
            XCTAssertGreaterThanOrEqual(plan.fit, 0.94)
            for (key, point) in plan.points {
                for (other, match) in plan.points where other != key {
                    XCTAssertTrue(abs(point.x - match.x) >= MapLayout.node.width || abs(point.y - match.y) >= MapLayout.node.height)
                }
            }
        }
        storage.save([:])
        XCTAssertNil(defaults.data(forKey: storage.key))
    }

    func testOneNeighbourRetainsExactEvidenceAndDistinctLinkMeanings() throws {
        let original = Block(role: .definition, text: "A line")
        let note = add("Definition", .note(Note(blocks: [original])))
        let target = note.reference(block: original.id)
        let step = Block(role: .proof, text: "Orbit count", citations: [target], premises: [Premise(reference: target, reason: "Action")])
        let proof = add("Proof", .note(Note(blocks: [step], sources: [target])))
        let claim = proof.reference(block: step.id)
        let related = add("Compare", .relation(Relation(from: claim, to: target, tentative: true, reason: "Similar notation")))
        let endpoints = MapGraph(state: state, root: related.id).nodes.flatMap(\.connections)
        XCTAssertEqual(Set(endpoints.map(\.end)), [target, claim])
        XCTAssertTrue(endpoints.allSatisfy { $0.tentative && $0.link == related.id })
        XCTAssertTrue(MapGraph(state: state, root: related.id, tentative: false).nodes.isEmpty)
        let exploration = add("Why?", .conversation(Dialogue(origin: claim)))
        let annotation = add("Comment", .annotation(Annotation(passage: claim)))
        let graph = MapGraph(state: state, root: proof.id)
        XCTAssertTrue(graph.displayed(.inside).allSatisfy(\.isPart))
        XCTAssertEqual(graph.displayed(.together).count, graph.nodes.count)
        XCTAssertTrue(graph.displayed(.together)[1].isPart)
        let branch = try XCTUnwrap(graph.nodes.first { $0.item.id == exploration.id })
        XCTAssertEqual(branch.connections.first?.end, claim)
        XCTAssertTrue(graph.nodes.contains { $0.item.id == annotation.id })
        XCTAssertEqual(graph.nodes.filter { $0.item.id == note.id }.count, 1)
        XCTAssertTrue(graph.nodes.contains { $0.ref == claim })
        let nearby = MapGraph(state: state, root: proof.id, anchor: claim)
        let links = try XCTUnwrap(nearby.nodes.first { $0.item.id == note.id }?.connections)
        XCTAssertTrue(links.contains { $0.category == .premise && $0.end == target && !$0.tentative })
        XCTAssertTrue(links.contains { $0.tentative && $0.link == related.id && $0.detail == "Similar notation" })
        let filtered = MapGraph(state: state, root: proof.id, anchor: claim, tentative: false)
        XCTAssertFalse(filtered.nodes.flatMap(\.connections).contains(where: \.tentative))
        XCTAssertTrue(filtered.nodes.flatMap(\.connections).contains { $0.category == .premise })
        state.current[note.id]?.revision = "new edition"
        let newer = MapGraph(state: state, root: proof.id)
        XCTAssertTrue(newer.nodes.flatMap(\.connections).contains { $0.end == target && $0.warning })
        XCTAssertEqual(newer.nodes.map(\.id), MapGraph(state: state, root: proof.id).nodes.map(\.id))
    }

    func testSourceUnitAndTurnKeepOnlyMatchingPassagesAndNeverInferMissingCitations() throws {
        let one = SourceUnit(title: "First", first: 1, last: 2)
        let two = SourceUnit(title: "Second", first: 2, last: 3)
        var source = Source()
        source.pages = 3
        source.units = [one, two]
        let book = add("Chapter", .source(source))
        let ref = book.reference(page: 2, unit: two.id)
        let link = InlineLink(text: "Chapter", label: "Read", targets: [ref])
        let ambiguous = InlineLink(text: "Maybe", label: "Read", targets: [ref, book.reference(page: 2, unit: one.id)])
        let turn = Turn(mode: .teach, question: "Which part?", answer: "Chapter", status: .finished, inlineLinks: [link, ambiguous])
        let chat = add("Lecture", .conversation(Dialogue(turns: [turn])))
        let unit = MapGraph(state: state, root: book.id, anchor: ref)
        let citation = try XCTUnwrap(unit.nodes.first { $0.item.id == chat.id }?.connections.first)
        XCTAssertEqual(citation.start, chat.reference(block: turn.id))
        XCTAssertEqual(citation.end, ref)
        let earlier = MapGraph(state: state, root: book.id, anchor: book.reference(page: 1, unit: one.id))
        XCTAssertFalse(earlier.nodes.contains { $0.item.id == chat.id })
        let discussion = MapGraph(state: state, root: chat.id)
        XCTAssertTrue(discussion.nodes.contains { $0.ref.block == turn.id })
    }
}
