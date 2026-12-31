import Foundation

extension Kind {
    var projectLanguage: Project.Kind? {
        switch self {
        case .manuscript: .manuscript
        case .python: .script
        case .sage: .sage
        case .notebook: .notebook
        case .lean: .lean
        default: nil
        }
    }
}

extension Project.Kind {
    static func language(forExtension ext: String) -> Self? {
        switch ext.lowercased() {
        case "tex", "ltx": .manuscript
        case "py": .script
        case "ipynb": .notebook
        case "lean": .lean
        case "sage": .sage
        default: nil
        }
    }

    var starters: [ProjectTemplate] {
        switch self {
        case .manuscript: [.formalith, .ams, .elsevier, .ieee, .blank]
        case .script: [.factor, .linear, .plot, .blank]
        case .sage: [.permutations, .field, .matrix, .blank]
        case .lean: [.real, .induction, .logic, .blank]
        case .notebook: [.investigation, .sequence, .blank]
        }
    }
}

enum ProjectTemplate: String, Identifiable, Sendable {
    case formalith, ams, elsevier, ieee, blank
    case factor, linear, plot, permutations, field, matrix, real, induction, logic, investigation, sequence
    case section, lemma, abstract, bibliography

    var id: String { rawValue }

    var name: String {
        switch self {
        case .formalith: "Formalith research paper"
        case .ams: "AMS article"
        case .elsevier: "Elsevier preprint"
        case .ieee: "IEEE journal"
        case .blank: "Blank"
        case .factor: "Factor a polynomial"
        case .linear: "Solve a linear system"
        case .plot: "Plot a function"
        case .permutations: "Permutation group"
        case .field: "Finite field"
        case .matrix: "Matrix over the rationals"
        case .real: "First proof with Mathlib"
        case .induction: "Induction on ℕ"
        case .logic: "Propositional logic"
        case .investigation: "Guided computation"
        case .sequence: "Explore a sequence"
        case .section: "Section"
        case .lemma: "Lemma and proof"
        case .abstract: "Abstract"
        case .bibliography: "BibTeX article"
        }
    }

    func detail(_ language: Project.Kind?) -> String {
        switch self {
        case .formalith: "The agent’s format. Linked contents, numbered results, equations and references."
        case .ams: "amsart · A compact article with numbered theorems and proofs."
        case .elsevier: "elsarticle · A single-column preprint with a front matter block."
        case .ieee: "IEEEtran · Two columns on a single page, with numbered sections."
        case .blank where language == .manuscript: "A minimal article with title, author and space to write in main.tex."
        case .blank where language == .notebook: "A Python notebook with one empty code cell."
        case .blank: "An empty source file."
        case .factor: "Introduce a symbol and factor an expression exactly with SymPy."
        case .linear: "Solve two simultaneous equations and check the result by substitution."
        case .plot: "Sample a curve with NumPy and save a Matplotlib figure."
        case .permutations: "Build a symmetric group and inspect the order of a cycle."
        case .field: "Explore addition, multiplication and inverses modulo a prime."
        case .matrix: "Compute the rank, determinant and characteristic polynomial."
        case .real: "Prove x + 0 = x over ℝ using a simplification tactic."
        case .induction: "Handle zero and the successor case for 0 + n = n."
        case .logic: "Swap two hypotheses using introduction and projection."
        case .investigation: "Start with a question in Markdown and test it in a Python cell."
        case .sequence: "Compare partial sums against a conjecture using exact fractions."
        case .section: "A heading with a label for cross-references."
        case .lemma: "A named statement, label and proof environment."
        case .abstract: "An abstract environment for a file included before the title in amsart."
        case .bibliography: "An empty reference with the standard article fields."
        }
    }

    static func options(for path: String) -> [Self] {
        let ext = (path.trimmed as NSString).pathExtension.lowercased()
        if ext == "bib" { return [.bibliography, .blank] }
        guard let language = Project.Kind.language(forExtension: ext) else { return [.blank] }
        if language == .manuscript { return [.section, .lemma, .abstract, .blank] }
        return language.starters
    }

    func make(_ language: Project.Kind, title: String, author: String = "", abstract: String = "",
              introduction: String = "") throws -> Project {
        guard language.starters.contains(self) else {
            throw Problem.message("Choose a \(language.rawValue) template.")
        }
        if language == .manuscript {
            if self == .formalith {
                return Project.newPaper(title: title, author: author, abstract: abstract, introduction: introduction)
            }
            return try article(title: title, author: author, abstract: abstract, introduction: introduction)
        }
        var project = Project.starter(language, title: title)
        if [.real, .factor, .permutations, .investigation].contains(self) { return project }
        let code: String
        switch self {
        case .blank:
            project.declaration = ""
            project.proofTarget = nil
            code = language == .notebook ? Self.notebook("") : ""
        case .logic:
            project.declaration = "swap_hypotheses"
            project.proofTarget = "∀ P Q : Prop, P ∧ Q → Q ∧ P"
            code = """
            theorem swap_hypotheses (P Q : Prop) : P ∧ Q → Q ∧ P := by
              intro h
              exact ⟨h.2, h.1⟩

            """
        case .induction:
            project.declaration = "zero_plus"
            project.proofTarget = "∀ n : Nat, 0 + n = n"
            code = """
            theorem zero_plus (n : Nat) : 0 + n = n := by
              induction n with
              | zero => rfl
              | succ n ih => exact congrArg Nat.succ ih

            """
        case .linear:
            code = """
            import sympy as sp

            A = sp.Matrix([[2, 1], [1, -1]])
            b = sp.Matrix([7, 2])
            x = A.LUsolve(b)
            assert A * x == b
            print(x)

            """
        case .plot:
            code = """
            import matplotlib.pyplot as plt
            import numpy as np

            x = np.linspace(-3, 3, 301)
            fig, ax = plt.subplots()
            ax.plot(x, x**3 - 3*x, label="x³ − 3x")
            ax.set(xlabel="x", ylabel="f(x)")
            ax.legend()
            fig.savefig("curve.png", bbox_inches="tight")

            """
        case .field:
            code = """
            F = GF(7)
            a, b = F(3), F(5)
            print(a + b, a * b, a^(-1))
            assert a * a^(-1) == F.one()

            """
        case .matrix:
            code = """
            A = matrix(QQ, [[1, 2], [3, 4]])
            print(A.rank(), A.det())
            print(A.charpoly('t'))

            """
        case .sequence:
            code = Self.notebook(#"from fractions import Fraction\n\ns = Fraction(0)\nfor n in range(1, 9):\n    s += Fraction(1, 2**n)\n    print(n, s)\n    assert s == 1 - Fraction(1, 2**n)"#,
                                 question: #"## Geometric sums\n\nWhat fraction of one is left after $n$ terms of $1/2 + 1/4 + \\cdots$?"#)
        default: throw Problem.message("Choose a supported starter for this project.")
        }
        project.files[project.root] = .text(code)
        return project
    }

    private func article(title: String, author: String, abstract: String, introduction: String) throws -> Project {
        let header = "\\title{\(TeX.heading(title))}\n\\author{\(TeX.literal(author.trimmed))}"
        let summary = abstract.nonempty.map { "\\begin{abstract}\n" + $0 + "\n\\end{abstract}" } ?? ""
        let packages = #"""
        \usepackage{amsmath,amssymb,amsthm}
        \usepackage[hidelinks,pdfdisplaydoctitle=true,pdfpagelayout=OneColumn]{hyperref}
        """#
        let math = #"""
        \newtheorem{theorem}{Theorem}[section]
        \newtheorem{lemma}[theorem]{Lemma}
        \theoremstyle{definition}
        \newtheorem{definition}[theorem]{Definition}
        \newtheorem{example}[theorem]{Example}
        \newcommand{\namedref}[2]{\hyperref[#2]{#1~\ref*{#2}}}
        """#
        let start: [String]
        switch self {
        case .blank:
            start = [#"\documentclass[11pt]{article}"#, packages, header, #"\date{}"#,
                     #"\begin{document}"#, #"\maketitle"#, summary]
        case .ams:
            start = [#"\documentclass[11pt,oneside]{amsart}"#, packages, math, header, #"\date{}"#,
                     #"\begin{document}"#, summary, #"\maketitle"#]
        case .ieee:
            start = [#"\documentclass[journal]{IEEEtran}"#, packages, math,
                     #"\begin{document}"#, header, #"\maketitle"#, summary]
        case .elsevier:
            start = [#"\documentclass[preprint,12pt]{elsarticle}"#, #"\usepackage{lmodern}"#, packages, math,
                     #"\begin{document}"#, #"\begin{frontmatter}"#, header, summary, #"\end{frontmatter}"#]
        default: throw Problem.message("Select a paper format.")
        }
        let body = introduction.hasPrefix(#"\section"#) ? introduction :
            "\\section{Introduction}\n" + (introduction.nonempty ?? "% Write here.")
        let main = start.filter { !$0.isEmpty }.joined(separator: "\n") + "\n\n" + body + "\n\n\\end{document}\n"
        return Project(language: .manuscript, root: "main.tex", files: ["main.tex": .text(main)])
    }

    private static func notebook(_ source: String, question: String? = nil) -> String {
        let first = question.map { #"{"cell_type":"markdown","id":"question","metadata":{},"source":"\#($0)"},"# } ?? ""
        return #"{"cells":[\#(first){"cell_type":"code","id":"experiment","metadata":{},"execution_count":null,"outputs":[],"source":"\#(source)"}],"metadata":{"kernelspec":{"name":"python3","display_name":"Python 3","language":"python"}},"nbformat":4,"nbformat_minor":5}"# + "\n"
    }

    static func newFile(at path: String, selection: Self?) throws -> String {
        let choices = options(for: path)
        let choice = selection.flatMap { choices.contains($0) ? $0 : nil } ?? choices[0]
        return try choice.fileContents(at: path)
    }

    func fileContents(at path: String) throws -> String {
        guard Self.options(for: path).contains(self) else { throw Problem.message("Choose a template for this file type.") }
        let file = (path as NSString).lastPathComponent
        let base = (file as NSString).deletingPathExtension
        let key = base.lowercased().replacing(#/[^a-z0-9]+/#, with: "-")
        switch self {
        case .section: return "\\section{\(TeX.literal(base))}\\label{sec:\(key)}\n\n"
        case .lemma: return "\\begin{lemma}\\label{lem:\(key)}\n\n\\end{lemma}\n\n\\begin{proof}\n\n\\end{proof}\n"
        case .abstract: return "\\begin{abstract}\n\n\\end{abstract}\n"
        case .bibliography: return "@article{\(key),\n  author = {},\n  title = {},\n  journal = {},\n  year = {}\n}\n"
        case .blank where (file as NSString).pathExtension.lowercased() != "ipynb": return ""
        default:
            guard let language = Project.Kind.language(forExtension: (file as NSString).pathExtension) else {
                throw Problem.message("Choose a supported file extension.")
            }
            let project = try make(language, title: base)
            return project.files[project.root]?.text ?? ""
        }
    }
}
