import Foundation

struct NotebookDocument {
    enum CellType: String, CaseIterable { case code, markdown, raw }
    typealias Fields = [String: Any]
    private var document: Fields
    private(set) var cells: [Fields]

    init(_ text: String) throws {
        guard let object = try JSONSerialization.jsonObject(with: text.utf8Data) as? Fields,
              object["nbformat"] as? Int == 4, let cells = object["cells"] as? [Fields],
              cells.allSatisfy({ Self.lines($0["source"]) != nil && Self.type($0) != nil })
        else { throw Problem.message("Expected a Jupyter notebook in nbformat 4. Edit the source to repair it.") }
        self.cells = cells
        self.document = object
        document.removeValue(forKey: "cells")
    }

    static func lines(_ raw: Any?) -> String? {
        if let array = raw as? [String] { return array.joined() }
        return raw as? String
    }

    static func formattedOutput(_ data: Fields) -> String? {
        guard var tex = lines(data["text/latex"])?.nonempty else { return lines(data["text/markdown"])?.nonempty }
        for (start, end) in [("$$", "$$"), ("$", "$"), ("\\[", "\\]"), ("\\(", "\\)")]
            where tex.hasPrefix(start) && tex.hasSuffix(end) {
            let content = tex.dropFirst(start.count).dropLast(end.count)
            if content.contains(end) { return tex }
            guard let body = String(content).nonempty else { return nil }
            tex = body
            break
        }
        return "$$\n" + tex + "\n$$"
    }

    static func type(_ cell: Fields) -> CellType? {
        CellType(rawValue: cell["cell_type"] as? String ?? "")
    }

    var kernel: String { ((document["metadata"] as? Fields)?["kernelspec"] as? Fields)?["name"] as? String ?? "python3" }

    func language(at index: Int) -> String {
        guard cells.indices.contains(index) else { return "" }
        switch Self.type(cells[index]) {
        case .markdown: return "md"
        case .code:
            let name = kernel.lowercased()
            if name.hasPrefix("sage") { return "sage" }
            return name.hasPrefix("python") ? "py" : name
        default: return "txt"
        }
    }

    mutating func setKernel(_ name: String) {
        var meta = document["metadata"] as? Fields ?? [:]
        meta["kernelspec"] = ["name": name, "display_name": name]
        document["metadata"] = meta
        clear(from: 0)
    }

    mutating func insert(_ type: CellType, at index: Int) {
        guard index >= 0, index <= cells.count else { return }
        cells.insert(["cell_type": type.rawValue, "id": UUID().uuidString, "metadata": Fields(), "source": ""], at: index)
        clear(from: index)
    }

    mutating func remove(_ index: Int) {
        guard cells.indices.contains(index) else { return }
        cells.remove(at: index)
        clear(from: index)
    }

    mutating func move(_ index: Int, by offset: Int) {
        let other = index + offset
        guard cells.indices.contains(index), cells.indices.contains(other) else { return }
        cells.swapAt(index, other)
        clear(from: min(index, other))
    }

    mutating func update(_ index: Int, source: String, type: CellType) {
        guard cells.indices.contains(index) else { return }
        cells[index]["source"] = source
        cells[index]["cell_type"] = type.rawValue
        if type != .code {
            cells[index].removeValue(forKey: "outputs")
            cells[index].removeValue(forKey: "execution_count")
        }
        clear(from: index)
    }

    mutating func clear(from start: Int) {
        for index in cells.indices where index >= start && Self.type(cells[index]) == .code {
            cells[index]["outputs"] = []
            cells[index]["execution_count"] = NSNull()
        }
    }

    func data(through index: Int? = nil, clearOutputs: Bool = false) throws -> Data {
        var copy = self
        if clearOutputs { copy.clear(from: 0) }
        if let index {
            guard cells.indices.contains(index) else { throw Problem.message("Selected notebook cell no longer exists.") }
            copy.cells = Array(copy.cells.prefix(index + 1))
        }
        copy.document["cells"] = copy.cells
        return try JSONSerialization.data(withJSONObject: copy.document, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }
}
