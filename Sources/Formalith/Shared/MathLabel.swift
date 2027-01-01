import SwiftUI

/// Native titles and compact controls keep working without a web view for every row.
/// Source strings, editor contents, document math and identifiers never use this conversion.
enum MathLabel {
    private static let powers = Dictionary(uniqueKeysWithValues: zip(
        "0123456789+-=()abcdefghijklmnoprstuvwxyz", "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁼⁽⁾ᵃᵇᶜᵈᵉᶠᵍʰⁱʲᵏˡᵐⁿᵒᵖʳˢᵗᵘᵛʷˣʸᶻ"))
    private static let indices = Dictionary(uniqueKeysWithValues: zip(
        "0123456789+-=()aehijklmnoprstuvx", "₀₁₂₃₄₅₆₇₈₉₊₋₌₍₎ₐₑₕᵢⱼₖₗₘₙₒₚᵣₛₜᵤᵥₓ"))
    private static let blackboard = ["N": "ℕ", "Q": "ℚ", "R": "ℝ", "C": "ℂ", "Z": "ℤ", "F": "𝔽", "P": "ℙ", "H": "ℍ"]
    private static let commands: [String: String] = {
        var values = TeX.inlineSymbols
        values.merge([
            "cdot": "·", "circ": "∘", "pm": "±", "cong": "≅", "neq": "≠", "leq": "≤", "geq": "≥",
            "trianglelefteq": "⊴", "mid": "∣", "nmid": "∤", "to": "→", "longrightarrow": "⟶",
            "longmapsto": "⟼", "subsetneq": "⊊", "simeq": "≃", "otimes": "⊗", "oplus": "⊕",
            "setminus": "∖", "backslash": "∖", "langle": "⟨", "rangle": "⟩", "vert": "|", "lvert": "|", "rvert": "|",
            "ldots": "…", "cdots": "⋯", "epsilon": "ϵ", "partial": "∂", "nabla": "∇",
            "sqrt": "√", "left": "", "right": "", "quad": " ", "qquad": " ", "int": "∫", "iint": "∬", "iiint": "∭", "oint": "∮",
            "Vert": "‖", "lVert": "‖", "rVert": "‖", "times": "×", "infty": "∞"
        ]) { _, value in value }
        return values
    }()

    private static let scripts = #/([\^_])(?:\{([^{}\n]{1,26})\}|([0-9]+|[\p{L}])(?![\p{L}\d]|\.[A-Za-z0-9]{1,8}\b))/#

    static func plain(_ label: String) -> String {
        guard label.contains(where: { "\\$^_".contains($0) }) else { return label }
        var text = label.replacing(#/\$\$([^$\n]+)\$\$|\$([^\s$](?:[^$\n]*[^\s$])?)\$|\\\(([^\n]+?)\\\)/#) {
            String($0.1 ?? $0.2 ?? $0.3 ?? "")
        }
        if text.contains("\\") {
            text = text.replacing(#/\\mathbb\s*(?:\{([A-Z])\}|([A-Z]))/#) { match in
                blackboard[String(match.1 ?? match.2 ?? "")] ?? String(match.0)
            }
            let notation = text
            text = text.replacing(#/\\([A-Za-z]+)/#) { match in
                let name = String(match.1)
                if ["cos", "sin", "tan", "sec", "csc", "cot", "arcsin", "arccos", "arctan", "log", "ln", "exp", "lim", "det", "dim", "ker", "max", "min"].contains(name) {
                    let prior = notation[..<match.range.lowerBound].last
                    let next = notation[match.range.upperBound...].first
                    let leading = prior?.isLetter == true || prior?.isNumber == true ? " " : ""
                    let trailing = next == "\\" || next?.isLetter == true ? " " : ""
                    return leading + name + trailing
                }
                guard let symbol = commands[name] else { return String(match.0) }
                if ["in", "notin", "subseteq", "to", "mapsto", "cong", "neq", "leq", "geq"].contains(name) {
                    return " " + symbol + " "
                }
                return symbol
            }
            text = text.replacing(#/\\(?:mathrm|mathit|mathbf|operatorname|text|textbf|boxed)\{([^{}\n]+)\}/#) { String($0.1) }
            text = text.replacing(#/\\(?:mathrm|mathit|mathbf|textbf)(?![a-zA-Z])\s*(\\[A-Za-z]+|[\p{L}0-9])/#) { String($0.1) }
            text = text.replacingOccurrences(of: "\\|", with: "‖")
            text = text.replacing(#/\\(?:[,;:]| )/#, with: " ").replacingOccurrences(of: "\\!", with: "")
            text = text.replacing(#/\\[dt]?frac(?![a-zA-Z])\s*(?:\{([^{}]+)\}|([\p{L}\d]))\s*(?:\{([^{}]+)\}|([\p{L}\d]))/#) { match in
                func factor(_ s: Substring) -> String {
                    s.contains(where: { "+-=".contains($0) }) ? "(\(s))" : String(s)
                }
                return factor(match.1 ?? match.2 ?? "") + "⁄" + factor(match.3 ?? match.4 ?? "")
            }
            text = text.replacingOccurrences(of: "\\{", with: "{").replacingOccurrences(of: "\\}", with: "}")
            text = text.replacing(#/[ \t]{2,}/#, with: " ")
        }
        let source = text
        text = source.replacing(scripts) { match in
            let power = match.1 == "^"
            let original = String(match.0)
            guard allowed(in: source, at: match.range.lowerBound, power: power) else { return original }
            let part = match.2 ?? match.3 ?? ""
            let table = power ? powers : indices
            let replaced = part.compactMap { table[$0] }
            return replaced.count == part.count ? String(replaced) : original
        }
        return text.replacing(#/([⁰¹²³⁴⁵⁶⁷⁸⁹⁾])\s*-\s*(\d)/#) { "\($0.1) − \($0.2)" }
    }

    private static func allowed(in source: String, at start: String.Index, power: Bool) -> Bool {
        guard start > source.startIndex else { return false }
        let prefix = source[..<start]
        guard let base = prefix.last, base.isLetter || base.isNumber || ")}]".contains(base) else { return false }
        if power { return true }
        let word = prefix.reversed().prefix(while: \.isLetter).reversed()
        return word.count == 1 || ["SL", "GL", "PSL", "PGL", "SO", "Sp", "SU", "Sym", "Alt", "Hom", "End", "Aut", "Ext", "Tor", "log", "lim"].contains(String(word))
    }

    static func styled(_ label: String) -> AttributedString {
        let source = plain(label)
        guard source.contains("_") || source.contains("^") else { return AttributedString(source) }
        var result = AttributedString()
        var cursor = source.startIndex
        for match in source.matches(of: scripts) {
            let power = match.1 == "^"
            guard allowed(in: source, at: match.range.lowerBound, power: power) else { continue }
            result += AttributedString(source[cursor..<match.range.lowerBound])
            var script = AttributedString(String(match.2 ?? match.3 ?? ""))
            script.font = .caption2
            script.baselineOffset = power ? 4 : -3
            result += script
            cursor = match.range.upperBound
        }
        result += AttributedString(source[cursor...])
        return result
    }
}

extension Text {
    init(mathLabel source: String) {
        if source.contains(where: { "\\$^_".contains($0) }) {
            self.init(MathLabel.styled(source))
        } else {
            self.init(verbatim: source)
        }
    }
}
