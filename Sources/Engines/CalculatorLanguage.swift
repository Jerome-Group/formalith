import Foundation

public enum CalculatorLanguage {
    public static let byteLimit = 4096
    public static let functions = [
        "abs", "sqrt", "sin", "cos", "tan", "asin", "acos", "atan", "log", "ln", "exp",
        "factor", "expand", "simplify", "diff", "integrate", "solve", "limit", "series",
        "Eq", "N", "factorial", "gcd", "lcm", "Matrix", "det", "binomial", "floor", "ceil",
        "summation", "product", "cancel", "apart", "trace", "transpose", "coeff"
    ]
    public static let constants = ["pi", "E", "I", "oo"]

    static var sympyNames: String {
        let names = ["abs": "Abs", "ln": "log", "ceil": "ceiling"]
        return functions.filter { $0 != "coeff" }.map { "\"\($0)\": \"\(names[$0] ?? $0)\"" }.joined(separator: ", ")
    }

    static var sympyConstants: String {
        constants.map { "\"\($0)\": sp.\($0)" }.joined(separator: ", ")
    }

    public static func symbols(in expression: String) -> Set<String>? {
        parse(expression)?.symbols
    }

    static func parse(_ expression: String) -> (symbols: Set<String>, tokens: [Substring])? {
        guard !expression.isEmpty, expression.utf8.count <= byteLimit else { return nil }
        var tokens = [Substring]()
        var symbols = Set<String>(), stack = [Character]()
        var cursor = expression.startIndex
        var expectsValue = true, function = false
        while cursor < expression.endIndex {
            let rest = expression[cursor...]
            guard tokens.count < 400, let match = rest.prefixMatch(of: #/[ \t]+|[A-Za-z][A-Za-z0-9_]*|(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?|\*\*|//|[+*/%^\-,()\[\]]/#),
                  match.0.utf8.allSatisfy({ $0 < 128 }), let ch = match.0.first else { return nil }
            cursor = match.range.upperBound
            if ch.isWhitespace { continue }
            tokens.append(match.0)
            if ch == "(" || ch == "[" {
                guard expectsValue, !function || ch == "(" else { return nil }
                stack.append(ch == "(" ? ")" : "]")
                function = false
            } else if function { return nil }
            else if ch == ")" || ch == "]" {
                guard !expectsValue, stack.popLast() == ch else { return nil }
            } else if ch.isLetter {
                guard expectsValue else { return nil }
                let name = String(match.0)
                if functions.contains(name) { function = true }
                else {
                    if !constants.contains(name) { symbols.insert(name) }
                    expectsValue = false
                }
            } else if ch.isNumber || ch == "." {
                guard expectsValue else { return nil }
                expectsValue = false
            } else {
                guard !expectsValue || ch == "+" || ch == "-", ch != "," || !stack.isEmpty else { return nil }
                expectsValue = true
            }
        }
        return !expectsValue && stack.isEmpty ? (symbols, tokens) : nil
    }
}
