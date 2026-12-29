import Foundation
import XCTest
@testable import Formalith

final class ExperimentTests: XCTestCase {
    func testLeanReaderKeepsTheActualOutcomeAndSeparatesProvenanceFromOutput() {
        let id = UUID()
        let revision = String(repeating: "0", count: 64)
        let ref = "Informal source: \(id) @ \(revision) p. 2. Review whether the statement captures the intended claim."
        let run = ResultRecord(source: "", action: "Lean check", state: .incomplete,
                               output: "Target not established.\n" + ref + "\nExtra axioms")
        XCTAssertEqual(run.readerOutput, "Target not established.\nInformal source · p. 2. Review whether the statement captures the intended claim.\nExtra axioms")
        XCTAssertTrue(run.output.contains(revision))
        let sample = ResultRecord(source: "", action: "Python", state: .completed, output: ref)
        XCTAssertEqual(sample.readerOutput, sample.output)
    }

    func testBundlePinsOldSourceKeepsSelectedInputsAndRejectsChangedOutput() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let lib = try Library(dir.appendingPathComponent("workspace"), create: true)
        let transfer = Transfer(library: lib)
        var project = Project.starter(.script)
        try project.addText("data.csv", content: "x,y\n1,2\n")
        try project.addText("draft.md", content: "Unrelated research")
        var input = try lib.save(Record(title: "Experiment", content: .project(project)))
        let result = ResultRecord(input: input.ref, source: input.record.text, action: "Python", state: .completed,
                                  output: "2", files: ["result.csv": try lib.vault.put(Data("2".utf8))])
        let run = try lib.save(Record(title: "Observation", content: .result(result)))
        try input.record.edit(text: "print(99)")
        try lib.save(input.record, base: input.revision)
        let destination = dir.appendingPathComponent("export")
        let published = try transfer.export(run, to: destination, mode: .bundle, inputs: ["data.csv"])
        XCTAssertFalse(published.contains("inputs/draft.md"))
        let imported = try XCTUnwrap(transfer.intake(destination, goal: nil).first?.content.project)
        XCTAssertEqual(imported.files[imported.root]?.text, result.source)
        XCTAssertEqual(imported.files["data.csv"], project.files["data.csv"])
        XCTAssertEqual(imported.suppliedRun?["outputs/result.csv"], result.files["result.csv"])
        XCTAssertEqual(try lib.read().records(.result).count, 1)
        try Data("3".utf8).write(to: destination.appendingPathComponent("outputs/result.csv"))
        XCTAssertThrowsError(try transfer.intake(destination, goal: nil))
    }

    func testToleranceIsExplicitAndNotUsedForExactText() throws {
        var spec = Experiment(expected: "2")
        XCTAssertFalse(try XCTUnwrap(spec.compare("2.0")).matched)
        spec.tolerance = "0.01"
        XCTAssertTrue(try XCTUnwrap(spec.compare("eigenvalue:\n2.005\n")).matched)
        XCTAssertFalse(try XCTUnwrap(spec.compare("2.02")).matched)
        XCTAssertFalse(try XCTUnwrap(spec.compare("nan")).matched)
        spec.tolerance = "-1"
        XCTAssertThrowsError(try spec.validate())
    }
}
