import XCTest
@testable import Engines

final class ExactArithmeticTests: XCTestCase {
    private let examples = [
        "2+3*4": "14", "(-2)^2": "4", "-2^2": "-4", "2^3^2": "512", "2**-3": "1/8", "1/-3": "-1/3",
        "1/3 / (2/9)": "3/2", "0.1 + .2": "3/10", "(12.5/100)*36": "9/2", "1/3-2/3": "-1/3",
        "binomial(52,5)": "2598960", "gcd(24,18)+lcm(14,21)": "48", "factorial(20)": "2432902008176640000",
        "sqrt(81/25)": "9/5", "floor(-1/4) + ceil(-5/2)": "-3", "abs(3-5)": "2",
        "9223372036854775807 / 3 * (3 / 9223372036854775807)": "1", "1/17 - 1/17": "0",
        "binomial(66,33)": "7219428434016265740", "factorial(0)": "1", "2^-3": "1/8",
        "sqrt(9223372030926249001)": "3037000499", "gcd(0,0)": "0", "lcm(0,-5)": "0"
    ]

    func testExactNumbersAndPrecedence() {
        for (input, output) in examples {
            XCTAssertEqual(ExactNumber.evaluate(input)?.text, output, input)
        }
        XCTAssertEqual(ExactNumber.evaluate("1/-3")?.latex, #"-\frac{1}{3}"#)
    }

    func testLeaveUndefinedAndUnsupportedExpressionsToTheFullCalculator() {
        for input in ["", "1/0", "0^-1", "0^0", "1 2", "01", "3e8", "1.2.3", "3x", "pi", "1//2", "sin(0)",
                      "sqrt(2)", "sqrt(-4)", "gcd(2)", "abs(0,1)", "factorial(-1)", "factorial(99)", "binomial(200,100)",
                      "2^(1/2)", "2^64", "(-9223372036854775807)-1", "9223372036854775807 + 1", "0.0000000000000000001",
                      "2^10000000000000", "(-1)^(-9223372036854775807)", String(repeating: "-", count: 200) + "1"] {
            XCTAssertNil(ExactNumber.evaluate(input), input)
        }
    }

    func testAgainstSymPy() async throws {
        guard let bin = ProcessInfo.processInfo.environment["FORMALITH_TEST_PYTHON"] else {
            throw XCTSkip("Set FORMALITH_TEST_PYTHON to compare with SymPy")
        }
        let engine = Engines(configuration: .init(python: URL(fileURLWithPath: bin)))
        var formulas = examples.keys.sorted()
        for lhs in ["0", "-2", "+3/2", "1/3", "0.125", "(-1)^3", "sqrt(49/9)"] {
            for rhs in ["-1", "4/7", ".75", "2^-3", "5", "-1/11"] {
                for op in ["+", "-", "*", "/"] { formulas.append("(\(lhs))\(op)(\(rhs))") }
            }
        }
        for start in stride(from: 0, to: formulas.count, by: 10) {
            let batch = formulas[start...].prefix(10)
            let input = "[" + batch.joined(separator: ", ") + "]"
            let expected = try batch.map { try XCTUnwrap(ExactNumber.evaluate($0)?.text, $0) }
            let result = try await engine.calculate(input)
            XCTAssertTrue(result.run.succeeded, input)
            XCTAssertEqual(result.value, "[" + expected.joined(separator: ", ") + "]", input)
        }
    }
}
