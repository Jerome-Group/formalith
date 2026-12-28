import Foundation

indirect enum JSONValue: Equatable {
    case object([String: JSONValue])
    case array([JSONValue])
    case string(String)
    case scalar(Data)

    init(_ data: Data) throws {
        var parser = Parser(bytes: Array(data))
        self = try parser.value(depth: 0)
        parser.skipSpace()
        guard parser.index == parser.bytes.count else { throw VaultError.invalidJSON }
    }

    func encoded() throws -> Data {
        var data = Data()
        try append(to: &data, encoder: JSONEncoder())
        return data
    }

    private func append(to data: inout Data, encoder: JSONEncoder) throws {
        switch self {
        case let .scalar(bytes):
            data.append(bytes)
        case let .string(string):
            data.append(try encoder.encode(string))
        case let .array(values):
            data.append(0x5b)
            for (index, value) in values.enumerated() {
                if index > 0 { data.append(0x2c) }
                try value.append(to: &data, encoder: encoder)
            }
            data.append(0x5d)
        case let .object(object):
            data.append(0x7b)
            for (index, entry) in object.sorted(by: { $0.key < $1.key }).enumerated() {
                if index > 0 { data.append(0x2c) }
                data.append(try encoder.encode(entry.key))
                data.append(0x3a)
                try entry.value.append(to: &data, encoder: encoder)
            }
            data.append(0x7d)
        }
    }

    static func merge(base: Self, variants: [Self]) -> Self? {
        guard case let .value(result) = mergeValue(base: base, variants: variants) else { return nil }
        return result
    }

    private enum Merge {
        case value(JSONValue?)
        case conflict
    }

    private static func mergeValue(base: Self?, variants: [Self?], atomic: Bool = false) -> Merge {
        let changed = variants.filter { $0 != base }
        guard let first = changed.first else { return .value(base) }
        if changed.allSatisfy({ $0 == first }) { return .value(first) }
        if atomic { return .conflict }

        if case let .object(baseFields) = base {
            let objects = variants.compactMap { value -> [String: Self]? in
                if case let .object(fields) = value { return fields }
                return nil
            }
            guard objects.count == variants.count, let fields = mergeFields(base: baseFields, variants: objects) else {
                return .conflict
            }
            return .value(.object(fields))
        }
        if case let .array(baseValues) = base {
            let blocks = variants.compactMap { value -> Blocks? in
                if case let .array(values) = value { return Blocks(values) }
                return nil
            }
            guard blocks.count == variants.count, let original = Blocks(baseValues),
                  let fields = mergeFields(base: original.values, variants: blocks.map(\.values), atomic: true),
                  let order = blockOrder(blocks, retained: Set(fields.keys)) else { return .conflict }
            return .value(.array(order.compactMap { fields[$0] }))
        }
        return .conflict
    }

    private static func mergeFields(
        base: [String: Self], variants: [[String: Self]], atomic: Bool = false
    ) -> [String: Self]? {
        let keys = Set(base.keys).union(variants.flatMap { $0.keys })
        var result: [String: Self] = [:]
        for key in keys {
            switch mergeValue(base: base[key], variants: variants.map { $0[key] }, atomic: atomic) {
            case let .value(value): result[key] = value
            case .conflict: return nil
            }
        }
        return result
    }

    private struct Blocks {
        let values: [String: JSONValue]
        let order: [String]

        init?(_ array: [JSONValue]) {
            var values: [String: JSONValue] = [:]
            var order: [String] = []
            for value in array {
                guard case let .object(fields) = value, case let .string(id) = fields["id"],
                      !id.isEmpty, values[id] == nil else { return nil }
                values[id] = value
                order.append(id)
            }
            self.values = values
            self.order = order
        }
    }

    private static func blockOrder(_ blocks: [Blocks], retained: Set<String>) -> [String]? {
        var successors: [String: Set<String>] = [:]
        var incoming: [String: Int] = [:]
        for list in blocks {
            let order = list.order.filter { retained.contains($0) }
            for (before, after) in zip(order, order.dropFirst()) {
                if successors[before, default: []].insert(after).inserted {
                    incoming[after, default: 0] += 1
                }
            }
        }

        var ready = retained.filter { incoming[$0, default: 0] == 0 }.sorted()
        var index = 0
        while index < ready.count {
            let id = ready[index]
            index += 1
            for next in successors[id, default: []].sorted() {
                incoming[next, default: 0] -= 1
                if incoming[next] == 0 { ready.append(next) }
            }
        }
        return ready.count == retained.count ? ready : nil
    }

    private struct Parser {
        let bytes: [UInt8]
        let decoder = JSONDecoder()
        var index = 0

        var next: UInt8? { index < bytes.count ? bytes[index] : nil }

        mutating func value(depth: Int) throws -> JSONValue {
            guard depth <= 128 else { throw VaultError.invalidJSON }
            skipSpace()
            switch next {
            case 0x7b: return try object(depth: depth)
            case 0x5b: return try array(depth: depth)
            case 0x22: return .string(try string())
            case 0x74: return try literal("true")
            case 0x66: return try literal("false")
            case 0x6e: return try literal("null")
            default: return try number()
            }
        }

        private mutating func object(depth: Int) throws -> JSONValue {
            index += 1
            skipSpace()
            var fields: [String: JSONValue] = [:]
            if consume(0x7d) { return .object(fields) }
            repeat {
                skipSpace()
                let key = try string()
                skipSpace()
                guard consume(0x3a), fields[key] == nil else { throw VaultError.invalidJSON }
                fields[key] = try value(depth: depth + 1)
                skipSpace()
            } while consume(0x2c)
            guard consume(0x7d) else { throw VaultError.invalidJSON }
            return .object(fields)
        }

        private mutating func array(depth: Int) throws -> JSONValue {
            index += 1
            skipSpace()
            var values: [JSONValue] = []
            if consume(0x5d) { return .array(values) }
            repeat {
                values.append(try value(depth: depth + 1))
                skipSpace()
            } while consume(0x2c)
            guard consume(0x5d) else { throw VaultError.invalidJSON }
            return .array(values)
        }

        private mutating func string() throws -> String {
            let start = index
            guard consume(0x22) else { throw VaultError.invalidJSON }
            while let byte = next {
                index += 1
                if byte == 0x22 {
                    guard let decoded = try? decoder.decode(String.self, from: Data(bytes[start..<index])) else {
                        throw VaultError.invalidJSON
                    }
                    return decoded
                }
                if byte == 0x5c, next != nil { index += 1 }
            }
            throw VaultError.invalidJSON
        }

        private mutating func literal(_ value: String) throws -> JSONValue {
            let expected = value.utf8
            guard bytes[index...].starts(with: expected) else { throw VaultError.invalidJSON }
            index += expected.count
            return .scalar(Data(expected))
        }

        private mutating func number() throws -> JSONValue {
            let start = index
            _ = consume(0x2d)
            if !consume(0x30) { try digits() }
            if consume(0x2e) { try digits() }
            if consume(0x65) || consume(0x45) {
                if !consume(0x2b) { _ = consume(0x2d) }
                try digits()
            }
            return .scalar(Data(bytes[start..<index]))
        }

        private mutating func digits() throws {
            let start = index
            while let byte = next, (0x30...0x39).contains(byte) { index += 1 }
            guard index > start else { throw VaultError.invalidJSON }
        }

        private mutating func consume(_ byte: UInt8) -> Bool {
            guard next == byte else { return false }
            index += 1
            return true
        }

        mutating func skipSpace() {
            while let byte = next, byte == 0x20 || byte == 0x09 || byte == 0x0a || byte == 0x0d {
                index += 1
            }
        }
    }
}
