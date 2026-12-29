import Foundation
import XCTest
@testable import Formalith

final class PremiseTests: XCTestCase {
    func testTwoGoalsKeepIndependentReviewsUntilBothBranchesSettle() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(root, create: true)
        let r = try library.save(Record(title: "R", content: .goal(Goal())))
        let s = try library.save(Record(title: "S", content: .goal(Goal())))
        let same = UUID()
        func make(_ text: String, _ goal: Saved, cites: [Reference] = []) throws -> Saved {
            let block = Block(id: same, text: text, citations: cites)
            return try library.save(Record(title: text, content: .note(Note(blocks: [block])), goals: [goal.id]))
        }
        func link(_ owner: Saved, _ source: Saved) throws -> Saved {
            let ref = source.reference(block: same, quote: source.record.text)
            let record = try library.read().bindingPremise(to: owner, block: same, reference: ref, reason: "Apply this conclusion.")
            return try library.save(record, base: owner.revision)
        }
        func edit(_ item: Saved, _ text: String) throws -> Saved {
            var value = item.record
            try value.edit(text: text)
            return try library.save(value, base: item.revision)
        }
        func check(_ review: ReviewStep) throws -> Saved {
            let record = try library.read().assessing(review.id, base: review.base, check: XCTUnwrap(review.check), evidence: "Checked locally.")
            return try library.save(record, base: review.base)
        }
        func reviews(_ item: Saved) throws -> [ReviewStep] { try library.read().reviewSteps.filter { $0.note == item.id } }
        let p = try make("P", r)
        let l = try link(make("L", r), p)
        let m = try link(make("M", s), p)
        let c = try link(link(make("C", s), l), m)
        _ = try make("Background", r, cites: [p.reference(block: same)])
        XCTAssertTrue(try library.read().reviewSteps.isEmpty)
        _ = try edit(p, "P′")
        XCTAssertEqual(try library.read().reviewSteps.count, 4)
        XCTAssertEqual(Set(try reviews(c).flatMap(\.waitingOn).map(\.record)), [l.id, m.id])
        XCTAssertThrowsError(try check(XCTUnwrap(reviews(c).first)))
        _ = try check(XCTUnwrap(reviews(m).first))
        XCTAssertEqual(try reviews(c).flatMap(\.waitingOn).map(\.record), [l.id])
        let first = try XCTUnwrap(reviews(l).first)
        let gap = try library.read().assessing(first.id, base: first.base, check: XCTUnwrap(first.check),
                                                evidence: "Missing normality.", unresolved: true)
        let open = try library.save(gap, base: first.base)
        XCTAssertThrowsError(try check(first))
        let old = try XCTUnwrap(reviews(l).first)
        XCTAssertEqual(old.gap, "Missing normality.")
        XCTAssertEqual(old.premise.current.revision, p.revision)
        _ = try edit(open, "L′")
        XCTAssertNil(try XCTUnwrap(reviews(l).first).gap)
        XCTAssertThrowsError(try check(old))
        let downstream = try XCTUnwrap(reviews(c).first)
        XCTAssertEqual(downstream.changed?.quote, "L′")
        XCTAssertThrowsError(try check(downstream))
        let repaired = try check(XCTUnwrap(reviews(l).first))
        XCTAssertTrue(try XCTUnwrap(reviews(c).first).waitingOn.isEmpty)
        _ = try check(XCTUnwrap(reviews(c).first))
        XCTAssertTrue(try library.read().reviewSteps.isEmpty)
        _ = try edit(repaired, "L′′")
        XCTAssertTrue(try XCTUnwrap(reviews(l).first).reason.contains("step using"))
        XCTAssertTrue(try reviews(m).isEmpty)
    }

    func testCircularPremisesCannotJustifyEachOther() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(root, create: true)
        let a = Block(text: "Claim A"), b = Block(text: "Claim B")
        var item = try library.save(Record(title: "Proof", content: .note(Note(blocks: [a, b]))))
        for (use, source) in [(a, b), (b, a)] {
            let ref = item.reference(block: source.id, quote: source.text)
            let record = try library.read().bindingPremise(to: item, block: use.id, reference: ref, reason: "Uses the other step.")
            item = try library.save(record, base: item.revision)
        }
        let steps = try library.read().reviewSteps
        XCTAssertEqual(steps.count, 2)
        XCTAssertTrue(steps.allSatisfy { !$0.waitingOn.isEmpty })
    }
}
