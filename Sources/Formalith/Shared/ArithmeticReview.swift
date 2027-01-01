import CryptoKit
import Foundation

/// Check complete, adjacent arithmetic expressions. Never evaluate a fragment
/// of an equation, execute source text or interpret an approximation as exact.
struct ArithmeticReview: Equatable {
    let expression: String
    let expected: String
    let reported: String

    private static let spans = try! NSRegularExpression(pattern:
        #"(?s)\x60{3}.*?(?:\x60{3}|\z)|~~~.*?(?:~~~|\z)|\x60[^\x60\n]*\x60|(?<!\\)(?:\$\$(.*?)\$\$|\\\[(.*?)\\\]|\\\((.*?)\\\)|\$([^$\n]+)\$)"#)

    // Cache only the digest and any mismatches. Scrolling a long chat can
    // request the same review from the reader, the outline and the composer.
    private final class Memo: Sendable {
        let flags: [ArithmeticReview]
        init(_ flags: [ArithmeticReview]) { self.flags = flags }
    }

    private final class Cache: @unchecked Sendable {
        let entries = NSCache<NSData, Memo>()
        init() { entries.countLimit = 512 }
    }

    private static let cache = Cache()

    static func find(in answer: String) -> [Self] {
        guard answer.utf8.count <= 128_000, answer.contains("=") else { return [] }
        let key = Data(SHA256.hash(data: Data(answer.utf8))) as NSData
        if let result = cache.entries.object(forKey: key) { return result.flags }
        let result = evaluate(answer)
        cache.entries.setObject(Memo(result), forKey: key)
        return result
    }

    static func annotated(_ answer: String) -> String {
        guard !answer.hasPrefix("> **Arithmetic check") else { return answer }
        let flags = find(in: answer)
        guard !flags.isEmpty else { return answer }
        let checks = flags.map {
            "> $\($0.expression)$ evaluates to $\($0.expected)$. The line gives $\($0.reported)$."
        }
        return "> **Arithmetic check**  \n" + checks.joined(separator: "  \n") +
            "  \n> Check the setup and any later steps that use this value.\n\n" + answer
    }

    private static func evaluate(_ answer: String) -> [Self] {
        guard !answer.lowercased().contains(#/\b(?:modulo|mod|characteristic [0-9]+)\b/#) else { return [] }
        var flags: [Self] = []
        spans.enumerateMatches(in: answer, range: NSRange(answer.startIndex..., in: answer)) { match, _, stop in
            guard let match else { return }
            for field in 1..<match.numberOfRanges {
                let range = match.range(at: field)
                guard range.location != NSNotFound, range.length <= 8_192,
                      let span = Range(range, in: answer), answer[span].contains("=") else { continue }
                let math = String(answer[span])
                    .replacing(#/\\(?:begin|end)\{(?:aligned|align\*?|split|gathered)\}/#, with: "")
                    .replacing(#/\\\\\s*&?\s*=/#, with: "=")
                    .replacing(#/&\s*=/#, with: "=")
                    .replacing(#/\\[,!;:]/#, with: " ")
                    .replacing("−", with: "-")
                for line in math.components(separatedBy: #"\\"#) {
                    let sides = line.components(separatedBy: "=")
                    for (lhs, rhs) in zip(sides, sides.dropFirst()) {
                        let expression = lhs.trimmingCharacters(in: .whitespacesAndNewlines)
                        var claim = rhs.trimmingCharacters(in: .whitespacesAndNewlines)
                        if claim.last == "." || claim.last == "," { claim.removeLast() }
                        guard expression.contains(where: { "+-*/\\".contains($0) }),
                              let value = Parser.read(expression), let result = Parser.read(claim), value != result else { continue }
                        let display = expression.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                        let flag = Self(expression: display, expected: value.tex, reported: result.tex)
                        if !flags.contains(flag) { flags.append(flag) }
                        if flags.count == 3 { stop.pointee = true; return }
                    }
                }
            }
        }
        return flags
    }

    private enum Invalid: Error { case expression }

    // Reduced inputs bounded by 10^9 keep even the sum of two cross products in Int64.
    private struct Fraction: Equatable {
        let n, d: Int64

        init(_ numerator: Int64, _ denominator: Int64 = 1) throws {
            guard denominator != 0 else { throw Invalid.expression }
            var a = abs(numerator), b = abs(denominator)
            while b != 0 { (a, b) = (b, a % b) }
            n = (denominator < 0 ? -numerator : numerator) / a
            d = abs(denominator) / a
            guard abs(n) <= 1_000_000_000, d <= 1_000_000_000 else { throw Invalid.expression }
        }

        var tex: String {
            if d == 1 { return String(n) }
            return (n < 0 ? "-" : "") + "\\frac{\(abs(n))}{\(d)}"
        }
    }

    private struct Parser {
        var input: Substring

        static func read(_ text: String) -> Fraction? {
            guard text.utf8.count <= 256 else { return nil }
            var parser = Parser(input: text[...])
            guard let value = try? parser.sum(), parser.input.isEmpty else { return nil }
            return value
        }

        mutating func take(_ token: String) -> Bool {
            while input.first?.isWhitespace == true { input.removeFirst() }
            guard input.hasPrefix(token) else { return false }
            input.removeFirst(token.count)
            return true
        }

        mutating func sum() throws -> Fraction {
            var x = try product()
            while true {
                let plus = take("+")
                guard plus || take("-") else { return x }
                let y = try product()
                x = try Fraction(x.n * y.d + (plus ? y.n : -y.n) * x.d, x.d * y.d)
            }
        }

        mutating func product() throws -> Fraction {
            var x = try term()
            while true {
                let multiply = take("*") || take(#"\times"#) || take(#"\cdot"#)
                guard multiply || take("/") || take(#"\div"#) else { return x }
                let y = try term()
                x = try multiply ? Fraction(x.n * y.n, x.d * y.d) : Fraction(x.n * y.d, x.d * y.n)
            }
        }

        mutating func term() throws -> Fraction {
            let negative = take("-")
            let x: Fraction
            if take(#"\frac"#) || take(#"\dfrac"#) || take(#"\tfrac"#) {
                let a = try argument(), b = try argument()
                x = try Fraction(a.n * b.d, a.d * b.n)
            } else if take(#"\boxed"#) {
                x = try group()
            } else if take("(") {
                x = try sum()
                guard take(")") else { throw Invalid.expression }
            } else if input.first == "{" {
                x = try group()
            } else {
                x = try number(single: false)
            }
            return try negative ? Fraction(-x.n, x.d) : x
        }

        mutating func argument() throws -> Fraction {
            while input.first?.isWhitespace == true { input.removeFirst() }
            return try input.first == "{" ? group() : number(single: true)
        }

        mutating func group() throws -> Fraction {
            guard take("{") else { throw Invalid.expression }
            let x = try sum()
            guard take("}") else { throw Invalid.expression }
            return x
        }

        mutating func number(single: Bool) throws -> Fraction {
            let digits = input.prefix { $0.isASCII && $0.isNumber }.prefix(single ? 1 : 10)
            guard let value = Int64(digits) else { throw Invalid.expression }
            input.removeFirst(digits.count)
            return try Fraction(value)
        }
    }
}

extension Turn {
    var reviewedAnswer: String {
        status == .finished || status == .stale ? ArithmeticReview.annotated(answer) : answer
    }
}

extension Saved {
    /// Link explicit references in both directions. A later mention is not proof of a correction.
    var arithmeticDiscussions: [UUID: [InlineLink]] {
        guard let turns = record.content.conversation?.turns, turns.count > 1 else { return [:] }
        var earlierAnswers = [UUID: Int]()
        var links = [UUID: [InlineLink]]()
        func link(_ turn: UUID, _ number: Int, _ title: String) -> InlineLink {
            let label = "\(title) · Reply \(number)"
            return InlineLink(text: label, label: label, targets: [reference(block: turn)])
        }
        for (offset, turn) in turns.enumerated() where turn.status == .finished &&
            (turn.chatID == nil || turn.chatID == id) && !turn.answer.isEmpty {
            var seen = Set<UUID>()
            for citation in turn.inlineLinks ?? [] {
                guard let ref = citation.resolved, ref.record == id, let earlier = ref.block,
                      let index = earlierAnswers[earlier], seen.insert(earlier).inserted,
                      !ArithmeticReview.find(in: turns[index].answer).isEmpty else { continue }
                links[earlier, default: []].append(link(turn.id, offset + 1, "Later discussion"))
                links[turn.id, default: []].append(link(earlier, index + 1, "Earlier calculation"))
            }
            earlierAnswers[turn.id] = offset
        }
        return links
    }
}

extension Block {
    var reviewedText: String {
        author == "Agent" && (role == .paragraph || role == .example) ? ArithmeticReview.annotated(text) : text
    }
}
