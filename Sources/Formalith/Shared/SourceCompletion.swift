import Foundation

/// A small, disposable window around one caret. No file access and no provider.
struct SourceCompletion: Sendable {
    struct Names: Sendable {
        var files: [String: FileValue] = [:]
        var references: [Project.Citation] = []

        // Keep the value snapshot cheap. Read the other files only when
        // completing a reference or opening the completion menu.
        var citations: [String] {
            var keys = Set(references.map(\.key))
            for (path, file) in files where path.lowercased().hasSuffix(".bib") {
                guard let text = file.text else { continue }
                for entry in text.matches(of: #/(?im)^[ \t]*@(?!comment\b|string\b|preamble\b)[a-z]+\s*[\{\(]\s*([^\s,]{1,120})\s*,/#) {
                    keys.insert(String(entry.1))
                }
            }
            return keys.sorted()
        }

        private static let label = try? NSRegularExpression(pattern: #"\\label\{([A-Za-z0-9_.*:-]{1,120})\}"#)

        var labels: [String] {
            guard let pattern = Self.label else { return [] }
            var keys = Set<String>()
            for (path, file) in files {
                guard ["tex", "ltx"].contains((path as NSString).pathExtension.lowercased()), let text = file.text else { continue }
                let source = text as NSString
                let comments = text.utf8.contains(UInt8(ascii: "%"))
                for match in pattern.matches(in: text, range: NSRange(location: 0, length: source.length)) {
                    if comments {
                        let line = source.lineRange(for: match.range)
                        let before = source.substring(with: NSRange(location: line.location, length: match.range.location - line.location))
                        if before.contains("%"), before.replacing(#/\\./#, with: "").contains("%") { continue }
                    }
                    keys.insert(source.substring(with: match.range(at: 1)))
                }
            }
            return keys.sorted()
        }
    }

    let language: String
    let before: String
    let after: String
    let names: Names

    init(language: String, before: String, after: String, names: Names = Names()) {
        self.language = language.lowercased()
        self.before = before
        self.after = after
        self.names = names
    }

    init?(language: String, text: String, offset: Int, names: Names = Names()) {
        guard offset >= 0, offset <= text.utf16.count,
              let index = String.Index(String.Index(utf16Offset: offset, in: text), within: text) else { return nil }
        self.init(language: language, before: String(text[..<index].suffix(2_048)),
                  after: String(text[index...].prefix(96)), names: names)
    }

    private static let tex = ["begin", "end", "frac", "sqrt", "mathcal", "mathbb", "mathbf", "mathrm", "mathsf",
        "section", "subsection", "subsubsection", "text", "textbf", "textit", "label", "ref", "eqref", "namedref", "cite",
        "includegraphics", "input", "usepackage", "bibliography", "operatorname", "documentclass", "maketitle",
        "tableofcontents", "left", "right", "sum", "prod", "infty", "int", "subseteq", "supseteq", "partial",
        "Longrightarrow", "longrightarrow", "longmapsto", "overline", "underline", "binom", "cdots", "dots", "qquad"]
        + TeX.inlineSymbols.keys.sorted()
    private static let environments = ["align", "align*", "aligned", "array", "abstract", "bmatrix", "cases",
        "corollary", "definition", "document", "enumerate", "equation", "equation*", "example", "figure", "gather",
        "itemize", "lemma", "matrix", "pmatrix", "proof", "proposition", "remark", "split", "table", "tabular", "theorem"]
    private static let lean = ["theorem", "lemma", "example", "import", "Mathlib", "namespace", "variable",
        "simp", "simpa", "exact", "induction", "intro", "apply", "constructor", "rfl", "assumption", "obtain",
        "have", "show", "cases", "calc", "congrArg", "contradiction", "refine", "rewrite", "rw", "linarith",
        "ring", "norm_num", "decide", "omega", "funext", "ext", "unfold", "generalize", "rcases", "simp_all"]
    private static let python = ["import", "from", "range", "print", "return", "def", "class", "assert", "lambda",
        "factor", "integrate", "expand", "solve", "enumerate", "isinstance", "zip", "continue", "break",
        "while", "yield", "raise", "except", "finally", "async", "await", "False", "True", "None", "append"]
    private static let sage = ["matrix", "Matrix", "PolynomialRing", "PowerSeriesRing", "SymmetricGroup",
        "AlternatingGroup", "PermutationGroup", "CyclicPermutationGroup", "DihedralGroup", "FiniteField",
        "Integers", "VectorSpace", "vector", "identity_matrix", "factorial", "divisors", "graphs", "Integer"]
    private static let bib = ["author", "title", "journal", "year", "volume", "number", "pages", "booktitle",
        "publisher", "edition", "editor", "address", "doi", "url", "eprint", "archivePrefix", "note"]
    private static let modules = [
        "np": ["array", "asarray", "arange", "linspace", "zeros", "ones", "eye", "sqrt", "exp", "mean", "linalg", "random"],
        "sp": ["symbols", "Symbol", "Matrix", "Rational", "factor", "simplify", "diff", "integrate", "solve", "expand", "series"],
        "plt": ["plot", "show", "subplots", "figure", "xlabel", "ylabel", "title", "legend", "savefig"],
        "ax": ["plot", "scatter", "legend", "set_xlabel", "set_ylabel", "set_title", "grid"],
        "Nat": ["succ", "add_zero", "zero_add", "succ_add", "add_succ", "add_comm", "add_assoc", "mul_comm", "mul_assoc"]]

    static func words(for language: String) -> [String] {
        switch language.lowercased() {
        case "tex", "ltx", "sty", "cls", "md", "markdown", "markdown with latex": tex
        case "bib": bib
        case "lean": lean
        case "py": python
        case "sage": python + sage
        case "code": python + sage + lean
        default: []
        }
    }

    private var line: Substring { before.suffix(from: before.lastIndex(where: \.isNewline).map { before.index(after: $0) } ?? before.startIndex) }

    /// Automatic remote work is restricted to real gaps after a pause. Manual requests remain available.
    var warrantsModel: Bool {
        guard ["py", "sage", "lean", "tex", "ltx", "sty", "cls"].contains(language),
              before.utf8.count >= 20, !line.isEmpty, after.first?.isNewline ?? true else { return false }
        let current = String(line).trimmed
        guard !current.isEmpty, !current.hasPrefix("#"), !current.hasPrefix("--"),
              !current.hasPrefix("%"), !current.hasPrefix("import "), !current.hasPrefix("from ") else { return false }
        if ["py", "sage", "lean"].contains(language) {
            guard !current.contains(language == "lean" ? "--" : "#") else { return false }
            return current.contains(#/(?:\b(?:return|yield|assert|exact|by|apply|show|have)|[=(:,+\-*\/>])$/#)
        }
        return !current.contains("%") && current.count > 8 && current.contains(#/(?:[=+\-]|\\(?:implies|iff|Rightarrow)|\s(?:is|by|that|with|of))$/#)
    }

    var suffix: String? {
        guard !line.isEmpty, after.first.map({ !$0.isLetter && !$0.isNumber && $0 != "_" }) ?? true else { return nil }
        let row = String(line)
        switch language {
        case "tex", "ltx", "sty", "cls", "md", "markdown", "markdown with latex":
            return texSuffix(row)
        case "bib":
            if row.trimmed.hasPrefix("@") {
                return complete(String(row.trimmed.dropFirst()), from: ["article", "book", "inproceedings", "incollection", "misc", "phdthesis", "techreport"])
            }
            return complete(row.trimmed, from: Self.bib)
        case "py", "sage", "lean", "code":
            let lean = language == "lean"
            let mixed = language == "code"
            guard !row.contains(lean ? "--" : "#"), !(mixed && row.contains("--")),
                  !row.contains("\""), !row.contains("'") else { return nil }
            if row.contains("\\") { return mixed ? texSuffix(row) : nil }
            if lean || mixed, row.trimmed == "exact", row.hasSuffix(" "), after.first?.isNewline ?? true {
                return hypothesisTerm
            }
            if !lean, let alias = row.firstMatch(of: #/^\s*import (numpy|sympy|matplotlib\.pyplot|pandas) as ([a-z]*)$/#),
               let name = ["numpy":"np", "sympy":"sp", "matplotlib.pyplot":"plt", "pandas":"pd"][String(alias.1)] {
                return complete(String(alias.2), from: [name], minimum: 0)
            }
            if let match = row.firstMatch(of: #/(\w+)\.([A-Za-z_]\w*)$/#),
               mixed || (match.1 == "Nat") == lean, let words = Self.modules[String(match.1)] {
                return complete(String(match.2), from: words)
            }
            guard let match = row.firstMatch(of: #/([A-Za-z_]\w{2,})$/#) else { return nil }
            let prefix = String(match.1)
            let identifiers = before.dropLast(prefix.count).matches(of: #/\b[A-Za-z_]\w{2,}\b/#)
                .map { String($0.0) }.filter { $0.hasPrefix(prefix) }
            return complete(prefix, from: identifiers + Self.words(for: language), minimum: 3)
        default: return nil
        }
    }

    /// Only named hypotheses already visible in a single declaration are eligible.
    private var hypothesisTerm: String? {
        guard let proof = before.firstMatch(of: #/(?m)^[ \t]*(?:theorem|lemma|example)\s+([^\n]+?)\s*:\s*([A-Za-z]\w*(?:\s*[∧×]\s*[A-Za-z]\w*)?)\s*:=\s*by\s+exact[ \t]+\z/#) else { return nil }
        var terms: [String: String] = [:]
        for binding in proof.1.matches(of: #/\(([A-Za-z]\w*)\s*:\s*([A-Za-z]\w*)(?:\s*([∧×])\s*([A-Za-z]\w*))?\)/#) {
            let value = String(binding.1)
            let type = String(binding.2)
            if let right = binding.4 {
                terms[type] = value + ".1"
                terms[String(right)] = value + ".2"
            } else if type != "Prop", type != "Type" {
                terms[type] = value
            }
        }
        let needed = proof.2.split(whereSeparator: { $0 == "∧" || $0 == "×" }).map { String($0).trimmed }
        guard let a = terms[needed[0]] else { return nil }
        if needed.count == 1 { return a }
        guard let b = terms[needed[1]] else { return nil }
        return "⟨\(a), \(b)⟩"
    }

    private func complete(_ prefix: String, from candidates: [String], minimum: Int = 2) -> String? {
        guard prefix.count >= minimum, prefix.count <= 80 else { return nil }
        let matches = Set(candidates.filter { $0.hasPrefix(prefix) })
        guard matches.count == 1, let word = matches.first, word.count <= 120 else { return nil }
        return String(word.dropFirst(prefix.count)).nonempty
    }

    private func texSuffix(_ row: String) -> String? {
        guard !row.replacing(#/\\%/#, with: "").contains("%") else { return nil }
        let closing = after.hasPrefix("}") ? "" : "}"
        if let match = row.firstMatch(of: #/^\s*\\end\{([A-Za-z0-9*]*)$/#) {
            guard after.isEmpty || after.hasPrefix("}") || after.first?.isNewline == true else { return nil }
            var stack = [String]()
            for line in before.dropLast(row.count).split(whereSeparator: \.isNewline) {
                let code = String(line).replacing(#/\\%/#, with: "").prefix { $0 != "%" }
                for pair in code.matches(of: #/\\(begin|end)\{([A-Za-z][A-Za-z0-9*]*)\}/#) {
                    let value = String(pair.2)
                    if pair.1 == "begin" {
                        guard !["verbatim", "lstlisting", "minted", "comment"].contains(value) else { return nil }
                        stack.append(value)
                    } else if let name = stack.popLast(), name != value { return nil }
                }
            }
            guard let current = stack.last, current.hasPrefix(match.1) else { return nil }
            return (String(current.dropFirst(match.1.count)) + closing).nonempty
        }
        if let match = row.firstMatch(of: #/\\begin\{([A-Za-z*]*)$/#) {
            return complete(String(match.1), from: Self.environments, minimum: 1).map { $0 + closing }
        }
        if let match = row.firstMatch(of: #/\\(cite[pt]?|ref|eqref|autoref|[Cc]ref|namedref\{[^}]+\})(?:\[[^\]]*\]){0,2}\{([A-Za-z0-9_.*:, \t-]*)$/#) {
            let keys = match.2.split(separator: ",", omittingEmptySubsequences: false).map { String($0).trimmed }
            guard let prefix = keys.last, !match.2.hasSuffix(" ") else { return nil }
            let items = match.1.hasPrefix("cite") ? names.citations : names.labels
            let used = Set(keys.dropLast())
            let suffix = complete(prefix, from: items.filter { !used.contains($0) }, minimum: 1)
            return suffix.map { $0 + closing }
        }
        guard let command = row.firstMatch(of: #/\\([A-Za-z]+)$/#) else { return nil }
        return complete(String(command.1), from: Self.tex)
    }
}

extension Block.Role {
    var editorLanguage: String {
        switch self {
        case .equation: "tex"
        case .code: "code"
        default: "md"
        }
    }
}

extension Project {
    var completionNames: SourceCompletion.Names {
        guard language == .manuscript else { return .init() }
        return SourceCompletion.Names(files: files, references: citations)
    }
}
