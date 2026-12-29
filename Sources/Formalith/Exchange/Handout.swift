import Foundation
import JavaScriptCore

struct Handout {
    private struct Token: Decodable {
        let type: String
        let tag: String
        let content: String
        let children: [Token]?
        let meta: Meta?
        let attrs: [[String]]?

        struct Meta: Decodable { let display: Bool? }
    }

    private let parse: JSValue
    private let check: JSValue

    init() throws {
        guard let context = JSContext() else { throw Problem.message("Cannot start the equation renderer.") }
        context.evaluateScript("var window = this;")
        for name in ["markdown-it.min.js", "katex.min.js", "typeset.js"] {
            guard let url = Self.script(name) else { throw Problem.message("The installed app is missing its offline math renderer.") }
            context.evaluateScript(try String(contentsOf: url, encoding: .utf8), withSourceURL: url)
            if context.exception != nil { throw Problem.message("Could not load the installed math renderer.") }
        }
        guard let parser = context.evaluateScript("(text => JSON.stringify(markdown.parse(text, {})))"),
              let validator = context.evaluateScript("((text, displayMode) => { try { katex.renderToString(text, { ...equationOptions(), displayMode, throwOnError: true }); return true; } catch { return false; } })")
        else { throw Problem.message("Cannot prepare the equation renderer.") }
        parse = parser
        check = validator
    }

    private static func script(_ name: String) -> URL? {
        if let url = Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "Math") { return url }
        #if DEBUG
        let root = (0..<4).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        let folder = name == "typeset.js" ? "Resources/Math" : "node_modules/" + (name == "katex.min.js" ? "katex" : "markdown-it") + "/dist"
        return root.appendingPathComponent(folder).appendingPathComponent(name)
        #else
        return nil
        #endif
    }

    func title(_ source: String) -> String {
        guard let tokens = try? tokens(source), tokens.map(\.type) == ["paragraph_open", "inline", "paragraph_close"],
              let line = tokens[1].children, line.allSatisfy({ $0.meta?.display != true }),
              let title = try? render(line) else { return TeX.literal(source) }
        return title
    }

    func render(_ note: Note, in state: LibraryState) throws -> String {
        let blocks = note.blocks.filter { !$0.text.trimmed.isEmpty }
        guard !blocks.isEmpty else { throw Problem.message("Write something before making a handout.") }
        var copy = ReadingCopy(in: state, format: .handout)
        let links = blocks.flatMap { $0.inlineLinks ?? [] }.filter { $0.text.hasPrefix("[[") }
        let common = links.first?.resolved.flatMap { ref in
            links.allSatisfy { $0.resolved == ref && $0.status(in: state) == .current } ? ref : nil
        }
        var parts = [String]()
        for var block in blocks {
            if let common, block.role != .code && block.role != .equation {
                for link in block.inlineLinks ?? [] where link.resolved == common && link.text.hasPrefix("[[") {
                    let prefix = block.text.trimmed.dropLast(link.text.count)
                    if block.text.trimmed.hasSuffix(link.text), prefix.contains(#/[.?!]\s+$/#) {
                        block.text = String(prefix).trimmed
                    }
                }
            }
            parts.append(try section(block, text: copy.text(block)))
        }
        let marked = copy.sources.count
        copy.include(note.sources + blocks.flatMap(\.citations) + (common.map { [$0] } ?? []))
        let labels = credits(copy.sources, marked: marked)
        if !labels.isEmpty {
            parts.append("\\medskip\\hrule\\smallskip\n\\begingroup\\footnotesize\n" + labels.joined(separator: "\n") + "\n\\endgroup")
        }
        return parts.joined(separator: "\n\n")
    }

    private func credits(_ sources: [ReadingCopy.Credit], marked: Int) -> [String] {
        var lines = [String]()
        var editions = [Reference: Int]()
        for (index, source) in sources.enumerated() {
            let number = index < marked ? "\\hypertarget{reading-\(index + 1)}{[\(index + 1)]}~" : ""
            guard let page = source.page else {
                lines.append(number + TeX.literal(source.label))
                continue
            }
            let part = number + "p.~" + TeX.literal(page.location)
            let edition = page.edition
            if let line = editions[edition] {
                lines[line] += "\\quad " + part
            } else {
                editions[edition] = lines.count
                lines.append(TeX.literal(page.title) + "\\quad " + part)
            }
        }
        return lines.map { "\\noindent " + $0 + "\\par" }
    }

    private func tokens(_ body: String) throws -> [Token] {
        guard let result = parse.call(withArguments: [body])?.toString(),
              let tokens = try? JSONDecoder().decode([Token].self, from: result.utf8Data) else {
            throw Problem.message("Check the Markdown in this section before making a handout.")
        }
        return tokens
    }

    private func section(_ block: Block, text: String) throws -> String {
        if block.role == .code { return code(text) }
        if block.role == .equation { return try math(text.trimmed, display: true) }
        var body = text.trimmed
        let prefix = block.role.rawValue
        if block.hasPrintedRole {
            for form in ["**\(prefix).**", "**\(prefix):**", "\(prefix).", "\(prefix):"] where body.hasPrefix(form) {
                body = String(body.dropFirst(form.count)).trimmed
                break
            }
        }
        let formatted = try render(tokens(body)).trimmed
        switch block.role {
        case .heading: return "\\Needspace{6\\baselineskip}\\section{\(formatted)}"
        case .paragraph: return formatted
        case .proof where body.hasPrefix("Proof of ") || body.hasPrefix("Proof that "): return formatted
        default:
            let name = block.role == .proof ? "reasoning" : prefix.lowercased()
            return "\\begin{\(name)}\n\(formatted)\n\\end{\(name)}"
        }
    }

    private func math(_ text: String, display: Bool) throws -> String {
        guard !text.contains("^^"), !text.contains(#/\\(?:def|gdef|let|newcommand|renewcommand|providecommand|input|include|write|read|catcode|end\s*\{document\})/#),
              check.call(withArguments: [text, display])?.toBool() == true else {
            throw Problem.message("Check this equation before making a handout: " + text.clipped(96))
        }
        return display ? "\\[\n\(text)\n\\]" : "\\(\(text)\\)"
    }

    private func code(_ value: String) -> String {
        let lines = value.split(separator: "\n", omittingEmptySubsequences: false).map {
            "\\noindent " + TeX.literal(String($0)).replacingOccurrences(of: " ", with: "~") + "\\strut\\par"
        }
        return "\\begingroup\\small\\ttfamily\n" + lines.joined(separator: "\n") + "\n\\endgroup"
    }

    private func render(_ tokens: [Token]) throws -> String {
        var output = ""
        var cell = 0
        for (index, token) in tokens.enumerated() {
            switch token.type {
            case "inline": output += try render(token.children ?? [])
            case "text": output += TeX.literal(token.content)
            case "formalith_math":
                let display = token.meta?.display == true
                output += try math(token.content.trimmed, display: display) + (display ? "\n" : "")
            case "paragraph_close", "heading_close": output += token.type == "heading_close" ? "}\n\n" : "\n\n"
            case "heading_open": output += token.tag == "h1" || token.tag == "h2" ? "\\section{" : "\\subsection{"
            case "softbreak": output += "\n"
            case "hardbreak": output += "\\\\\n"
            case "strong_open": output += "\\textbf{"
            case "em_open": output += "\\emph{"
            case "em_close", "strong_close", "link_close": output += "}"
            case "link_open":
                let href = token.attrs?.first(where: { $0.first == "href" })?.last ?? ""
                if href.wholeMatch(of: #/#reading-\d+/#) != nil {
                    output += "\\hyperlink{\(href.dropFirst())}{\\color{referenceink}\\scriptsize "
                } else if href.hasPrefix("https://") || href.hasPrefix("http://") {
                    output += "\\href{\(TeX.literal(href))}{"
                } else { output += "{" }
            case "code_inline": output += "\\texttt{\(TeX.literal(token.content))}"
            case "fence", "code_block": output += code(token.content) + "\n"
            case "blockquote_open": output += "\\begin{quote}\n"
            case "blockquote_close": output += "\\end{quote}\n"
            case "bullet_list_open": output += "\\begin{itemize}\n"
            case "bullet_list_close": output += "\\end{itemize}\n"
            case "ordered_list_open":
                let start = token.attrs?.first(where: { $0.first == "start" })?.last.flatMap(Int.init)
                output += "\\begin{enumerate}" + (start.map { "[start=\($0)]" } ?? "") + "\n"
            case "ordered_list_close": output += "\\end{enumerate}\n"
            case "list_item_open": output += "\\item "
            case "hr": output += "\\medskip\\hrule\\medskip\n"
            case "table_open":
                let count = tokens[(index + 1)...].prefix { $0.type != "tr_close" }.filter { $0.type == "th_open" }.count
                output += "\\par\\smallskip\\noindent\\begin{tabularx}{\\linewidth}{@{}*{\(count)}{>{\\raggedright\\arraybackslash}X}@{}}\n\\toprule\n"
            case "thead_close": output += "\\midrule\n"
            case "tr_open": cell = 0
            case "th_open", "td_open":
                if cell > 0 { output += " & " }
                cell += 1
                if token.type == "th_open" { output += "\\bfseries " }
            case "tr_close": output += " \\\\\n"
            case "table_close": output += "\\bottomrule\n\\end{tabularx}\\par\\smallskip\n"
            case "paragraph_open", "list_item_close", "thead_open", "tbody_open", "tbody_close", "th_close", "td_close": break
            default: throw Problem.message("The handout cannot reproduce this formatting yet: " + token.type)
            }
        }
        return output
    }
}
