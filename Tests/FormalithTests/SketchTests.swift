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
}
