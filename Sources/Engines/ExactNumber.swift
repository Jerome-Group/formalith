import Foundation

/// A checked, reduced fraction. Unsupported syntax and overflow leave the calculation for SymPy.
public struct ExactNumber: Equatable, Sendable {
    private let top: Int64
    private let bottom: Int64

    public var text: String { bottom == 1 ? String(top) : "\(top)/\(bottom)" }
    public var latex: String {
        bottom == 1 ? String(top) : (top < 0 ? "-" : "") + "\\frac{\(abs(top))}{\(bottom)}"
    }

    public static func evaluate(_ expression: String) -> Self? {
        guard let parsed = CalculatorLanguage.parse(expression), parsed.symbols.isEmpty else { return nil }
        var parser = Parser(tokens: parsed.tokens[...])
        guard let value = try? parser.read(), parser.tokens.isEmpty else { return nil }
        return value
    }

    private enum Failure: Error { case unsupported }

    private init(_ numerator: Int64, _ denominator: Int64 = 1) throws {
        guard numerator != .min, denominator != .min, denominator != 0 else { throw Failure.unsupported }
        let divisor = Self.gcd(numerator, denominator) * (denominator < 0 ? -1 : 1)
        top = numerator / divisor
        bottom = denominator / divisor
    }

    private static func gcd(_ x: Int64, _ y: Int64) -> Int64 {
        var a = abs(x), b = abs(y)
        while b != 0 { (a, b) = (b, a % b) }
        return a
    }

    private static func product(_ a: Int64, _ b: Int64) throws -> Int64 {
        let (value, overflow) = a.multipliedReportingOverflow(by: b)
        guard !overflow, value != .min else { throw Failure.unsupported }
        return value
    }

    private func times(_ other: Self) throws -> Self {
        let a = Self.gcd(top, other.bottom), b = Self.gcd(other.top, bottom)
        return try Self(Self.product(top / a, other.top / b), Self.product(bottom / b, other.bottom / a))
    }

    private func applying(_ op: Substring, to rhs: Self) throws -> Self {
        switch op {
        case "+", "-":
            let common = Self.gcd(bottom, rhs.bottom)
            let a = try Self.product(top, rhs.bottom / common)
            let b = try Self.product(rhs.top, bottom / common)
            let (sum, overflow) = a.addingReportingOverflow(op == "+" ? b : -b)
            guard !overflow else { throw Failure.unsupported }
            return try Self(sum, Self.product(bottom, rhs.bottom / common))
        case "*": return try times(rhs)
        case "/": return try times(Self(rhs.bottom, rhs.top))
        case "^", "**":
            guard rhs.bottom == 1, abs(rhs.top) <= 63, top != 0 || rhs.top > 0 else { throw Failure.unsupported }
            let base = try rhs.top < 0 ? Self(bottom, top) : self
            var value = try Self(1)
            for _ in 0..<abs(rhs.top) { value = try value.times(base) }
            return value
        default: throw Failure.unsupported
        }
    }

    private func function(_ name: Substring, second: Self?) throws -> Self {
        if let second {
            guard bottom == 1, second.bottom == 1 else { throw Failure.unsupported }
            let n = top, k = second.top
            switch name {
            case "gcd": return try Self(Self.gcd(n, k))
            case "lcm":
                if n == 0 || k == 0 { return try Self(0) }
                return try Self(abs(Self.product(n / Self.gcd(n, k), k)))
            case "binomial":
                guard (0...10000).contains(n), (0...n).contains(k) else { throw Failure.unsupported }
                var value = try Self(1)
                for i in 0..<min(k, n - k) { value = try value.times(Self(n - i, i + 1)) }
                return value
            default: throw Failure.unsupported
            }
        }
        switch name {
        case "abs": return try Self(abs(top), bottom)
        case "floor": return try Self(top / bottom - (top % bottom < 0 ? 1 : 0))
        case "ceil": return try Self(top / bottom + (top % bottom > 0 ? 1 : 0))
        case "factorial":
            guard bottom == 1, (0...20).contains(top) else { throw Failure.unsupported }
            return try Self((1..<(top + 1)).reduce(1, *))
        case "sqrt":
            func root(_ value: Int64) throws -> Int64 {
                guard value >= 0 else { throw Failure.unsupported }
                let candidate = Int64(Double(value).squareRoot())
                guard try Self.product(candidate, candidate) == value else { throw Failure.unsupported }
                return candidate
            }
            return try Self(root(top), root(bottom))
        default: throw Failure.unsupported
        }
    }

    private struct Parser {
        var tokens: ArraySlice<Substring>
        private static let precedence: [Substring: Int] = ["+": 1, "-": 1, "*": 2, "/": 2, "^": 3, "**": 3]

        mutating func read(atLeast minimum: Int = 1, depth: Int = 0) throws -> ExactNumber {
            guard depth < 40, let head = tokens.popFirst() else { throw Failure.unsupported }
            var number: ExactNumber
            switch head {
            case "+", "-":
                let next = try read(atLeast: 3, depth: depth + 1)
                number = try head == "+" ? next : ExactNumber(-next.top, next.bottom)
            case "(":
                number = try read(depth: depth + 1)
                guard tokens.popFirst() == ")" else { throw Failure.unsupported }
            default:
                if head.first?.isLetter == true {
                    guard tokens.popFirst() == "(" else { throw Failure.unsupported }
                    let first = try read(depth: depth + 1)
                    var second: ExactNumber?
                    if tokens.first == "," {
                        tokens.removeFirst()
                        second = try read(depth: depth + 1)
                    }
                    guard tokens.popFirst() == ")" else { throw Failure.unsupported }
                    number = try first.function(head, second: second)
                } else {
                    number = try literal(head)
                }
            }
            while let op = tokens.first, let rank = Self.precedence[op], rank >= minimum {
                tokens.removeFirst()
                let rhs = try read(atLeast: rank == 3 ? rank : rank + 1, depth: depth + 1)
                number = try number.applying(op, to: rhs)
            }
            return number
        }

        private func literal(_ token: Substring) throws -> ExactNumber {
            let pieces = token.split(separator: ".", omittingEmptySubsequences: false)
            guard let numerator = Int64(pieces.joined()) else { throw Failure.unsupported }
            if pieces.count == 1 {
                guard token.count == 1 || token.first != "0" else { throw Failure.unsupported }
                return try ExactNumber(numerator)
            }
            guard pieces.count == 2, pieces[1].count <= 18 else { throw Failure.unsupported }
            return try ExactNumber(numerator, pieces[1].reduce(Int64(1)) { n, _ in n * 10 })
        }
    }
}
