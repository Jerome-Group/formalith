import PencilKit
import SwiftUI

struct PencilSurface: UIViewRepresentable {
    let drawing: PKDrawing
    let tools: InkTools
    let grid: Bool
    let commit: (PKDrawing) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Surface {
        let surface = Surface()
        surface.canvas.drawing = drawing
        surface.canvas.delegate = context.coordinator
        return surface
    }

    func updateUIView(_ view: Surface, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        let canvas = view.canvas
        if !coordinator.writing, canvas.drawing != drawing { canvas.drawing = drawing }
        view.dots.isHidden = !grid
        if coordinator.activeTools != tools {
            canvas.drawingPolicy = tools.pencilOnly ? .pencilOnly : .anyInput
            switch tools.tool {
            case .eraser: canvas.tool = PKEraserTool(.vector)
            case .pen, .marker:
                canvas.tool = PKInkingTool(tools.tool == .marker ? .marker : .pen,
                                           color: UIColor(tools.tint.color), width: tools.thickness)
            }
            coordinator.activeTools = tools
        }
    }

    final class Surface: UIScrollView, UIScrollViewDelegate {
        let canvas = PKCanvasView(frame: Sketch.page)
        let sheet = UIView(frame: Sketch.page)
        let dots = UIView(frame: Sketch.page)
        private var previous = CGSize.zero

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = UIColor(Theme.sketchPaper)
            delegate = self
            contentInsetAdjustmentBehavior = .never
            panGestureRecognizer.minimumNumberOfTouches = 2
            contentSize = Sketch.page.size
            let tile = UIGraphicsImageRenderer(size: CGSize(width: 25, height: 25)).image { context in
                UIColor(white: 0.5, alpha: 0.46).setFill()
                context.cgContext.fillEllipse(in: CGRect(x: 11.5, y: 11.5, width: 2, height: 2))
            }
            dots.backgroundColor = UIColor(patternImage: tile)
            addSubview(sheet)
            sheet.addSubview(dots)
            sheet.addSubview(canvas)
            canvas.isOpaque = false
            canvas.backgroundColor = .clear
            canvas.maximumSupportedContentVersion = .version2
            canvas.contentSize = Sketch.page.size
            canvas.isScrollEnabled = false
            canvas.pinchGestureRecognizer?.isEnabled = false
        }

        required init?(coder: NSCoder) { nil }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { sheet }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.width > 0, bounds.height > 0, bounds.size != previous else { return }
            let top = contentOffset.y / zoomScale
            previous = bounds.size
            let scale = bounds.width / Sketch.page.width
            maximumZoomScale = max(4, scale * 3)
            minimumZoomScale = scale
            zoomScale = scale
            contentOffset = CGPoint(x: 0, y: max(0, min(top * scale, contentSize.height - bounds.height)))
        }
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var parent: PencilSurface
        var activeTools: InkTools?
        var writing = false

        init(_ parent: PencilSurface) { self.parent = parent }

        func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) { writing = true }

        func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
            writing = false
            parent.commit(canvasView.drawing)
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !writing, parent.drawing != canvasView.drawing else { return }
            parent.commit(canvasView.drawing)
        }
    }
}
