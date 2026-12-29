import Foundation

struct MapLayout {
    static let node = CGSize(width: 188, height: 76)
    static let overview = "overview"
    let size: CGSize
    let points: [String: CGPoint]
    let fit: CGFloat

    static func pageSize(_ size: CGSize) -> Int {
        let across = size.width >= 628 ? 2 : 1
        return across * max(2, min(6, Int((size.height - 12) / 92)))
    }

    init(size: CGSize, center: String, nodes: [String], pins: [String: CGPoint]) {
        self.size = size
        let single = size.width < 628
        let spread = single ? 122 : min(464, max(222, (size.width - 250) * 0.42))
        let rows = max(1, single ? nodes.count : (nodes.count + 1) / 2)
        let spacing = min(140, max(94, (size.height - 28) / CGFloat(rows)))
        let visible = Set(nodes + [center])
        var points = pins.filter { visible.contains($0.key) && $0.value.x.isFinite && $0.value.y.isFinite }
        func place(_ key: String, _ x: CGFloat, _ y: CGFloat) {
            if points[key] != nil { return }
            let column = points.values.filter { abs($0.x - x) < Self.node.width + 8 }
            let gap = Self.node.height + 8
            let slots = [y] + column.flatMap { [$0.y - gap, $0.y + gap] }
            let nearest = slots.filter { slot in column.allSatisfy { abs($0.y - slot) >= gap - 0.01 } }
                .min { a, b in abs(a - y) == abs(b - y) ? a < b : abs(a - y) < abs(b - y) }
            points[key] = CGPoint(x: x, y: nearest ?? y)
        }
        place(center, single && !nodes.isEmpty ? -spread : 0, 0)
        for (i, key) in nodes.enumerated() {
            let left = !single && i.isMultiple(of: 2)
            let count = single || left ? rows : nodes.count / 2
            let row = single ? i : i / 2
            place(key, left ? -spread : spread, (CGFloat(row) - CGFloat(count - 1) / 2) * spacing)
        }
        self.points = points
        let x = points.values.map { abs($0.x) }.max() ?? 0
        let y = points.values.map { abs($0.y) }.max() ?? 0
        fit = min(1, max(1, size.width) / (x * 2 + Self.node.width + 24),
                  max(1, size.height) / (y * 2 + Self.node.height + 24))
    }

    func confined(_ p: CGPoint) -> CGPoint {
        let x = max(0, (size.width - Self.node.width) / 2 - 12)
        let y = max(0, (size.height - Self.node.height) / 2 - 12)
        return CGPoint(x: min(x, max(-x, p.x)), y: min(y, max(-y, p.y)))
    }

    func next(from key: String, dx: CGFloat, dy: CGFloat) -> String? {
        guard let start = points[key] else { return nil }
        var best: (id: String, score: CGFloat)?
        for (id, point) in points {
            let x = point.x - start.x, y = point.y - start.y
            let advance = x * dx + y * dy
            guard advance > 0 else { continue }
            let score = advance + abs(x * dy - y * dx) * 1.8
            if let prior = best, prior.score < score || (prior.score == score && prior.id < id) { continue }
            best = (id, score)
        }
        return best?.id
    }
}

struct MapSnapshot: Codable, Equatable {
    let center: String
    let points: [String: CGPoint]
    let pins: [String: CGPoint]
    let zoom: CGFloat
    let focus: String?
    let visible: [Reference]
}

struct MapCamera {
    var zoom: CGFloat = 1
    var offset = CGSize.zero
    var page = 0
    var display = MapGraph.Display.together
    var query = ""
    var all = false
    var tentative = true
    var focused: String?
}

struct MapPins {
    let key: String
    var defaults = UserDefaults.standard

    func read() -> [String: CGPoint] {
        guard let data = defaults.data(forKey: key) else { return [:] }
        return (try? Codec.decode([String: CGPoint].self, data)) ?? [:]
    }

    func save(_ pins: [String: CGPoint]) {
        if pins.isEmpty { defaults.removeObject(forKey: key) }
        else if let data = try? Codec.encode(pins) { defaults.set(data, forKey: key) }
    }
}
