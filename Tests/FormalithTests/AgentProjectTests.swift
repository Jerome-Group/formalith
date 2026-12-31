import Foundation
import Providers
import XCTest
@testable import Formalith

final class AgentProjectTests: XCTestCase {
    func testCreationRequiresTheSharedPaperTemplateAndPreservesBodyText() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = try Library(dir, create: true)
        let context = try ContextRequest().assemble(in: library, state: library.read())
        let tools = WorkspaceTools(library: library, task: UUID(), context: context, mode: .edit,
                                   options: AgentOptions(access: .full), hooks: AgentHooks(settings: { AgentOptions() }))
        let body = #"\section{Units}\begin{defn}A unit has a multiplicative inverse.\end{defn}"#
        let summary = "We identify units by their multiplicative inverses."
        let full = #"\documentclass{amsart}\begin{document}A unit.\end{document}"#
        for (name, text) in [("Units", body), ("Article", full)] {
            let input: ProviderJSON = .object(["title": .string(name), "language": .string("LaTeX"), "text": .string(text), "abstract": .string(summary)])
            do {
                _ = try await tools.projectTask("create_project", input: input, reason: "Write a handout")
                XCTAssertEqual(text, body)
            } catch {
                XCTAssertEqual(text, full)
                XCTAssertTrue(error.localizedDescription.contains("body"))
            }
        }
        let state = try library.read()
        let units = try XCTUnwrap(state.records(.manuscript).first { $0.title == "Units" }?.record.content.project)
        XCTAssertEqual(units.files["sections/introduction.tex"]?.text?.trimmed, body)
        XCTAssertTrue(units.files["sections/abstract.tex"]?.text?.contains(summary) == true)
        XCTAssertThrowsError(try Project.generatedPaper(formattedTitle: "Units", abstract: "", body: body))
        XCTAssertThrowsError(try Project.generatedPaper(formattedTitle: "Units", abstract: summary, body: #"\tableofcontents"#))
        XCTAssertThrowsError(try Project.generatedPaper(formattedTitle: "Units", abstract: summary, body: "See [[R1]]."))
        XCTAssertTrue(units.files[units.root]?.text?.contains(#"\title{Units}"#) == true)
        XCTAssertEqual(state.records(.manuscript).count, 1)
        XCTAssertEqual(units.files["preamble.tex"], Project.starter(.manuscript).files["preamble.tex"])
        XCTAssertTrue(state.records(.result).isEmpty)
    }

    func testPaperPreflightCatchesMispairedMathAndReferencesAcrossFragments() throws {
        let body = #"""
        \section{Introduction}
        Price \$5. Literal \{braces\} at 40\%. % $ \unknown{ \ref{missing}
        \begin{lemma}\label{lem:one}
        \(x\) and \[y = \text{for $x$}\] and $$z$$.
        \end{lemma}
        See \namedref{Lemma}{lem:one} and \eqref{eq:one}.
        \begin{equation}\label{eq:one} a = b \end{equation}
        """#
        XCTAssertNoThrow(try PaperDraft.validate(abstract: #"Apply \ref{lem:one}."#, body: body))
        for bad in [#"for $h\in H$ and $b\in G."#, #"\(x\]"#, #"\textbf{Hello"#, #"\label{dup}\label{dup}"#,
                    #"\begin{lemma}a\end{theorem}"#, #"\end{lemma}"#, #"\namedref{Lemma}{missing}"#,
                    #"\eqref{missing}"#, #"\input{extra}"#, #"$x$$"#] {
            XCTAssertThrowsError(try PaperDraft.validate(abstract: "One result.", body: bad), bad)
        }
        XCTAssertThrowsError(try PaperDraft.validate(abstract: "A $", body: "B $"))
        XCTAssertThrowsError(try PaperDraft.validate(abstract: #"\label{result}"#, body: #"\label{result}"#))
    }

    func testPaperBindsAReadPassageAndRejectsUnknownReferencesBeforeSaving() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = try Library(dir, create: true)
        let block = Block(text: #"Lemma 2.1. If $u$ is a unit, multiplication by $u$ is bijective."# + "\n\nProof. Use the inverse.")
        let item = try library.save(Record(title: "Units in a ring", content: .note(Note(blocks: [block]))))
        let selected = item.reference(block: block.id, quote: block.text)
        let state = try library.read()
        let context = try ContextRequest(selection: selected).assemble(in: library, state: state)
        let tools = WorkspaceTools(library: library, task: UUID(), context: context, mode: .edit,
                                   options: AgentOptions(access: .full), hooks: AgentHooks(settings: { AgentOptions() }))
        await tools.prepareCitations(context.index(library: library, state: state))
        func input(_ key: String) -> ProviderJSON {
            .object(["title": .string("Units"), "language": .string("LaTeX"), "abstract": .string("We use a bijection."),
                     "text": .string("\\section{The map}\nApply Lemma 2.1 \(key) twice \(key).")])
        }
        do {
            _ = try await tools.projectTask("create_project", input: input("[[R99]]"), reason: "Prepare")
            XCTFail("Unknown reading was written")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("citation"), error.localizedDescription)
        }
        do {
            _ = try await tools.projectTask("create_project", input: input(#"$u} [[R1]]"#), reason: "Prepare")
            XCTFail("Unbalanced math was saved")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("No paper saved"), error.localizedDescription)
        }
        XCTAssertTrue(try library.read().records(.manuscript).isEmpty)
        XCTAssertEqual(item.caption(for: selected), "Units in a ring · Lemma 2.1")
        _ = try await tools.projectTask("create_project", input: input("[[R1:statement]]"), reason: "Prepare")
        let saved = try XCTUnwrap(library.read().records(.manuscript).first)
        let project = try XCTUnwrap(saved.record.content.project)
        XCTAssertEqual(project.paperReadings, [selected])
        let body = try XCTUnwrap(project.files["sections/introduction.tex"]?.text)
        XCTAssertEqual(body.components(separatedBy: #"\hyperlink{reading-1}"#).count, 3)
        XCTAssertEqual(body.components(separatedBy: #"\hypertarget{reading-1}"#).count, 2)
        XCTAssertTrue(body.contains(#"Lemma 2.1. If \(u\) is a unit, multiplication by \(u\) is bijective."#), body)
        XCTAssertFalse(body.contains("Use the inverse"))
        XCTAssertFalse(body.contains("[[R"))
        XCTAssertFalse(body.contains(item.id.uuidString))
        XCTAssertFalse(body.contains(selected.revision))
        XCTAssertEqual(try library.get(item.id).revision, selected.revision)
    }

    func testFullAccessStillReviewsAndPreservesTheStatement() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let lib = try Library(dir, create: true)
        let statement = Block(role: .theorem, text: "Adding zero on the right preserves a natural number.")
        let note = try lib.save(Record(title: "Claim", content: .note(Note(blocks: [statement]))))
        let ref = note.reference(block: statement.id, quote: statement.text)
        let context = try ContextRequest(selection: ref).assemble(in: lib, state: lib.read())
        let hooks = AgentHooks(settings: { AgentOptions() })
        let tools = WorkspaceTools(library: lib, task: UUID(), context: context, mode: .formalize,
                                   options: AgentOptions(access: .full, reviewChanges: true), hooks: hooks)
        let target = "∀ n : Nat, n + 0 = n"
        let input: ProviderJSON = .object([
            "title": .string("Right identity"), "language": .string("Lean"),
            "declaration": .string("identity"), "target": .string(target),
            "text": .string("theorem identity (n : Nat) : n + 0 = n := by simp")
        ])
        let reply = try await tools.projectTask("create_project", input: input, reason: "Translate the selected claim")
        XCTAssertTrue(reply.contains("Awaiting review"))
        let state = try lib.read()
        XCTAssertTrue(state.records(.lean).isEmpty)
        let proposal = try XCTUnwrap(state.records(.proposal).first)
        let saved = try XCTUnwrap(lib.review(proposal, accept: true))
        XCTAssertEqual(saved.record.content.project?.basis, ref)
        XCTAssertEqual(saved.record.content.project?.proofTarget, target)
        let run: ProviderJSON = .object(["record": .string(saved.id.uuidString), "revision": .string(saved.revision)])
        do {
            _ = try await tools.projectTask("run_project", input: run, reason: "Check")
            XCTFail("Workspace access must not silently run local code.")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Skipped")) }
        XCTAssertTrue(try lib.read().records(.result).isEmpty)
    }

    func testLateApprovalCannotApplyToANewerRevisionOrAnotherTask() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let lib = try Library(dir, create: true)
        let saved = try lib.save(Record(title: "Proof", content: .project(.starter(.lean))))
        let hooks = AgentHooks(approve: { _ in
            var human = saved.record
            human.title = "Later edit"
            _ = try? lib.save(human, base: saved.revision)
            return true
        })
        let tools = WorkspaceTools(library: lib, task: UUID(), context: ContextManifest(workspace: lib.id, goal: nil),
                                   mode: .discuss, options: AgentOptions(), hooks: hooks)
        do {
            _ = try await tools.read(saved.id, reason: "Inspect")
            XCTFail("The original target moved.")
        } catch { XCTAssertTrue(error.localizedDescription.contains("changed")) }
        await tools.finish()
        do {
            _ = try await tools.read(saved.id, reason: "Inspect again")
            XCTFail("Task ended.")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(try lib.get(saved.id).title, "Later edit")
    }
}
