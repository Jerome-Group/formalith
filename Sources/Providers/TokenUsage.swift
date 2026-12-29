import Foundation

public struct TokenUsage: Codable, Hashable, Sendable {
    public var model: String
    public var input: Int64?
    public var cached: Int64?
    public var writes: Int64?
    public var output: Int64?
    public var reasoning: Int64?
    public var total: Int64?
    public var combined: Bool

    public init(model: String, input: Int64? = nil, cached: Int64? = nil, writes: Int64? = nil,
                output: Int64? = nil, reasoning: Int64? = nil, total: Int64? = nil, combined: Bool = false) {
        self.model = model
        self.input = input
        self.cached = cached
        self.writes = writes
        self.output = output
        self.reasoning = reasoning
        self.total = total
        self.combined = combined
    }

    public var count: Int64? {
        guard valid else { return nil }
        if let total { return total }
        if let input, let output { return input + output }
        return nil
    }

    public var valid: Bool {
        let fields = [input, cached, writes, output, reasoning, total].compactMap { $0 }
        guard fields.allSatisfy({ (0...1_000_000_000_000).contains($0) }) else { return false }
        if let input, (cached ?? 0) + (writes ?? 0) > input { return false }
        if let output, (reasoning ?? 0) > output { return false }
        if let total, (input ?? 0) + (output ?? 0) > total { return false }
        return !fields.isEmpty
    }
}

public extension Array where Element == TokenUsage {
    var reportedTotal: Int64? {
        guard !isEmpty else { return nil }
        var total: Int64 = 0
        for row in self {
            guard let count = row.count, total <= Int64.max - count else { return nil }
            total += count
        }
        return total
    }
}
