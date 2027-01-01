import XCTest
@testable import Formalith

final class MathLabelTests: XCTestCase {
    func testNativeTitlesAndStudyLabels() {
        let label = "How many lines in 3^4-1?"
        XCTAssertEqual(MathLabel.plain(label), "How many lines in 3⁴ − 1?")
        XCTAssertEqual(StudyLabel.make("Explain the count $3^4-1$"), "count 3⁴ − 1")
        XCTAssertEqual(MathLabel.plain(#"Compare $GL_n(\mathbb{F}_3)$ with \(SL_2(\R)\)"#), "Compare GLₙ(𝔽₃) with SL₂(ℝ)")
        XCTAssertEqual(MathLabel.plain(#"Does $G_x\subseteq G$?"#), "Does Gₓ ⊆ G?")
        XCTAssertEqual(MathLabel.plain(#"$\alpha^{n+1}\to 0$"#), "αⁿ⁺¹ → 0")
        XCTAssertEqual(MathLabel.plain(#"\(\frac{3^4-1}{3-1}\)"#), "(3⁴ − 1)⁄(3-1)")
        XCTAssertEqual(label, "How many lines in 3^4-1?")
    }

    func testCompactNotationInProposedQuestions() {
        XCTAssertEqual(MathLabel.plain(#"$\mathbf x_2 = \frac12 \mathbf y$"#), "x₂ = 1⁄2 y")
        XCTAssertEqual(MathLabel.plain(#"Does $\mathbf \theta$ belong to $\mathbb R^2$?"#), "Does θ belong to ℝ²?")
        XCTAssertEqual(MathLabel.plain(#"$\mathrm d t$ and $\tfrac1{n+1}$"#), "d t and 1⁄(n+1)")
        XCTAssertEqual(MathLabel.plain(#"\mathbffoo \fraction \textbook"#), #"\mathbffoo \fraction \textbook"#)
    }

    func testCompactMathDoesNotJoinCommandsToTheirArguments() {
        XCTAssertEqual(MathLabel.plain(#"$\mathbf u\cdot\mathbf v$"#), "u·v")
        XCTAssertEqual(MathLabel.plain(#"$r\cos\theta$"#), "r cos θ")
        XCTAssertEqual(MathLabel.plain(#"$\boxed{\sin(t)}$"#), "sin(t)")
        XCTAssertEqual(MathLabel.plain(#"$\lambda\mathbf r = \mathbf b$"#), "λr = b")
        XCTAssertEqual(MathLabel.plain(#"\cosine \intensity"#), #"\cosine \intensity"#)
    }

    func testFallbackForScriptsWithoutUnicodeAndMultiPart() {
        let result = MathLabel.styled(#"$\mathbb{F}_q$ and $T_{s_1}$"#)
        XCTAssertTrue(String(result.characters).hasPrefix("𝔽q and "))
        XCTAssertNotNil(result.runs.first { $0.baselineOffset == -3 })
        XCTAssertEqual(String(MathLabel.styled("X^{ABC}").characters), "XABC")
    }

    func testNonMathematicalTextRemainsVerbatim() {
        for original in ["$5 or $20", "A short title", "study_notes", "x_axis", "x_2024.pdf", "read_me.md", "TeX: #22", "2025-07-06", "£4.99", "$x is a draft"] {
            XCTAssertEqual(MathLabel.plain(original), original)
            XCTAssertEqual(String(MathLabel.styled(original).characters), original)
        }
    }
}
