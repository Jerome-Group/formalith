import XCTest
@testable import Formalith

final class ArithmeticReviewTests: XCTestCase {
    private let derivation = #"""
    By symmetry the integral reduces to
    \[
    \begin{aligned}
    I &=\int_{-1}^1(9-3x^2)\,dx\\
      &=18-\frac{6}{3}
      =\boxed{\frac{24}{3}}.
    \end{aligned}
    \]
    We get the same value by pairing slices. [[R1]]
    """#

    func testReviewSurvivesSavingAndRecallWithoutRewritingAnAnswerOrItsLinks() throws {
        var turn = Turn(mode: .teach, question: "Evaluate the integral.", answer: derivation, status: .finished)
        let book = Reference(record: UUID(), revision: "one", page: 4)
        turn.inlineLinks = [InlineLink(text: "[[R1]]", label: "Page 4", targets: [book])]
        let flags = ArithmeticReview.find(in: turn.answer)
        XCTAssertEqual(flags.count, 1)
        XCTAssertEqual(flags.first?.expected, "16")
        XCTAssertEqual(flags.first?.reported, "8")
        XCTAssertTrue(turn.reviewedAnswer.hasPrefix("> **Arithmetic check"))
        XCTAssertTrue(turn.reviewedAnswer.hasSuffix(derivation))
        XCTAssertTrue(turn.discussionExcerpt.contains("Arithmetic check"))
        let draft = turn.answerBlock(in: nil)
        XCTAssertEqual(draft.text, turn.answer)
        XCTAssertEqual(draft.reviewedText, turn.reviewedAnswer)
        XCTAssertEqual(Block(text: turn.answer).reviewedText, turn.answer)
        XCTAssertTrue(turn.nextQuestions?.valid == true)
        XCTAssertTrue(turn.nextQuestions?.draft.contains("setup") == true)
        XCTAssertEqual(ArithmeticReview.annotated(turn.reviewedAnswer), turn.reviewedAnswer)
        var hint = turn
        hint.mode = .hint
        XCTAssertFalse(try XCTUnwrap(hint.nextQuestions).draft.contains("Rework"))
        XCTAssertEqual(draft.inlineLinks, turn.inlineLinks)
        let record = Record(title: "Integrals", content: .conversation(Dialogue(turns: [turn])))
        let saved = Saved(record: record, revision: "two", date: Date(), author: "Tutor")
        let manifest = ContextManifest(workspace: UUID(), goal: nil)
        var index = CitationIndex()
        XCTAssertTrue(manifest.discussion(saved, index: &index).contains("Arithmetic check"))
        XCTAssertEqual(turn.answer, derivation)
        XCTAssertTrue(PlanPrompt(question: "Check that.", mode: .teach, history: [turn]).recent.last?.answer.contains("Arithmetic check") == true)
    }

    func testOnlyALaterFinishedCitationOfThisFlaggedAnswerOffersAReturnTrip() throws {
        var earlier = Turn(mode: .teach, question: "Compute the integral.", answer: derivation, status: .finished)
        var record = Record(title: "Calculus", content: .conversation(Dialogue()))
        let id = record.id
        earlier.chatID = id
        let old = Reference(record: id, revision: "before", block: earlier.id)
        var other = old
        other.record = UUID()
        var later = Turn(mode: .discuss, question: "Review the solution.", answer: "We should get 16. [[H1]]", status: .finished)
        later.chatID = id
        func links(_ targets: [Reference]) -> [UUID: [InlineLink]] {
            later.inlineLinks = [InlineLink(text: "[[H1]]", label: "Earlier", targets: targets)]
            record.content = .conversation(Dialogue(turns: [earlier, later]))
            return Saved(record: record, revision: "current", date: Date(), author: "Tutor").arithmeticDiscussions
        }
        let match = links([old])
        let forward = try XCTUnwrap(match[earlier.id]?.first)
        XCTAssertEqual(forward.resolved?.block, later.id)
        XCTAssertEqual(forward.resolved?.revision, "current")
        XCTAssertEqual(forward.label, "Later discussion · Reply 2")
        XCTAssertEqual(match[later.id]?.first?.resolved?.block, earlier.id)
        XCTAssertTrue(links([old, other]).isEmpty)
        XCTAssertTrue(links([other]).isEmpty)
        XCTAssertTrue(links([]).isEmpty)
        later.status = .stale
        XCTAssertTrue(links([old]).isEmpty)
        later.status = .finished
        later.chatID = UUID()
        XCTAssertTrue(links([old]).isEmpty)
        later.chatID = nil
        XCTAssertEqual(links([old])[earlier.id]?.count, 1)
        earlier.answer = "The value is $18-6/3=16$."
        XCTAssertTrue(links([old]).isEmpty)
    }

    func testRationalEqualityWorksAcrossDelimitersAlignmentsAndSigns() {
        for math in [#"$42-7/3-7/5=33/15$"#,
                     #"$$ V=42-\dfrac{7}{3}-\tfrac75=\boxed{\frac{33}{15}}. $$"#,
                     #"\(42-\frac7{3}-\frac{7}5 = \frac{33}{15}\)"#,
                     #"\[V&=42-\frac73-\frac75\\&=\boxed{33/15}\]"#] {
            let result = ArithmeticReview.find(in: math)
            XCTAssertEqual(result.first?.expected, #"\frac{574}{15}"#, math)
            XCTAssertEqual(result.first?.reported, #"\frac{11}{5}"#, math)
        }
        XCTAssertEqual(ArithmeticReview.find(in: #"$-4+2\times(1-2)=-2$"#).first?.expected, "-6")
        XCTAssertTrue(ArithmeticReview.find(in: #"$-\frac12+\frac13=-1/6$"#).isEmpty)
        XCTAssertTrue(ArithmeticReview.find(in: #"$$\begin{aligned}3&=3\\2+2&=4\end{aligned}$$"#).isEmpty)
        XCTAssertEqual(ArithmeticReview.find(in: #"$1+2=4$ and $1+2=4$"#).count, 1)
    }

    func testUnsupportedOrQuotedExpressionsDoNotBecomeClaims() {
        for input in ["\u{60}$1+2=5$\u{60}", "\u{60}\u{60}\u{60}tex\n$1+2=4$\n\u{60}\u{60}\u{60}",
                      "~~~tex\n$1+1=3$\n~~~", "1+1=3", "$1+2=3.2$", "$2+2=8x$", "$12-5=1/0$", "$2=3$", "$2 0+3=5$",
                      #"$$1+2=0\pmod{3}$$"#, #"$\frac{1+2=5}3$"#, "$4+3=1$ modulo 6",
                      #"$1+2\approx4$"#, "$123456789123456789+1=2$", #"$1+2 = 4\text{ kg}$"#,
                      "$" + String(repeating: "(", count: 400) + "1+2" + String(repeating: ")", count: 400) + "=0$"] {
            XCTAssertTrue(ArithmeticReview.find(in: input).isEmpty, String(input.prefix(50)))
        }
    }
}
