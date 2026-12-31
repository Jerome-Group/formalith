import AppKit
import Foundation
import PencilKit
import XCTest
@testable import Formalith

@MainActor
final class SketchTests: XCTestCase {
    private func sample(y: CGFloat = 180) -> PKDrawing {
        let points = (0..<80).map { index in
            CGPoint(x: CGFloat(index) * 7 + 100, y: y + 45 * sin(Double(index) / 8))
        }
        return PKDrawing().applying(InkTools(), along: points)
    }

    func testSavedImageKeepsBlackInkOnWhitePaperInDarkMode() throws {
        let path = (1...9).map { CGPoint(x: 100 * $0, y: 310) }
        let page = PKDrawing().applying(InkTools(), along: path)
        let lightPage = try XCTUnwrap(Sketch.render(page, in: Sketch.visiblePage(page), dark: false))
        let darkPage = try XCTUnwrap(Sketch.render(page, in: Sketch.visiblePage(page), dark: true))
        let ink = try XCTUnwrap(NSBitmapImageRep(cgImage: lightPage).colorAt(x: 750, y: 465)?.usingColorSpace(.sRGB))
        let chalk = try XCTUnwrap(NSBitmapImageRep(cgImage: darkPage).colorAt(x: 750, y: 465)?.usingColorSpace(.sRGB))
        XCTAssertLessThan(ink.brightnessComponent, 0.05)
        XCTAssertGreaterThan(chalk.brightnessComponent, 0.95)
        let dark = try XCTUnwrap(NSAppearance(named: .darkAqua))
        var bytes: Data?
        dark.performAsCurrentDrawingAppearance { bytes = try? Sketch.previewPNG(page) }
        let saved = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(bytes)))
        let sample = try XCTUnwrap(saved.colorAt(x: 750, y: 465)?.usingColorSpace(.sRGB))
        XCTAssertLessThan(sample.brightnessComponent, 0.2)
        XCTAssertGreaterThan(try XCTUnwrap(saved.colorAt(x: 40, y: 40)?.usingColorSpace(.sRGB)).brightnessComponent, 0.98)
    }

    func testHoldToEraseRestoresPenOrHighlighterAndOnlyErasesTouchedStroke() {
        var tools = InkTools()
        tools.selected = .marker
        tools.marker = .green
        let page = sample().appending(sample(y: 400))
        tools.squeezed = true
        XCTAssertEqual(tools.tool, .eraser)
        let changed = page.applying(tools, along: [.init(x: 100, y: 180)])
        XCTAssertEqual(changed.strokes.count, 1)
        XCTAssertGreaterThan(changed.bounds.minY, 300)
        tools.squeezed = false
        XCTAssertEqual(tools.tool, .marker)
        XCTAssertEqual(tools.tint, .green)
        let marked = changed.applying(tools, along: [.init(x: 220, y: 200), .init(x: 260, y: 200)])
        XCTAssertEqual(marked.strokes.last?.ink.inkType, .marker)
        tools.selected = .pen
        tools.squeezed = true
        tools.squeezed = false
        XCTAssertEqual(tools.tool, .pen)
    }

    func testReopenEditAndSyncKeepStrokesPreviewAndOriginalQuestionAtItsSavedRevision() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = directory.appendingPathComponent("Mac")
        let library = try Library(root, create: true)
        let goal = try library.save(Record(title: "Actions", content: .goal(Goal())))
        let problem = try library.save(Record(title: "Stabilizers", content: .exercise(Exercise(prompt: "Which elements fix x?")), goals: [goal.id]))
        var draft = SketchDraft(workspace: library.id, title: "My attempt", grid: true, goal: goal.id, origin: problem.ref)
        XCTAssertThrowsError(try library.saveSketch(draft))
        draft.drawing = sample()
        let first = try library.saveSketch(draft)
        let metadata = try XCTUnwrap(first.record.content.note?.sketch)
        XCTAssertEqual(Set(first.record.assets), [metadata.drawing, metadata.preview])
        XCTAssertEqual(first.record.content.note?.sources, [problem.ref])
        XCTAssertEqual(first.record.goals, [goal.id])
        XCTAssertTrue(Sketch.isPreview(try library.vault.data(metadata.preview)))
        let paper = try library.develop(first, as: .manuscript)
        XCTAssertEqual(paper.content.project?.files["figures/handwriting.png"], .asset(metadata.preview))
        XCTAssertEqual(paper.content.project?.paperReadings, [problem.ref])
        XCTAssertFalse(paper.assets.contains(metadata.drawing))
        let peer = directory.appendingPathComponent("Pad")
        try FileManager.default.copyItem(at: root, to: peer)
        let pad = try Library(peer)
        var edited = try pad.sketchDraft(for: pad.get(first.id))
        XCTAssertEqual(edited.drawing.strokes.count, 1)
        edited.drawing.append(sample(y: 400))
        let next = try pad.saveSketch(edited)
        XCTAssertThrowsError(try pad.saveSketch(edited), "A second editor must not overwrite a newer page.")
        let elsewhere = try Library(directory.appendingPathComponent("Other"), create: true)
        XCTAssertThrowsError(try elsewhere.saveSketch(edited))
        let merged = try library.merge(peer)
        XCTAssertTrue(merged.pending.isEmpty)
        XCTAssertEqual(merged.current[first.id]?.revision, next.revision)
        XCTAssertEqual(try library.sketchDraft(for: library.get(first.id)).drawing.strokes.count, 2)
        XCTAssertEqual(try library.sketchDraft(for: library.dereference(first.ref)).drawing.strokes.count, 1)
    }

    func testSketchAcrossSimulators() async throws {
        guard let raw = ProcessInfo.processInfo.environment["FORMALITH_SKETCH_SIMULATORS"] else {
            throw XCTSkip("Use bin/mobile shared with two booted simulators.")
        }
        let devices = raw.split(separator: " ").map(String.init)
        guard devices.count == 2, devices[0] != devices[1] else { return XCTFail("Use two different devices.") }
        let fm = FileManager.default
        let mac = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: mac) }
        let library = try Library(mac, create: true)
        let goal = try library.save(Record(title: "Counting", content: .goal(Goal())))
        let problem = try library.save(Record(title: "$3^4-1$", content: .exercise(Exercise(prompt: "Count the nonzero vectors.")), goals: [goal.id]))
        var draft = SketchDraft(workspace: library.id, title: "My solution", grid: true, goal: goal.id, origin: problem.ref)
        draft.drawing = sample()
        let first = try library.saveSketch(draft)
        var versions = [first]
        for (index, device) in devices.enumerated() {
            let simulator = try SimulatorApp(device)
            let id = library.id.uuidString
            let folder = simulator.cache.appendingPathComponent("Formalith-transfer-" + id, isDirectory: true)
            let shared = folder.appendingPathComponent("Shared", isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            defer { try? fm.removeItem(at: folder) }
            try fm.copyItem(at: mac, to: shared)
            try simulator.launch(["--formalith-transfer", id])
            let data = try await simulator.waitFor(folder.appendingPathComponent("receipt.json"))
            let receipt = try Codec.decode([String: String].self, data)
            XCTAssertNil(receipt["error"], receipt["error"] ?? "")
            let merged = try library.merge(shared)
            XCTAssertTrue(merged.conflicts.isEmpty && merged.pending.isEmpty)
            let saved = try XCTUnwrap(merged.current[first.id])
            XCTAssertEqual(receipt["revision"], saved.revision)
            XCTAssertEqual(receipt["base"], versions[index].revision)
            XCTAssertEqual(saved.record.content.note?.sources, [problem.ref])
            XCTAssertEqual(saved.record.goals, [goal.id])
            XCTAssertEqual(try library.get(problem.id).revision, problem.revision)
            versions.append(saved)
        }
        let reopened = try Library(mac)
        for (i, version) in versions.enumerated() {
            let page = try reopened.dereference(version.ref)
            let metadata = try XCTUnwrap(page.record.content.note?.sketch)
            XCTAssertEqual(try reopened.sketchDraft(for: page).drawing.strokes.count, i + 1)
            XCTAssertTrue(Sketch.isPreview(try reopened.vault.data(metadata.preview)))
            XCTAssertEqual(try reopened.preview(metadata, dark: true).width, 1500)
        }
        XCTAssertEqual(Set(versions.map(\.revision)).count, 3)
        XCTAssertEqual(Set(versions.compactMap { $0.record.content.note?.sketch?.preview }).count, 3)
    }
}
