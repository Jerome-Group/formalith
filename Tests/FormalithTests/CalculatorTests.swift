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
        for (_, example) in CalculationInput.examples {
            XCTAssertNotNil(CalculationInput(text: example).local, example)
        }
        XCTAssertNil(CalculationInput(text: "1+1", image: Data()).local)
        let ambiguous = CalculationInput(text: "Differentiate x*y")
        XCTAssertEqual(ambiguous.localReading()?.variables, ["x", "y"])
        XCTAssertEqual(ambiguous.localReading(choosing: "y")?.expression, "diff(x*y, y)")
        XCTAssertNil(ambiguous.localReading(choosing: "z")?.expression)
        XCTAssertEqual(CalculationInput(text: "solve x*y = 4").localReading(choosing: "x")?.expression, "solve(Eq(x*y, 4), x)")
    }
}
