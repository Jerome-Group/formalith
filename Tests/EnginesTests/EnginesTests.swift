import Foundation
import XCTest
@testable import Engines

#if os(macOS)
final class EnginesTests: XCTestCase {
    private func configuredTool(_ variable: String) throws -> URL {
        guard let path = ProcessInfo.processInfo.environment[variable],
              FileManager.default.fileExists(atPath: path) else {
            throw XCTSkip("Set \(variable) to run this integration test.")
        }
        return URL(fileURLWithPath: path)
    }

    private func teX() throws -> Engines {
        Engines(configuration: .init(texBin: try configuredTool("FORMALITH_TEST_TEXBIN")))
    }

    private func python() throws -> Engines {
        Engines(configuration: .init(python: try configuredTool("FORMALITH_TEST_PYTHON")))
    }

    private func lean() throws -> (Engines, URL) {
        let lake = try configuredTool("FORMALITH_TEST_LAKE")
        let project = try configuredTool("FORMALITH_TEST_LEAN_PROJECT")
        return (Engines(configuration: .init(lake: lake)), project)
    }

    func testOrdinaryProcessReadsBothStreamsAndUsesGivenDirectory() async throws {
        let scratch = try Scratch()
        defer { scratch.remove() }
        let environment = ToolEnvironment(configuration: .init())
        let result = try await environment.run(
            URL(fileURLWithPath: "/bin/sh"), ["-c", "printf %s \"$PWD\"; printf error >&2"],
            at: scratch.root, limits: .init(timeout: 5)
        )
        XCTAssertTrue(result.succeeded)
        XCTAssertEqual(URL(fileURLWithPath: result.standardOutput).resolvingSymlinksInPath(), scratch.root.resolvingSymlinksInPath())
        XCTAssertEqual(result.standardError, "error")
        XCTAssertLessThanOrEqual(result.startedAt, result.finishedAt)
    }

    func testTimeoutKillsAChildAndOutputLimitKeepsReceipt() async throws {
        let scratch = try Scratch()
        defer { scratch.remove() }
        let environment = ToolEnvironment(configuration: .init())
        let shell = URL(fileURLWithPath: "/bin/sh")
        let timeout = try await environment.run(shell,
            ["-c", "trap '' TERM; sleep 30 & child=$!; printf '%s' \"$child\"; wait"],
            at: scratch.root, limits: .init(timeout: 0.6))
        XCTAssertEqual(timeout.outcome, .timedOut)
        let child = try XCTUnwrap(Int32(timeout.standardOutput))
        try await assertStopped(child)
        let output = try await environment.run(shell,
            ["-c", "while :; do printf 0123456789; done"],
            at: scratch.root, limits: .init(timeout: 5, maximumOutputBytes: 1000))
        XCTAssertEqual(output.outcome, .outputLimit)
        XCTAssertEqual(output.stdout.count, 1000)
    }

    func testCancellationKillsSeparateSession() async throws {
        let engine = try python()
        let task = Task {
            try await engine.runScript("""
                import subprocess, sys, time
                child = subprocess.Popen(['/bin/sleep', '30'], start_new_session=True)
                print(child.pid, flush=True)
                time.sleep(30)
                """, limits: .init(timeout: 15))
        }
        try await Task.sleep(for: .seconds(2))
        task.cancel()
        let result = try await task.value
        XCTAssertEqual(result.run.outcome, .cancelled)
        try await assertStopped(try XCTUnwrap(Int32(result.run.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines))))
    }

    private func assertStopped(_ pid: Int32) async throws {
        for _ in 0..<50 {
            if kill(pid, 0) != 0, errno == ESRCH { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Process \(pid) remained after tool cleanup.")
    }

    func testTeXCompilesAndRoundTripsNestedSource() async throws {
        let engine = try teX()
        let result = try await engine.compileTeX(files: [
            "manuscript/main.tex": Data(#"""
                \documentclass{article}
                \begin{document}
                \input{notes/chapter}
                See Sections~\ref{chapter} and~\ref{unwritten}.
                \end{document}
                """#.utf8),
            "manuscript/notes/chapter.tex": Data(#"\section{Named chapter}\label{chapter}"#.utf8),
        ], root: "manuscript/main.tex")
        XCTAssertTrue(result.succeeded, result.run.standardError)
        XCTAssertFalse(result.diagnostics.contains { $0.message.contains("chapter") })
        XCTAssertTrue(result.diagnostics.contains { $0.message.contains("unwritten") })
        XCTAssertNotNil(result.latexmkVersion)
        XCTAssertNotNil(result.texEngineVersion)
        let map = try XCTUnwrap(result.navigation)
        let match = try await engine.texToPDF(build: map, path: "manuscript/notes/chapter.tex", line: 1)
        let page = try XCTUnwrap(match)
        let source = try await engine.pdfToTeX(build: map, page: page.page, x: page.x, y: page.y)
        XCTAssertEqual(source?.path, "manuscript/notes/chapter.tex")
        XCTAssertEqual(source?.line, 1)
    }

    func testTeXFailedBuildKeepsPartialAndOffersBoundedRepair() async throws {
        let engine = try teX()
        let result = try await engine.compileTeX(files: [
            "main.tex": Data(#"""
                \documentclass{article}
                \begin{document}
                \textbff{Text}
                \end{document}
                """#.utf8),
            "latexmkrc": Data(#"die "A project latexmkrc was executed";"#.utf8),
        ], root: "main.tex")
        XCTAssertFalse(result.succeeded)
        XCTAssertTrue(result.isPartial, result.run.standardOutput)
        XCTAssertTrue(result.diagnostics.contains { $0.location == .init(path: "main.tex", line: 3) })
        XCTAssertTrue(result.repairs.contains { $0.edit?.replacement == #"\textbf{Text}"# })
        XCTAssertTrue(result.run.arguments.contains("-no-shell-escape"))
    }

    func testTeXDeniesReadsOutsideCapturedProject() async throws {
        let engine = try teX()
        let outside = try Scratch(files: ["secret.tex": Data(#"\message{FORMALITH_READ_CONTROL_MARKER}"#.utf8)])
        defer { outside.remove() }
        let secret = try outside.file("secret.tex").path
        let result = try await engine.compileTeX(files: [
            "main.tex": Data("""
                \\documentclass{article}
                \\begin{document}
                \\input{\(secret)}
                \\end{document}
                """.utf8),
        ], root: "main.tex")
        XCTAssertFalse(result.succeeded)
        XCTAssertFalse(result.run.standardOutput.contains("FORMALITH_READ_CONTROL_MARKER"))
        XCTAssertTrue(result.diagnostics.contains { $0.message.contains("not found") })
    }

    func testCalculatorIsExactAndRejectsArbitraryPython() async throws {
        let engine = try python()
        let result = try await engine.calculate("diff(x^3, x) + 0.1 + 0.2")
        XCTAssertEqual(result.value, "3*x**2 + 3/10", result.run.standardError)
        XCTAssertNotNil(result.versions["sympy"])
        let script = try XCTUnwrap(result.script)
        let replay = try await engine.runScript(script, language: .python)
        XCTAssertEqual(replay.run.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines), result.value)
        XCTAssertNotNil(result.latex)
        let rejected = try await engine.calculate("__import__('os').system('printf unsafe')")
        XCTAssertFalse(rejected.run.succeeded)
        XCTAssertNil(rejected.value)
        XCTAssertFalse(rejected.diagnostics.isEmpty)
    }

    func testCalculatorSharesRepeatedTermsWithoutLosingPrecisionOrIncreasingWorkLimit() async throws {
        let engine = try python()
        let term = "sqrt(" + Array(repeating: "2+3", count: 20).joined(separator: "+") + ")"
        let formulas = (1...6).map { "(\(term)) * \($0)" }
        let precise = ["(1.0000000000000001-1)", "(1.0000000000000002-1)"]
        let checked = try await engine.calculate("[" + (formulas + precise).joined(separator: ", ") + "]")
        XCTAssertEqual(checked.value, "[10, 20, 30, 40, 50, 60, 1/10000000000000000, 1/5000000000000000]")
        let replay = try await engine.runScript(XCTUnwrap(checked.script), language: .python)
        XCTAssertEqual(replay.run.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines), checked.value)

        let independent = (1...160).map { "\($0)*2" }.joined(separator: ",")
        let deep = (1...155).map(String.init).joined(separator: "+")
        for oversized in ["[" + independent + "]", deep, "[" + deep + ", 0]"] {
            let failed = try await engine.calculate(oversized)
            XCTAssertFalse(failed.run.succeeded)
            XCTAssertTrue(failed.run.standardError.contains("too many operations"))
            XCTAssertNil(failed.value)
        }
    }

    func testCalculatorReplaysCoefficientsAndFiniteSums() async throws {
        let engine = try python()
        let result = try await engine.calculate("coeff((1+2*x)^6,x,3) + summation(k,(k,1,10))")
        XCTAssertEqual(result.value, "215")
        let script = try XCTUnwrap(result.script)
        let again = try await engine.runScript(script, language: .python)
        XCTAssertEqual(again.run.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines), result.value)
    }

    func testPythonUsesInputsAndCapturesPlotWithFailedScript() async throws {
        let engine = try python()
        let result = try await engine.runScript("""
            from pathlib import Path
            from matplotlib import pyplot as plt
            print(Path('sample.txt').read_text(), flush=True)
            plt.plot([1, 2, 3], [1, 4, 9])
            plt.show()
            raise ValueError('synthetic failure')
            """, files: ["sample.txt": Data("captured text".utf8)])
        XCTAssertFalse(result.run.succeeded)
        XCTAssertTrue(result.run.standardOutput.contains("captured text"))
        XCTAssertTrue(result.diagnostics.contains { $0.message.contains("synthetic failure") })
        let figure = try XCTUnwrap(result.artifacts.first)
        XCTAssertEqual(figure.mediaType, "image/png")
        XCTAssertTrue(figure.data.starts(with: [137, 80, 78, 71]))
    }

    func testOptionalSageUsesItsOwnInterpreter() async throws {
        let sage = try configuredTool("FORMALITH_TEST_SAGE")
        let engine = Engines(configuration: .init(sage: sage))
        let run = try await engine.runScript("x = var('x')\nprint(factor(x^2 - 1))", language: .sage)
        XCTAssertEqual(run.run.outcome, .exited(0), run.run.standardError)
        XCTAssertTrue(run.run.standardOutput.contains("x - 1"))
        XCTAssertTrue(run.run.standardOutput.contains("x + 1"))
        XCTAssertNotNil(run.versions["sage"])
    }

    func testRealNotebookKeepsSharedKernelStateAndOutputsBeforeError() async throws {
        let engine = try python()
        let notebook = try makeNotebook(["x = 211", "print(x * 2)", "raise ValueError('notebook failure')", "print('unreachable')"])
        let result = try await engine.runNotebook(notebook)
        XCTAssertFalse(result.run.succeeded)
        XCTAssertEqual(result.kernel, "python3")
        let output = String(decoding: try XCTUnwrap(result.notebook, result.run.standardError), as: UTF8.self)
        XCTAssertTrue(output.contains("422"))
        XCTAssertTrue(output.contains(#""output_type": "error""#))
        XCTAssertTrue(output.contains(#""execution_count": null"#))
        XCTAssertNotNil(result.versions["ipykernel"])
    }

    func testNotebookTimeoutKeepsCompletedCellAndStopsKernel() async throws {
        let engine = try python()
        let notebook = try makeNotebook(["import os; print(os.getpid(), flush=True)", "import time; time.sleep(30)"])
        let result = try await engine.runNotebook(notebook, limits: .init(timeout: 8))
        XCTAssertEqual(result.run.outcome, .timedOut)
        let data = try XCTUnwrap(result.notebook, result.run.standardError)
        let document = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let cells = try XCTUnwrap(document["cells"] as? [[String: Any]])
        let outputs = try XCTUnwrap(cells.first?["outputs"] as? [[String: Any]])
        let stream = try XCTUnwrap(outputs.first?["text"] as? [String])
        let pid = try XCTUnwrap(Int32(stream.joined().trimmingCharacters(in: .whitespacesAndNewlines)))
        try await assertStopped(pid)
    }

    func testLeanChecksMathlibStatementAndSeparatesHolesFromFileCheck() async throws {
        let (engine, project) = try lean()
        let exact = try await engine.checkLean(source: """
            import Mathlib.Data.Nat.Prime.Basic
            theorem engineFixture (n : Nat) (h : Nat.Prime n) : 2 ≤ n := h.two_le
            """, project: project, declaration: "engineFixture")
        XCTAssertTrue(exact.fileChecked, exact.run.standardError)
        XCTAssertNotNil(exact.leanVersion)
        XCTAssertNotNil(exact.mathlibManifestRevision)
        XCTAssertEqual(exact.mathlibManifestRevision, exact.mathlibCheckoutRevision)
        XCTAssertEqual(exact.declaration?.status, .kernelChecked, exact.diagnostics.map(\.message).joined(separator: "\n"))
        XCTAssertTrue(exact.declaration?.statement.contains("Nat.Prime") == true)
        let hole = try await engine.checkLean(source: "theorem missingProof : False := by sorry", project: project,
                                              declaration: "missingProof")
        XCTAssertTrue(hole.fileChecked)
        XCTAssertTrue(hole.containsHoles)
        XCTAssertEqual(hole.declaration?.status, .containsHoles, hole.diagnostics.map(\.message).joined(separator: "\n"))
    }

    func testLeanChecksTheActualTargetInsteadOfCertifyingAWeakerResult() async throws {
        let (engine, project) = try lean()
        let weaker = try await engine.checkLean(source: "theorem reflexive : (2 : Nat) = 2 := rfl", project: project,
                                               declaration: "reflexive", target: "∀ n : Nat, n = n")
        XCTAssertEqual(weaker.declaration?.status, .kernelChecked)
        XCTAssertEqual(weaker.declaration?.matchesTarget, false)
    }

    func testLeanAuditFlagsExtraAxiomAndCompilerErrorHasSourceLocation() async throws {
        let (engine, project) = try lean()
        let axiom = try await engine.checkLean(source: """
            axiom implausible : False
            theorem reliesOnAxiom : False := implausible
            """, project: project, declaration: "reliesOnAxiom")
        XCTAssertEqual(axiom.declaration?.status, .dependsOnExtraAxioms, axiom.diagnostics.map(\.message).joined(separator: "\n"))
        XCTAssertEqual(axiom.declaration?.axioms, ["implausible"])
        let bad = try await engine.checkLean(source: "theorem invalid : False := by rfl", project: project,
                                              path: "work/Draft.lean")
        XCTAssertFalse(bad.fileChecked)
        XCTAssertEqual(bad.diagnostics.first(where: { $0.severity == .error })?.location?.path, "work/Draft.lean")
    }

    func testLeanBuildsOnlyImportedSnapshotsAndLocatesDependencyFailures() async throws {
        let (engine, project) = try lean()
        var files = [
            "Example/Constants.lean": Data("def two : Nat := 2\n".utf8),
            "Example/Lemmas.lean": Data("import Example.Constants\ntheorem two_eq : two = 2 := rfl\n".utf8),
            "Other.lean": Data("this draft is not ready".utf8)
        ]
        let source = "import Example.Lemmas\ntheorem finalResult : two = 2 := by\n  exact two_eq\n"
        let check = try await engine.checkLean(source: source, project: project, declaration: "finalResult", target: "two = 2", files: files)
        XCTAssertEqual(check.declaration?.status, .kernelChecked, check.diagnostics.map(\.message).joined(separator: "\n"))
        XCTAssertEqual(check.declaration?.matchesTarget, true)
        XCTAssertEqual(check.dependencies, ["Example/Constants.lean", "Example/Lemmas.lean"])
        let cursor = try await engine.inspectLean(source: source, project: project, line: 3, column: 3, files: files)
        XCTAssertTrue(cursor.goals?.first?.contains("two = 2") == true, cursor.diagnostics.map(\.message).joined(separator: "\n"))
        files["Example/Constants.lean"] = Data("def two : Nat := 3\n".utf8)
        let failed = try await engine.checkLean(source: source, project: project, declaration: "finalResult", target: "two = 2", files: files)
        XCTAssertFalse(failed.fileChecked)
        XCTAssertEqual(failed.diagnostics.first { $0.severity == .error }?.location?.path, "Example/Lemmas.lean")
    }

    func testLeanLanguageServerReturnsGoalsAtCursor() async throws {
        let (engine, project) = try lean()
        let result = try await engine.inspectLean(source: """
            theorem liveFixture (n : Nat) : n = n := by
              rfl
            """, project: project, line: 2, column: 3)
        XCTAssertTrue(result.run.succeeded, result.run.standardError)
        XCTAssertTrue(result.goals?.contains(where: { $0.contains("n = n") }) == true,
                      result.diagnostics.map(\.message).joined(separator: "\n") + result.run.standardOutput)
    }

    func testLeanSessionReportsTheUpdatedProofAndCursorInOneProcess() async throws {
        let (engine, project) = try lean()
        let initial = UUID(), edited = UUID(), moved = UUID()
        let (responses, sink) = AsyncStream.makeStream(of: (UUID, LeanFeedback).self)
        let editor = LeanEditor(initial: initial) { sink.yield(($0, $1)) }
        let text = "theorem first (n : Nat) : n = n := by\n  rfl\n"
        let job = Task {
            defer { sink.finish() }
            return try await engine.inspectLean(source: text, project: project, line: 2, column: 3,
                                                editor: editor, limits: .init(timeout: 45))
        }
        let changed = "theorem second (m : Nat) : m = m := by\n  rfl\n"
        var iterator = responses.makeAsyncIterator()
        let first = await iterator.next()
        XCTAssertEqual(first?.0, initial)
        XCTAssertTrue(first?.1.goals?.first?.contains("n = n") == true)
        editor.update(id: edited, text: changed, line: 2, column: 3)
        let second = await iterator.next()
        XCTAssertEqual(second?.0, edited)
        XCTAssertTrue(second?.1.goals?.first?.contains("m = m") == true)
        editor.update(id: moved, text: changed, line: 2, column: 6)
        let last = await iterator.next()
        XCTAssertEqual(last?.0, moved)
        editor.finish()
        let result = try await job.value
        XCTAssertTrue(result.run.succeeded, result.run.standardError)
    }

    func testLeanInspectionRetainsTheLastDiagnosticAfterClosingTheFile() async throws {
        let (engine, project) = try lean()
        let result = try await engine.inspectLean(source: """
            theorem reverse_equality (p q : Nat) (h : p = q) : q = p := by
              exact h.sy
            """, project: project, line: 2, column: 13)
        XCTAssertTrue(result.completions.contains { $0.label == "symm" })
        XCTAssertTrue(result.diagnostics.contains { $0.severity == .error && $0.location?.line == 2 })
    }

    func testLeanLanguageServerProvidesCompletionsForIncompleteSource() async throws {
        let (engine, project) = try lean()
        let source = "#check Nat.add_co"
        let result = try await engine.inspectLean(source: source, project: project, line: 1, column: source.utf16.count + 1)
        XCTAssertTrue(result.run.succeeded, result.run.standardError)
        XCTAssertTrue(result.completions.contains { $0.label == "Nat.add_comm" || $0.label == "add_comm" },
                      result.diagnostics.map(\.message).joined(separator: "\n") + result.run.standardOutput)
    }

    private func makeNotebook(_ code: [String]) throws -> Data {
        let cells: [[String: Any]] = code.enumerated().map { index, source in
            ["cell_type": "code", "id": "cell-\(index)", "execution_count": NSNull(),
             "metadata": [String: Any](), "outputs": [], "source": [source]]
        }
        return try JSONSerialization.data(withJSONObject: [
            "nbformat": 4, "nbformat_minor": 5, "metadata": [String: Any](), "cells": cells,
        ])
    }
}
#endif
