import PencilKit
import SwiftUI

extension PKDrawing {
    func applying(_ tool: InkTools, along path: [CGPoint]) -> PKDrawing {
        guard let first = path.first else { return self }
        if tool.tool == .eraser {
            let radius: CGFloat = 12
            let hitArea = path.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
                .insetBy(dx: -radius, dy: -radius)
            let remaining = strokes.filter { stroke in
                guard stroke.renderBounds.intersects(hitArea) else { return true }
                let points = stroke.path.interpolatedPoints(by: .distance(4))
                for sample in points {
                    let point = sample.location.applying(stroke.transform)
                    if hitArea.contains(point), path.contains(where: { hypot($0.x - point.x, $0.y - point.y) <= radius }) {
                        return false
                    }
                }
                return true
            }
            return PKDrawing(strokes: remaining)
        }
        let thickness = tool.thickness
        let ink = PKInk(tool.tool == .marker ? .marker : .pen, color: NSColor(tool.tint.color))
        let points = (path.count == 1 ? [first, first] : path).enumerated().map { index, location in
            PKStrokePoint(location: location, timeOffset: Double(index) / 90, size: CGSize(width: thickness, height: thickness),
                          opacity: 1, force: 1, azimuth: .zero, altitude: .pi / 2)
        }
        let stroke = PKStroke(ink: ink, path: PKStrokePath(controlPoints: points, creationDate: Date()))
        return PKDrawing(strokes: strokes + [stroke])
    }
}

struct MouseSurface: View {
    let drawing: PKDrawing
    let tools: InkTools
    let commit: (PKDrawing) -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var preview: CGImage?
    @State private var points: [CGPoint] = []

    var body: some View {
        GeometryReader { proxy in
            let scale = max(0.01, proxy.size.width / Sketch.page.width)
            ZStack {
                if let preview { Image(decorative: preview, scale: 1.3).resizable().allowsHitTesting(false) }
                Canvas { context, _ in
                    guard let start = points.first else { return }
                    context.scaleBy(x: scale, y: scale)
                    if tools.tool == .eraser, let point = points.last {
                        let ring = Path(ellipseIn: CGRect(x: point.x - 12, y: point.y - 12, width: 24, height: 24))
                        context.stroke(ring, with: .color(Theme.ink), lineWidth: 1.5)
                    } else {
                        var path = Path()
                        path.move(to: start)
                        path.addLines(points)
                        context.opacity = tools.tool == .marker ? 0.42 : 1
                        context.stroke(path, with: .color(tools.tint.swatch(dark: scheme == .dark)),
                                       style: StrokeStyle(lineWidth: tools.thickness, lineCap: .round, lineJoin: .round))
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { value in
                    let point = CGPoint(x: value.location.x / scale, y: value.location.y / scale)
                    guard Sketch.page.contains(point) else { return }
                    if let last = points.last {
                        let dx = point.x - last.x, dy = point.y - last.y
                        let distance = hypot(dx, dy)
                        if distance < 0.4 { return }
                        if tools.tool == .eraser {
                            for i in 1..<max(1, Int(distance / 5)) {
                                let fraction = CGFloat(i) * 5 / distance
                                points.append(CGPoint(x: last.x + dx * fraction, y: last.y + dy * fraction))
                            }
                        }
                    }
                    points.append(point)
                }
                .onEnded { _ in
                    commit(drawing.applying(tools, along: points))
                    points.removeAll(keepingCapacity: true)
                })
        }
        .onChange(of: drawing, initial: true) { render() }
        .onChange(of: scheme) { render() }
    }

    private func render() {
        preview = drawing.strokes.isEmpty ? nil : Sketch.render(drawing, in: Sketch.page, dark: scheme == .dark, scale: 1.3)
    }
}
