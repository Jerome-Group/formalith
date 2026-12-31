import Foundation
import Providers
import XCTest
@testable import Formalith

final class InsertionTests: XCTestCase {
    private func request(_ text: String, _ language: String = "tex", id: UUID = UUID(), revision: String = "saved") throws -> InsertionRequest {
        let halves = text.components(separatedBy: "¦")
        let name = "Project." + language
        let project = Project(language: .manuscript, root: name, files: [name: .text(halves.joined())])
        let item = Saved(record: Record(id: id, title: name, content: .project(project)), revision: revision, date: Date(), author: "You")
        return try InsertionRequest(item: item, file: name, block: nil, offset: halves[0].utf16.count)
    }

    func testNoteCodeUsesLocalCompletionsWithoutTreatingProseAsSource() async throws {
        func query(_ text: String, role: Block.Role = .code) throws -> InsertionRequest {
            let block = Block(role: role, text: text)
            let note = Record(title: "Program", content: .note(Note(blocks: [block])))
            let saved = Saved(record: note, revision: "base", date: Date(), author: "You")
            return try InsertionRequest(item: saved, file: nil, block: block.id, offset: text.utf16.count)
        }
        for (fragment, suffix) in [("import numpy as ", "np"), ("G = SymmetricGro", "up"), ("theo", "rem"),
                                   ("Nat.add_com", "m"), ("sp.sym", "bols"), ("\\frac{1}{\\sqr", "t")] {
            let request = try query(fragment)
            let local = try XCTUnwrap(request.localText, fragment)
            XCTAssertEqual(local, suffix)
            let result = try await request.complete(options: AgentOptions(), workspace: UUID(), timeout: .zero)
            XCTAssertNil(result.execution)
            XCTAssertEqual(result.usage.requests, 0)
        }
        for fragment in ["-- theo", "# pri", "exac = 1\nexa", "print('theo"] {
            XCTAssertNil(try query(fragment).localText, fragment)
        }
        XCTAssertNil(try query("theo", role: .paragraph).localText)
        XCTAssertEqual(try query("\\begin{theor", role: .equation).localText, "em}")
        XCTAssertFalse(SourceCompletion(language: "code", before: "def triangle(n):\n    return ", after: "").warrantsModel)
    }

    func testOnlyCompleteAnUnambiguousEnvironmentLocally() async throws {
        let ending = try request("\\begin{lemma}\n% \\begin{align}\n\\begin{equation*}x=y\\end{equation*}\n\\end{lem¦}\n")
        XCTAssertEqual(ending.localText, "ma")
        XCTAssertEqual(try request("\\begin{align*}\n x &= 1\n\\end{al¦\n").localText, "ign*}")
        XCTAssertNil(try request("\\begin{lemma}\n\\end{pr¦}").localText)
        XCTAssertNil(try request("\\begin{lemma}\n% \\end{lem¦}").localText)
        XCTAssertNil(try request("\\begin{lemma}\n\\end{lem¦ma}").localText)
        XCTAssertNil(try request("\\begin{lemma}\n\\end{lem¦}", "py").localText)
        let result = try await ending.complete(options: AgentOptions(), workspace: UUID(), timeout: .zero)
        XCTAssertEqual(result.text, "ma")
        XCTAssertNil(result.execution)
        XCTAssertEqual(result.usage.requests, 0)
        XCTAssertNil(result.reportedTokens)
    }

    func testEveryLanguageCompletesLocallyAndModelWorkHasUsefulTriggers() async throws {
        for (language, source, tail) in [
            ("py", "import numpy as ¦", "np"), ("py", "import sympy as sp\nx = sp.sym¦", "bols"),
            ("py", "group_order = 3\nprint(group_o¦)", "rder"),
            ("sage", "G = SymmetricGro¦", "up"), ("lean", "theo¦", "rem"), ("lean", "  indu¦", "ction"),
            ("lean", "theorem join (U V : Prop) (a : U) (b : V) : U ∧ V := by\n  exact ¦", "⟨a, b⟩"),
            ("lean", "theorem swap (P Q : Prop) (h : P ∧ Q) : Q ∧ P := by\n  exact ¦", "⟨h.2, h.1⟩"),
            ("tex", "\\begin{theor¦", "em}"), ("ltx", "\\sq¦", "rt"), ("md", "Area $\\fra¦$", "c"),
            ("bib", "@art¦", "icle"), ("bib", "  journa¦", "l")
        ] {
            let query = try request(source, language)
            let result = try await query.complete(options: AgentOptions(), workspace: UUID(), timeout: .zero)
            XCTAssertEqual(result.text, tail, source)
            XCTAssertNil(result.execution)
            XCTAssertEqual(result.usage.requests, 0)
        }
        for (language, source) in [("lean", "theorem test (A : Prop) : A := by\n  exact ¦"),
                                   ("py", "print('retur¦')"), ("py", "# writ¦"),
                                   ("py", "diff_x = 1\ndiff_y = 2\ndiff_¦"), ("sage", "Symmet¦ricGroup"),
                                   ("md", "Edit ord¦"), ("bib", "chapter = {author¦}")] {
            XCTAssertNil(try request(source, language).localText, source)
        }
        func warrants(_ text: String) -> Bool {
            SourceCompletion(language: "py", before: text, after: "").warrantsModel
        }
        XCTAssertFalse(warrants("def triangular(n):\n    ret"))
        XCTAssertFalse(warrants("def triangular(n):\n    # return "))
        XCTAssertFalse(warrants("def triangular(n):\n    "))
        XCTAssertTrue(warrants("def triangular(n):\n    return "))
        let missing = try request("theorem test : True := by\n  exact ¦", "lean")
        for unsafe in ["sorry", "h.2, h.1"] {
            XCTAssertThrowsError(try missing.decode("{\"insert\":\"\(unsafe)\"}"))
        }
    }

    func testCompletionFromLongManuscript() {
        let text = String(repeating: "Conjugating a cycle replaces each term by its image. ", count: 1_000)
        let files = Dictionary(uniqueKeysWithValues: (0..<6).map { index in
            ("chapter\(index).tex", FileValue.text(text + "\\label{sec:\(index):main}"))
        })
        let project = Project(language: .manuscript, root: "chapter0.tex", files: files)
        let commands = SourceCompletion(language: "tex", before: #"\fra"#, after: "", names: project.completionNames)
        XCTAssertEqual(commands.suffix, "c")
        let labels = SourceCompletion(language: "tex", before: #"\ref{sec:1"#, after: "", names: project.completionNames)
        XCTAssertEqual(labels.suffix, ":main}")
    }

    func testCompletionSkipsCommentsAndHandlesCitationLists() {
        let project = Project(language: .manuscript, root: "main.tex", files: [
            "main.tex": .text(#"""
            % \label{lem:maps}
            \label{lem:map} % \label{lem:mapping}
            Ten\% \label{lem:bounds}
            """#),
            "refs.bib": .text("""
            % @article{lem:groups, year = {2010}}
            @Article{lem:group, year = {2011}}
            @book (first, title = {A})
            """)
        ])
        func offer(_ before: String) -> String? {
            SourceCompletion(language: "tex", before: before, after: "}", names: project.completionNames).suffix
        }
        XCTAssertEqual(offer(#"\namedref{Lemma}{lem:ma"#), "p")
        XCTAssertEqual(offer(#"\cref{lem:bou"#), "nds")
        XCTAssertEqual(offer(#"\cite[p. 8]{first, lem:g"#), "roup")
        XCTAssertEqual(offer(#"\cite{fi"#), "rst")
        XCTAssertNil(offer(#"\cite{lem:group, lem:gr"#))
    }

    func testCitationsAndLabelsStayInSeparateNamespaces() throws {
        let project = Project(language: .manuscript, root: "main.tex", files: [
            "main.tex": .text(#"\label{lem:map}"#),
            "refs.bib": .text("@article{lem:group,\n title = {Groups}\n}")
        ])
        let names = project.completionNames
        func offer(_ before: String) -> String? {
            SourceCompletion(language: "tex", before: before, after: "}", names: names).suffix
        }
        XCTAssertEqual(offer(#"\cite{lem:"#), "group")
        XCTAssertEqual(offer(#"\namedref{Lemma}{lem:"#), "map")
        XCTAssertNil(offer(#"\ref{lem:g"#))
        XCTAssertNil(offer(#"\cite{lem:m"#))
    }

    func testNotebookRequestContainsOnlyTheChosenCellAndCacheKeysDistinguishCells() async throws {
        let json = #"{"nbformat":4,"cells":[{"cell_type":"code","source":"ret","outputs":[{"text":"HIDDEN OUTPUT"}]},{"cell_type":"markdown","source":"OTHER CELL"}]}"#
        let name = "main.ipynb"
        let project = Project(language: .notebook, root: name, files: [name: .text(json)])
        let item = Saved(record: Record(title: name, content: .project(project)), revision: "saved", date: Date(), author: "You")
        func query(_ index: Int?) throws -> InsertionRequest {
            try InsertionRequest(item: item, file: name, block: nil, offset: 3, cell: index)
        }
        XCTAssertThrowsError(try query(nil))
        XCTAssertThrowsError(try query(2))
        let code = try query(0)
        XCTAssertEqual(code.modelExcerpt, "py\nret⟨gap⟩")
        XCTAssertEqual(try query(1).language, "md")
        let workspace = UUID()
        let options = AgentOptions()
        let insertion = try await code.complete(options: options, workspace: workspace, timeout: .zero)
        XCTAssertEqual(insertion.text, "urn")
        let memo = RecentInsertion(insertion, workspace: workspace, options: options)
        XCTAssertNil(memo.lookup(try query(1), workspace: workspace, options: options))
    }

    func testDoNotDuplicateTheCursorSurroundingsOrTrimCodeIndentation() throws {
        let formula = try request("The number of lines is $¦$.")
        XCTAssertEqual(try formula.decode(#"{"insert":"$4$"}"#), "4")
        XCTAssertEqual(try formula.decode(#"{"insert":"\\frac{8}{2}=4"}"#), #"\frac{8}{2}=4"#)
        let python = try request("def f(q):\n    return ¦\n", "py")
        XCTAssertEqual(try python.decode(#"{"insert":"return q + 1"}"#), "q + 1")
        let body = try request("def f(q):\n¦", "py")
        XCTAssertEqual(try body.decode(#"{"insert":"    return 1\n"}"#), "    return 1\n")
        XCTAssertThrowsError(try python.decode(#"{"insert":"3","other":"run"}"#))
        XCTAssertThrowsError(try python.decode(#"{"insert":""}"#))
        XCTAssertThrowsError(try python.decode("1\nmore text"))
    }

    func testEditorReuseStopsAtOtherDocumentsModelsRevisionsAndWorkspaces() throws {
        let gap = try request("x = ¦", "py")
        let workspace = UUID()
        let now = ContinuousClock.now
        let options = AgentOptions(suggestionsModel: "a", suggestionEffort: "low")
        let original = Insertion(target: gap.target, offset: gap.offset, text: "1", execution: nil,
                                 elapsedMilliseconds: 500, reportedTokens: 10, usage: UsageTotals(), excerptBytes: 4, requestDigest: "digest")
        let memo = RecentInsertion(original, workspace: workspace, options: options, now: now)
        func reuse(_ request: InsertionRequest, in id: UUID? = nil, using settings: AgentOptions? = nil,
                   after seconds: Int = 1) -> Insertion? {
            memo.lookup(request, workspace: id ?? workspace, options: settings ?? options, now: now + .seconds(seconds))
        }
        let hit = try XCTUnwrap(reuse(gap))
        XCTAssertTrue(hit.reused)
        XCTAssertNil(hit.reportedTokens)
        XCTAssertEqual(hit.usage.requests, 0)
        XCTAssertNil(reuse(gap, in: UUID()))
        XCTAssertNil(reuse(try request("x = ¦", "py")))
        XCTAssertNil(reuse(gap, using: AgentOptions(suggestionsModel: "a", suggestionEffort: "high")))
        XCTAssertNil(reuse(gap, after: 601))
        XCTAssertNil(reuse(try request("x = ¦", "py", id: gap.target.record, revision: "newer")))
        XCTAssertNil(reuse(try request("x¦ = ", "py", id: gap.target.record)))
    }
}
