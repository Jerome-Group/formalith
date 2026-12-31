import Engines
import Foundation
import Providers
import XCTest
@testable import Formalith

final class CalculatorTests: XCTestCase {
    func testLocalReadingsUseExactNumbersAndExplicitVariables() {
        for (question, expected) in [
            ("Factor x⁴ − 1", "factor(x^4 - 1)"),
            ("Please simplify 5x² + 4x", "simplify(5*x^2 + 4*x)"),
            ("Solve 2x^2 - 5x + 2 = 0 for x", "solve(Eq(2*x^2 - 5*x + 2, 0), x)"),
            ("solve t² = 9", "solve(Eq(t^2, 9), t)"),
            ("Derivative of sin(t) with respect to t", "diff(sin(t), t)"),
            ("Differentiate 3xy with respect to x", nil),
            ("Integrate x squared from 0 to 1.", "integrate(x^2, (x, 0, 1))"),
            ("the integral of x cubed from zero to one", "integrate(x^3, (x, 0, 1))"),
            ("Can you solve 2x squared minus 5x plus 2 equals zero for x?", "solve(Eq(2*x^2 - 5*x + 2, 0), x)"),
            ("Factor (x plus one) squared minus four", "factor((x + 1)^2 - 4)"),
            ("Derivative of x squared plus y squared wrt y", "diff(x^2 + y^2, y)"),
            ("Expand (a+b) to the power of 3", "expand((a+b)^3)"),
            ("what is ten divided by two?", "10 / 2"),
            ("four times three", "4 * 3"),
            ("factor unknown.word", nil),
            ("integral of x cubed times y from one to ten", nil),
            ("Integrate sin(x) from 0 to π", "integrate(sin(x), (x, 0, pi))"),
            ("integral of x*y dy from 1 to 2", "integrate(x*y, (y, 1, 2))"),
            ("What is the determinant of [[2,3],[4,5]]?", "det(Matrix([[2,3],[4,5]]))"),
            ("Coefficient of x³ in (1+2x)^6", "coeff((1+2*x)^6, x, 3)"),
            ("coefficient of x cubed in (1 + x)^7", "coeff((1 + x)^7, x, 3)"),
            ("10 choose 2", "binomial(10, 2)"),
            ("20% of 350", "(20/100)*(350)"),
            ("1e-5 + 2E-2", "1e-5 + 2E-2"),
            ("3(2 + 1) ÷ 4", "3*(2 + 1) / 4"),
            ("series(sin(x),x,0,7)", "series(sin(x),x,0,7)"),
            ("solve x + y = 4", nil), ("differentiate x*y", nil),
            ("solve x = 2 and graph it", nil), ("What do I owe?", nil),
            ("How many ways to deal five cards?", nil)
        ] {
            XCTAssertEqual(CalculationInput(text: question).local, expected, question)
        }
        for (_, example) in CalculationInput.arithmeticExamples {
            XCTAssertNotNil(CalculationInput(text: example).local.flatMap(ComputedValue.local), example)
        }
        for (_, example) in CalculationInput.symbolicExamples {
            let formula = CalculationInput(text: example).local
            XCTAssertNotNil(formula, example)
            XCTAssertNil(formula.flatMap(ComputedValue.local), example)
        }
        XCTAssertNil(CalculationInput(text: "1+1", image: Data()).local)
        let ambiguous = CalculationInput(text: "Differentiate x*y")
        XCTAssertEqual(ambiguous.localReading()?.variables, ["x", "y"])
        XCTAssertEqual(ambiguous.localReading(choosing: "y")?.expression, "diff(x*y, y)")
        XCTAssertNil(ambiguous.localReading(choosing: "z")?.expression)
        XCTAssertEqual(CalculationInput(text: "solve x*y = 4").localReading(choosing: "x")?.expression, "solve(Eq(x*y, 4), x)")
    }

    func testDeviceArithmeticTracksReviewEditsAndSavesAnExactReceipt() throws {
        var draft = CalculationDraft()
        for (question, value) in [("one divided by three", "1/3"), ("20% of 350", "70"), ("52 choose 5", "2598960")] {
            draft.input = CalculationInput(text: question)
            XCTAssertEqual(draft.exact?.text, value, question)
        }
        draft.expression = "integrate(x^3, (x, 0, 1))"
        XCTAssertNil(draft.exact)
        XCTAssertNil(ComputedValue.local(try XCTUnwrap(draft.formula)))
        draft.expression = "(1+1) / 3"
        let output = try XCTUnwrap(ComputedValue.local(try XCTUnwrap(draft.formula)))
        XCTAssertEqual(output.value, "2/3")
        XCTAssertTrue(output.onDevice)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = try Library(directory, create: true)
        let saved = try output.save(in: library)
        let restored = try library.get(saved.id)
        guard case .result(let receipt) = restored.record.content, let key = receipt.files["value.tex"] else { return XCTFail() }
        XCTAssertEqual(restored.author, "Formalith Calculator")
        XCTAssertEqual(receipt.source, draft.expression)
        XCTAssertEqual(try library.vault.data(key), #"\frac{2}{3}"#.utf8Data)
        draft.input = CalculationInput(text: "solve x=0")
        XCTAssertNil(draft.exact)
    }

    func testInterpretationCannotReadWorkspaceOrStartTools() throws {
        for profile in MathProfile.allCases {
            let reader = CalculationInterpreter(options: AgentOptions(instructions: "private instruction", profile: profile))
            let request = try reader.request(for: .init(text: "The area of a radius 6 disk"))
            XCTAssertEqual(request.input, [.text("The area of a radius 6 disk")])
            XCTAssertFalse(request.instructions.contains("private instruction"))
            XCTAssertEqual(request.model, MathProfile.routine.model)
            XCTAssertEqual(request.effort, MathProfile.routine.effort)
            XCTAssertTrue(request.tools.isEmpty)
            XCTAssertNotNil(request.outputSchema)
            XCTAssertThrowsError(try reader.request(for: .init(text: String(repeating: "?", count: 4097))))
            XCTAssertThrowsError(try reader.request(for: .init(text: "")))
            XCTAssertThrowsError(try reader.request(for: .init(image: Data([1,2,3]))))
        }
        let options = AgentOptions(model: "custom", route: .openAICompatible(.init(baseURL: URL(string: "https://example.org")!)))
        let request = try CalculationInterpreter(options: options).request(for: .init(text: "radius 6 disk"))
        XCTAssertEqual(request.model, "custom")
        XCTAssertNil(request.outputSchema)
        XCTAssertTrue(request.tools.isEmpty)
    }

    func testModelOffersOneReviewableExpressionOrAsks() throws {
        let complete = try CalculationInterpreter.read(#"{"expression":"integrate(x**2,(x,0,1))","message":"Area under x squared from 0 to 1."}"#)
        XCTAssertEqual(complete.expression, "integrate(x**2,(x,0,1))")
        let unclear = try CalculationInterpreter.read(#"{"expression":"","message":"Which variable?"}"#)
        XCTAssertNil(unclear.expression)
        for expression in ["unknown(x)", "x.__class__", "1 +", "[[2,1]", "1; 2", "()",
                           "factor(x) or 2", "log[0]", "a=b", "1, 2", "solve(sin(x),x) # extra"] {
            let text = try Codec.encode(["expression": expression, "message": "A reading"])
            XCTAssertThrowsError(try CalculationInterpreter.read(String(decoding: text, as: UTF8.self)), expression)
        }
        XCTAssertThrowsError(try CalculationInterpreter.read("3"))
        XCTAssertThrowsError(try CalculationInterpreter.read(#"{"expression":"1+1","tool":"run","message":"test"}"#))
        XCTAssertNil(CalculatorLanguage.symbols(in: String(repeating: "1+", count: 250) + "1"))
    }
}
