import Foundation

extension Project {
    static func manuscript(title: String, body: String) -> Project {
        manuscript(formattedTitle: TeX.literal(title), body: body)
    }

    static func manuscript(formattedTitle: String, body: String) -> Project {
        let main = #"""
        \documentclass[11pt]{article}
        \input{preamble}
        \title{\#(formattedTitle)}
        \begin{document}
        \maketitle
        \input{sections/introduction}
        \end{document}
        """#
        return Project(language: .manuscript, root: "main.tex", files: [
            "main.tex": .text(main + "\n"),
            "preamble.tex": .text(preamble + "\n"),
            "sections/introduction.tex": .text(body + "\n")
        ])
    }

    private static let preamble = #"""
    \usepackage[a4paper,margin=1.9cm]{geometry}
    \usepackage[T1]{fontenc}
    \usepackage{amsmath,amssymb,amsthm,xcolor,tabularx}
    \IfFileExists{lmodern.sty}{\usepackage{lmodern}}{}
    \IfFileExists{mathtools.sty}{\usepackage{mathtools}}{}
    \IfFileExists{microtype.sty}{\usepackage{microtype}}{}
    \IfFileExists{enumitem.sty}{\usepackage{enumitem}\setlist{nosep,leftmargin=1.4em}}{}
    \IfFileExists{booktabs.sty}{\usepackage{booktabs}}{\let\toprule\hline\let\midrule\hline\let\bottomrule\hline}
    \IfFileExists{titlesec.sty}{
      \usepackage{titlesec}
      \titleformat{\section}{\large\bfseries}{\thesection.}{0.5em}{}
      \titlespacing*{\section}{0pt}{1em}{0.35em}
      \titleformat{\subsection}{\normalsize\bfseries}{\thesubsection.}{0.5em}{}
      \titlespacing*{\subsection}{0pt}{0.8em}{0.3em}
    }{}
    \IfFileExists{hyperref.sty}{\usepackage[hidelinks]{hyperref}}{}
    \providecommand{\href}[2]{#2}
    \providecommand{\hyperlink}[2]{#2}
    \providecommand{\hypertarget}[2]{#2}
    \definecolor{warnred}{HTML}{8C1D18}
    \definecolor{referenceink}{HTML}{135D58}
    \makeatletter
    \renewcommand{\maketitle}{\begingroup\centering\Large\bfseries\@title\par\endgroup\medskip}
    \makeatother
    \setlength{\emergencystretch}{2em}
    \AtBeginDocument{
      \setlength{\abovedisplayskip}{0.5em plus 2pt minus 1pt}
      \setlength{\belowdisplayskip}{0.5em plus 2pt minus 1pt}
      \setlength{\abovedisplayshortskip}{0pt plus 1pt}
      \setlength{\belowdisplayshortskip}{0.35em plus 1pt}
    }
    \IfFileExists{needspace.sty}{\usepackage{needspace}}{\newcommand{\Needspace}[1]{}}
    \AddToHook{env/question/after}{\nopagebreak[4]}
    \clubpenalty=4000
    \widowpenalty=4000
    \raggedbottom
    \newtheoremstyle{result}{0.45em}{0.45em}{\itshape}{}{\bfseries}{.}{0.5em}{}
    \newtheoremstyle{statement}{0.45em}{0.45em}{}{}{\bfseries}{.}{0.5em}{}
    \theoremstyle{result}
    \newtheorem{thm}{Theorem}[section]
    \renewcommand{\thethm}{\ifnum\value{section}>0\thesection.\fi\arabic{thm}}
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
    \newtheorem*{reasoning}{\normalfont\itshape Proof}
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

    func sourceNote(for item: Saved) -> Reference? {
        let project: Saved?
        if case .result(let result) = item.record.content, let input = result.input,
           let parent = current[input.record], parent.revision == input.revision {
            project = parent
        } else { project = item }
        guard let basis = project?.record.content.project?.basis,
              current[basis.record]?.kind == .note, available(basis) else { return nil }
        return basis
    }
}
