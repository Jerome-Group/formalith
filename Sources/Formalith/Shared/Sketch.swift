import Foundation
import ImageIO
import PencilKit
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct Sketch: Codable, Hashable, Sendable {
    static let page = CGRect(x: 0, y: 0, width: 1000, height: 1600)

    static func visiblePage(_ drawing: PKDrawing) -> CGRect {
        let bottom = drawing.strokes.isEmpty ? 620 : min(page.height, max(620, ceil(drawing.bounds.maxY + 45)))
        return CGRect(x: 0, y: 0, width: page.width, height: bottom)
    }
    let drawing: String
    let preview: String
    let grid: Bool

    static func render(_ drawing: PKDrawing, in rect: CGRect, dark: Bool, scale: CGFloat = 1.5) -> CGImage? {
        var result: CGImage?
        #if os(macOS)
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            result = drawing.image(from: rect, scale: scale).cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        #else
        UITraitCollection(userInterfaceStyle: dark ? .dark : .light).performAsCurrent {
            result = drawing.image(from: rect, scale: scale).cgImage
        }
        #endif
        return result
    }

    static func previewPNG(_ drawing: PKDrawing) throws -> Data {
        guard !drawing.strokes.isEmpty, drawing.bounds.intersects(page) else {
            throw Problem.message("Write on the page before saving a sketch.")
        }
        guard let pixels = render(drawing, in: visiblePage(drawing), dark: false),
              let canvas = CGContext(data: nil, width: pixels.width, height: pixels.height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw Problem.message("Cannot render this sketch.")
        }
        let bounds = CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height)
        canvas.setFillColor(CGColor(gray: 1, alpha: 1))
        canvas.fill(bounds)
        canvas.draw(pixels, in: bounds)
        let data = NSMutableData()
        guard let flattened = canvas.makeImage(),
              let png = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw Problem.message("Cannot prepare a sketch preview.")
        }
        CGImageDestinationAddImage(png, flattened, nil)
        guard CGImageDestinationFinalize(png) else { throw Problem.message("Cannot finish the sketch preview.") }
        return data as Data
    }

    static func isPreview(_ data: Data) -> Bool {
        guard data.count <= 2_500_000,
              let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) == 1,
              CGImageSourceGetType(source) == UTType.png.identifier as CFString,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              properties[kCGImagePropertyPixelWidth] as? Int == 1500,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, (930...2400).contains(height) else { return false }
        return CGImageSourceCreateImageAtIndex(source, 0, nil) != nil
    }
}

struct SketchDraft: Identifiable, Sendable {
    let workspace: UUID
    let record: Record
    let base: String?
    var id: UUID { record.id }
    var title: String
    var drawing: PKDrawing
    var grid: Bool

    init(workspace: UUID, title: String, grid: Bool, goal: UUID?, origin: Reference?) {
        self.workspace = workspace
        self.title = title
        self.grid = grid
        base = nil
        drawing = PKDrawing()
        let note = Note(sources: [origin].compactMap { $0 })
        record = Record(title: title, content: .note(note), goals: [goal].compactMap { $0 }, tags: ["Sketch"])
    }

    init(workspace: UUID, item: Saved, data: Data?) throws {
        guard !item.record.archived, let note = item.record.content.note else { throw Problem.message("Open an active note.") }
        self.workspace = workspace
        record = item.record
        base = item.revision
        title = item.title
        grid = note.sketch?.grid ?? true
        if let sketch = note.sketch {
            guard let data, data.digest == sketch.drawing else { throw Problem.message("This drawing is unavailable. Sync this workspace and retry.") }
            drawing = try PKDrawing(data: data)
        } else { drawing = PKDrawing() }
    }
}

extension Library {
    func preview(_ sketch: Sketch, dark: Bool) throws -> CGImage {
        if dark, let data = try? vault.data(sketch.drawing), data.count <= 32_000_000,
           let ink = try? PKDrawing(data: data),
           let pixels = Sketch.render(ink, in: Sketch.visiblePage(ink), dark: true) { return pixels }
        let data = try vault.data(sketch.preview)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw Problem.message("The sketch preview is unavailable.")
        }
        return image
    }

    func sketchDraft(for item: Saved) throws -> SketchDraft {
        let data = try item.record.content.note?.sketch.map { try vault.data($0.drawing) }
        return try SketchDraft(workspace: id, item: item, data: data)
    }

    func saveSketch(_ draft: SketchDraft) throws -> Saved {
        guard id == draft.workspace, let title = draft.title.nonempty, var note = draft.record.content.note else {
            throw Problem.message("Give your sketch a name and save it in the original workspace.")
        }
        let data = draft.drawing.dataRepresentation()
        guard data.count <= 32_000_000 else { throw Problem.message("Save the additional strokes in a second sketch.") }
        let preview = try Sketch.previewPNG(draft.drawing)
        note.sketch = try Sketch(drawing: vault.put(data), preview: vault.put(preview), grid: draft.grid)
        var record = draft.record
        record.title = title
        record.content = .note(note)
        return try save(record, base: draft.base)
    }
}
