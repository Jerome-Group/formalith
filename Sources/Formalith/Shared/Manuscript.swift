import Foundation

extension Project {
    static func newPaper(title: String, author: String = "", abstract: String = "", introduction: String = "") -> Project {
        manuscript(formattedTitle: TeX.heading(title), author: author, abstract: abstract.nonempty,
                   body: introduction.nonempty ?? #"\section{Introduction}"#)
    }

    var writingFile: String {
        let path = "sections/introduction.tex"
        guard language == .manuscript, files[path]?.text != nil,
              files[root]?.text?.contains(#"\input{sections/introduction}"#) == true else { return root }
        return path
    }

    static func manuscript(formattedTitle: String, author: String = "", abstract: String? = nil, body: String) -> Project {
        let main = #"""
        \documentclass[11pt,a4paper,oneside]{amsart}
        \input{preamble}
        \title{\#(formattedTitle)}
        \author{\#(TeX.literal(author.trimmed))}
        \begin{document}
        \input{sections/abstract}
        \maketitle
        \tableofcontents
        \input{sections/introduction}
        \end{document}
        """#
        let summary = abstract.map { "\\begin{abstract}\n" + $0 + "\n\\end{abstract}\n" } ?? ""
        let headed = body.contains(#/^\s*(?:\\Needspace\{[^}]+\}\s*)?\\section\s*\{/#)
        let text = headed ? body : "\\section{Introduction}\n" + body
        return Project(language: .manuscript, root: "main.tex", files: [
            "main.tex": .text(main + "\n"),
            "preamble.tex": .text(preamble + "\n"),
            "sections/abstract.tex": .text(summary),
            "sections/introduction.tex": .text(text + "\n")
        ])
    }

    private static let preamble = #"""
    \ifdefined\pdfinfoomitdate\pdfinfoomitdate=1\fi
    \ifdefined\pdftrailerid\pdftrailerid{}\fi
    \ifdefined\pdfsuppressptexinfo\pdfsuppressptexinfo=15\fi
    \usepackage[left=34mm,right=34mm,top=24mm,bottom=29mm,headheight=15pt]{geometry}
    \usepackage[T1]{fontenc}
    \usepackage{lmodern,amssymb,graphicx,xcolor,tabularx,booktabs}
    \usepackage{mathtools,microtype,enumitem,needspace}
    \definecolor{warnred}{HTML}{8C1D18}
    \definecolor{referenceink}{HTML}{145D58}
    \usepackage[pdfusetitle,pdfdisplaydoctitle=true,pdfpagelayout=OneColumn,
      bookmarksnumbered=true,linktoc=all,colorlinks=true,allcolors=referenceink]{hyperref}
    \newcommand{\namedref}[2]{\hyperref[#2]{#1~\ref*{#2}}}
    \pagestyle{plain}
    \date{}
    \setcounter{tocdepth}{1}
    \numberwithin{equation}{section}
    \setlist{topsep=.5em,itemsep=.25em,parsep=0pt,leftmargin=1.8em}
    \setlength{\parindent}{1.4em}
    \setlength{\parskip}{2pt plus 1pt}
    \setlength{\emergencystretch}{2em}
    \linespread{1.075}
    \renewcommand{\arraystretch}{1.14}
    \AddToHook{env/question/after}{\nopagebreak[4]}
    \clubpenalty=8000
    \widowpenalty=8000
    \displaywidowpenalty=8000
    \raggedbottom
    \newtheoremstyle{result}{.85em}{.6em}{\itshape}{}{\bfseries}{.}{.55em}{}
    \newtheoremstyle{statement}{.85em}{.6em}{}{}{\bfseries}{.}{.55em}{}
    \theoremstyle{result}
    \newtheorem{thm}{Theorem}[section]
    \renewcommand{\thethm}{\ifnum\value{section}>0 \thesection.\fi\arabic{thm}}
    \newtheorem{theorem}[thm]{Theorem}
    \newtheorem{prop}[thm]{Proposition}
    \newtheorem{proposition}[thm]{Proposition}
    \newtheorem{lemma}[thm]{Lemma}
    \newtheorem{corollary}[thm]{Corollary}
    \theoremstyle{statement}
    \newtheorem{defn}[thm]{Definition}
    \newtheorem{definition}[thm]{Definition}
    \newtheorem{example}[thm]{Example}
    \newtheorem{remark}[thm]{Remark}
    \newtheorem{assumption}[thm]{Assumption}
    \newtheorem{observation}[thm]{Observation}
    \newtheorem{notation}[thm]{Notation}
    \newtheorem{question}{Question}
    \newtheorem*{warning}{\textcolor{warnred}{Warning}}
    \newtheorem*{solution}{Solution}
    \newenvironment{reasoning}{\begin{proof}}{\end{proof}}
    \newenvironment{checkyourself}{\par\medskip\noindent\textbf{Check yourself.}\begin{enumerate}}{\end{enumerate}}
    \providecommand{\R}{\mathbb{R}}
    \providecommand{\C}{\mathbb{C}}
    \providecommand{\Z}{\mathbb{Z}}
    \providecommand{\Q}{\mathbb{Q}}
    \providecommand{\N}{\mathbb{N}}
    \providecommand{\F}{\mathbb{F}}
    """#
}

enum TeX {
    private static let escapes: [Character: String] = [
        "\\": #"\textbackslash{}"#, "{": #"\{"#, "}": #"\}"#, "&": #"\&"#,
        "$": #"\$"#, "%": #"\%"#, "#": "\\#", "_": #"\_"#,
        "~": #"\textasciitilde{}"#, "^": #"\textasciicircum{}"#, "\n": " ", "\r": " ", "\u{a0}": "~"
    ]

    private static let symbols: [Character: String] = [
        "≤": "le", "≥": "ge", "≠": "ne", "≈": "approx", "≡": "equiv", "∞": "infty",
        "∀": "forall", "∃": "exists", "∅": "emptyset", "∈": "in", "∉": "notin",
        "⊂": "subset", "⊆": "subseteq", "∪": "cup", "∩": "cap", "∑": "sum", "∏": "prod",
        "→": "to", "↦": "mapsto", "⇒": "Rightarrow", "⇔": "Leftrightarrow", "×": "times",
        "ℝ": "R", "ℂ": "C", "ℤ": "Z", "ℚ": "Q", "ℕ": "N", "𝔽": "F",
        "α": "alpha", "β": "beta", "γ": "gamma", "δ": "delta", "ε": "varepsilon", "ζ": "zeta",
        "η": "eta", "θ": "theta", "ι": "iota", "κ": "kappa", "λ": "lambda", "μ": "mu",
        "ν": "nu", "ξ": "xi", "π": "pi", "ρ": "rho", "σ": "sigma", "τ": "tau", "υ": "upsilon",
        "φ": "varphi", "ϕ": "phi", "χ": "chi", "ψ": "psi", "ω": "omega",
        "Γ": "Gamma", "Δ": "Delta", "Θ": "Theta", "Λ": "Lambda", "Ξ": "Xi", "Π": "Pi",
        "Σ": "Sigma", "Υ": "Upsilon", "Φ": "Phi", "Ψ": "Psi", "Ω": "Omega"
    ]

    static let inlineSymbols = Dictionary(uniqueKeysWithValues: symbols.map { ($0.value, String($0.key)) })

    static func heading(_ title: String) -> String {
        let pieces = title.matches(of: #/\$([^\s$](?:[^$\n]*[^\s$])?)\$|\\\(([^\n]+?)\\\)|\b([A-Za-z]|\d+)\^([+-]?\d+)([+-]\d+)?\b/#)
        var result = ""
        var cursor = title.startIndex
        for piece in pieces {
            result += literal(String(title[cursor..<piece.range.lowerBound]))
            cursor = piece.range.upperBound
            if let value = piece.1 ?? piece.2 {
                let math = String(value)
                if !validHeadingMath(math) {
                    result += literal(String(piece.0))
                } else {
                    result += "\\(\(math)\\)"
                }
            } else if let base = piece.3, let power = piece.4,
                      !title[..<piece.range.lowerBound].reversed().prefix(while: { !$0.isWhitespace }).contains("/"),
                      !title[cursor...].contains(#/^\.[a-zA-Z]/#) {
                result += "\\(\(base)^{\(power)}\(piece.5 ?? "")\\)"
            } else {
                result += literal(String(piece.0))
            }
        }
        return result + literal(String(title[cursor...]))
    }

    private static func validHeadingMath(_ math: String) -> Bool {
        let allowed = ["mathbb", "mathcal", "mathrm", "mathbf", "mathit", "operatorname", "text",
                       "frac", "tfrac", "dfrac", "sqrt", "overline", "bar", "hat", "binom", "circ",
                       "cdot", "times", "otimes", "oplus", "cong", "leq", "geq", "neq", "mid",
                       "lim", "sup", "inf", "log", "exp", "cos", "sin", "int", "left", "right", "langle", "rangle"]
        guard !math.contains(#/[#%&$]|\\(?:[^A-Za-z ,;!:{}|]|$)|\^\^/#),
              math.matches(of: #/\\([A-Za-z]+)/#).allSatisfy({
                  let command = String($0.1)
                  return inlineSymbols[command] != nil || allowed.contains(command)
              }) else { return false }
        var depth = 0
        for symbol in math.replacing(#/\\[{}]/#, with: "") {
            if symbol == "{" { depth += 1 }
            if symbol == "}" { depth -= 1 }
            if depth < 0 { return false }
        }
        return depth == 0
    }

    static func literal(_ text: String) -> String {
        text.map { symbol in
            if let command = symbols[symbol] { return "\\ensuremath{\\\(command)}" }
            return escapes[symbol] ?? String(symbol)
        }.joined()
    }
}

extension ResultRecord {
    var builtPDF: String? { state == .completed ? files["manuscript.pdf"] : nil }
}

extension LibraryState {
    func manuscriptPDF(for item: Saved) -> String? {
        guard item.kind == .manuscript else { return nil }
        return results(for: item.id).first { saved, result in
            result.input?.revision == item.revision && result.builtPDF != nil &&
                conflicts[saved.id] == nil && waiting[saved.id] == nil
        }?.1.builtPDF
    }

    func readingPDF(for item: Saved, at anchor: Reference?) -> String? {
        if let anchor, !item.contains(anchor) { return nil }
        if let source = item.record.content.source, source.isPDF { return source.original }
        guard anchor?.file == nil, anchor?.line == nil, anchor?.block == nil,
              anchor?.quote.nonempty == nil, conflicts[item.id] == nil, waiting[item.id] == nil,
              current[item.id]?.revision == item.revision else { return nil }
        if case .result(let run) = item.record.content {
            guard let input = run.input, let project = current[input.record], project.kind == .manuscript,
                  project.revision == input.revision, conflicts[input.record] == nil, waiting[input.record] == nil else { return nil }
            return run.builtPDF
        }
        return manuscriptPDF(for: item)
    }

    func readingList(_ items: [Saved]) -> [Saved] {
        let projects = Set(items.lazy.filter { $0.kind == .manuscript }.map(\.id))
        guard !projects.isEmpty else { return items }
        var previews = [UUID: String]()
        return items.filter { item in
            guard case .result(let result) = item.record.content, let input = result.input,
                  projects.contains(input.record), let project = current[input.record], project.title == item.title,
                  let pdf = readingPDF(for: item, at: nil) else { return true }
            if previews[project.id] == nil { previews[project.id] = readingPDF(for: project, at: nil) }
            return pdf != previews[project.id]
        }
    }

    private func manuscript(for item: Saved) -> Project? {
        let manuscript: Saved
        if case .result(let result) = item.record.content {
            guard let input = result.input, let parent = current[input.record],
                  parent.revision == input.revision else { return nil }
            manuscript = parent
        } else { manuscript = item }
        return manuscript.kind == .manuscript ? manuscript.record.content.project : nil
    }

    func paperLinks(for item: Saved) -> [Reference] {
        guard let project = manuscript(for: item) else { return [] }
        let links = [project.basis].compactMap { $0 } + (project.paperReadings ?? []) + project.citations.map(\.current)
        var seen = Set<Reference>()
        return links.filter { available($0) && seen.insert($0).inserted }
    }

    func sourceNote(for item: Saved) -> Reference? {
        guard let basis = manuscript(for: item)?.basis,
              current[basis.record]?.kind == .note, available(basis) else { return nil }
        return basis
    }
}
