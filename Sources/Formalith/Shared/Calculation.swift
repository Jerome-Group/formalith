import Foundation
import ImageIO
import UniformTypeIdentifiers
#if os(macOS)
import Engines
#endif

struct CalculationInput: Codable, Equatable, Sendable {
    var text = ""
    var image: Data?

    static let arithmeticExamples = [
        ("Count", "52 choose 5"),
        ("Percent", "12.5% of 360"),
        ("Fractions", "1/3 + 3/4")
    ]
    static let examples = arithmeticExamples + symbolicExamples
    static let symbolicExamples = [
        ("Factor", "Factor x^4 - 1"),
        ("Solve", "Solve 2x^2 - 5x + 2 = 0 for x"),
        ("Integrate", "Integrate x^2 from 0 to 1"),
        ("Matrix", "Determinant of [[2,3],[4,5]]"),
        ("Series", "series(sin(x), x, 0, 7)")
    ]

    var empty: Bool { text.nonempty == nil && image == nil }
    var tooLong: Bool { text.utf8.count > CalculatorLanguage.byteLimit }

    var local: String? { localReading()?.expression }

    func localReading(choosing choice: String? = nil) -> CalculationReading? {
        guard image == nil, !tooLong, let text = text.nonempty else { return nil }
        let prompt = text
            .replacing(#/\s+/#, with: " ")
            .replacing(#/^(?i:(?:please |can you |could you )*(?:calculate |evaluate |compute |find |what is |what's )?(?:the )?)/#, with: "")
            .replacing(#/[?.]$/#, with: "").trimmed
        var variables = [String]()
        guard let formula = Self.translate(Self.spokenMath(prompt), choice: choice, variables: &variables) else {
            guard variables.count > 1 else { return nil }
            return CalculationReading(expression: nil, message: "Which variable should I use?", variables: variables)
        }
        guard let symbols = CalculatorLanguage.symbols(in: formula),
              !symbols.contains(where: { $0.count > 1 && $0 == formula }) else { return nil }
        return CalculationReading(expression: formula, message: "Local interpretation")
    }

    private static let vocabulary = [
        "zero": "0", "one": "1", "two": "2", "three": "3", "four": "4", "five": "5",
        "six": "6", "seven": "7", "eight": "8", "nine": "9", "ten": "10",
        "plus": "+", "minus": "-", "times": "*", "divided by": "/", "equals": "="
    ]

    private static func spokenMath(_ text: String) -> String {
        guard text.contains(" ") else { return text }
        return text.replacing(#/\b(?i:divided by|[a-z]+)\b/#) { match in
            vocabulary[match.0.lowercased()] ?? String(match.0)
        }
        .replacing(#/([a-zA-Z0-9)]) (?i:(squared|cubed))\b/#) { String($0.1) + ($0.2.lowercased() == "squared" ? "^2" : "^3") }
        .replacing(#/ (?i:to the power of) (?=\d+\b)/#, with: "^")
    }

    private static func translate(_ text: String, choice: String?, variables: inout [String]) -> String? {
        func variable(in expression: String, chosen: Substring?) -> String? {
            guard let symbols = CalculatorLanguage.symbols(in: expression) else { return nil }
            if let chosen {
                guard !CalculatorLanguage.constants.contains(String(chosen)) else { return nil }
                return String(chosen)
            }
            if let choice, symbols.contains(choice) { return choice }
            if symbols.count == 1 { return symbols.first }
            variables = symbols.sorted()
            return nil
        }
        let raw = text.replacing("−", with: "-").replacing("×", with: "*").replacing("·", with: "*")
            .replacing("÷", with: "/").replacing("π", with: "pi").replacing("∞", with: "oo")
        let superscripts = Array("⁰¹²³⁴⁵⁶⁷⁸⁹")
        let plain = raw.replacing(#/⁻?[⁰¹²³⁴⁵⁶⁷⁸⁹]+/#) { run in
            "^" + run.0.map { ch in superscripts.firstIndex(of: ch).map(String.init) ?? "-" }.joined()
        }
        let value = plain.replacing(#/(\d)(?=pi\b|\(|[a-zA-Z]\b)/#) { match in
            let remaining = plain[match.range.upperBound...]
            return String(match.1) + (remaining.starts(with: #/[eE][+-]\d/#) ? "" : "*")
        }
        if let match = value.wholeMatch(of: #/(?i:coefficient of)\s+([A-Za-z])(?:\^(\d+))?\s+(?i:in|of)\s+(.+)/#) {
            let power = match.2.map(String.init) ?? "1"
            return "coeff(\(match.3), \(match.1), \(power))"
        }
        if let match = value.wholeMatch(of: #/(\d+)\s+(?i:choose)\s+(\d+)/#) {
            return "binomial(\(match.1), \(match.2))"
        }
        if let match = value.wholeMatch(of: #/(\d+(?:\.\d+)?)\s*(?i:%|percent)\s+of\s+(.+)/#) {
            return "(\(match.1)/100)*(\(match.2))"
        }
        if let match = value.wholeMatch(of: #/(?i:determinant|det)\s+(?i:of )?(\[\[.+\]\])/#) {
            return "det(Matrix(\(match.1)))"
        }
        if let match = value.wholeMatch(of: #/(?i:(factor(?:i[sz]e)?|expand|simplify|square root of|factorial of))\s+(.+)/#) {
            let verb = match.1.lowercased()
            let operation = ["square root of": "sqrt", "factorial of": "factorial", "factorise": "factor", "factorize": "factor"][verb] ?? verb
            return "\(operation)(\(match.2))"
        }
        if let match = value.wholeMatch(of: #/(?i:solve)\s+([^=]+?)\s*=\s*([^=]+?)(?:\s+(?i:for)\s+([a-zA-Z]))?/#) {
            let equation = "Eq(\(match.1), \(match.2))"
            guard let variable = variable(in: equation, chosen: match.3) else { return nil }
            return "solve(\(equation), \(variable))"
        }
        if let match = value.wholeMatch(of: #/(?i:(differentiate|derivative of|integrate|integral of))\s+(.+?)(?:\s+(?i:with respect to |wrt |d)([a-zA-Z]))?(?:\s+(?i:from)\s+(.+?)\s+(?i:to)\s+(.+))?/#) {
            let operation = match.1.lowercased().hasPrefix("d") ? "diff" : "integrate"
            guard let variable = variable(in: String(match.2), chosen: match.3) else { return nil }
            if let a = match.4, let b = match.5 {
                guard operation == "integrate" else { return nil }
                return "integrate(\(match.2), (\(variable), \(a), \(b)))"
            }
            return "\(operation)(\(match.2), \(variable))"
        }
        return value
    }
}

struct CalculationReading: Codable, Sendable, Equatable {
    let expression: String?
    let message: String
    var model: String?
    var effort: String?
    var variables: [String]?
}

enum CalculationImage {
    static func load(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let file = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard url.isFileURL, file.isRegularFile == true, let bytes = file.fileSize, bytes <= 32_000_000 else {
            throw Problem.message("Attach a photo or screenshot under 32 MB.")
        }
        return try prepare(Data(contentsOf: url, options: .mappedIfSafe))
    }

    static func prepare(_ data: Data) throws -> Data {
        guard data.count <= 32_000_000,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source), UTType(type as String)?.conforms(to: .image) == true,
              CGImageSourceGetCount(source) > 0 else { throw Problem.message("Choose a photo or screenshot.") }
        for size in [1920, 1440, 1080, 800] {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                           kCGImageSourceCreateThumbnailWithTransform: true,
                                           kCGImageSourceThumbnailMaxPixelSize: size]
            let output = NSMutableData()
            guard let page = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                  let sink = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { break }
            CGImageDestinationAddImage(sink, page, nil)
            if CGImageDestinationFinalize(sink), output.length <= 2_500_000 { return output as Data }
        }
        throw Problem.message("Crop the photo around the calculation and try again.")
    }

    static func preview(_ data: Data) -> CGImage? {
        guard data.count <= 2_500_000, let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) == 1, CGImageSourceGetType(source) == UTType.png.identifier as CFString,
              let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = metadata[kCGImagePropertyPixelWidth] as? Int, let h = metadata[kCGImagePropertyPixelHeight] as? Int,
              (1...1920).contains(w), (1...1920).contains(h) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
