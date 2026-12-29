import Foundation

struct Place: Sendable {
    let title: String
    let detail: String
    let target: Reference

    static func outline(_ item: Saved) -> [Place] {
        switch item.record.content {
        case .source(let source):
            return source.units.map { Place(title: $0.title, detail: $0.label, target: item.reference(page: $0.first, unit: $0.id)) }
        case .note(let note):
            return note.blocks.enumerated().map { number, block in
                Place(title: block.text.nonempty?.clipped(180) ?? "Empty section", detail: "\(number + 1) · \(block.role.rawValue)",
                      target: item.reference(block: block.id))
            }
        case .goal(let goal):
            return goal.path.compactMap { step in
                step.source.map { Place(title: step.title, detail: step.stage.rawValue + " · " + $0.locator, target: $0) }
            }
        case .project(let project):
            let files = project.files.keys.sorted().filter { project.files[$0]?.text != nil }
            var rows = files.map { Place(title: $0, detail: $0 == project.root ? "Entry file" : "File", target: item.reference(file: $0)) }
            var bytes = 2_000_000
            let starts: [String]
            switch project.language {
            case .manuscript:
                starts = ["\\chapter", "\\part", "\\section", "\\subsection", "\\subsubsection", "\\label", "\\begin{theorem", "\\begin{lemma", "\\begin{proposition", "\\begin{definition"]
            case .lean:
                starts = ["theorem ", "lemma ", "example ", "def ", "abbrev ", "inductive ", "structure ", "namespace ", "class ", "instance ", "axiom "]
            default: starts = ["def ", "class ", "async def "]
            }
            for file in files {
                if Task.isCancelled { return [] }
                guard let text = project.files[file]?.text, text.utf8.count <= bytes else { continue }
                bytes -= text.utf8.count
                for (index, line) in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
                    let trimmed = line.drop(while: \.isWhitespace)
                    if starts.contains(where: { trimmed.hasPrefix($0) }) {
                        rows.append(Place(title: String(trimmed.prefix(150)), detail: "\(file) · \(index + 1)",
                                          target: item.reference(file: file, line: index + 1)))
                    }
                }
            }
            return rows
        default: return []
        }
    }

    static func numbered(_ input: String, in item: Saved, file: String?) -> [Place]? {
        let parts = input.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard let last = parts.last, let number = Int(last) else { return nil }
        guard number > 0 else { return [] }
        switch item.record.content {
        case .source(let source) where source.isPDF:
            guard number <= source.pages else { return [] }
            return [Place(title: "Page \(number)", detail: item.title, target: item.reference(page: number))]
        case .project(let project):
            let names = parts.count == 2 && !parts[0].isEmpty ?
                project.files.keys.sorted().filter { $0.localizedCaseInsensitiveContains(String(parts[0])) } : [file ?? project.root]
            return names.compactMap { name in
                guard let text = project.files[name]?.text else { return nil }
                var line = 1
                for char in text {
                    if line == number { break }
                    if char.isNewline { line += 1 }
                }
                guard line == number else { return nil }
                return Place(title: name, detail: "Line \(number)", target: item.reference(file: name, line: number))
            }
        case .note(let note):
            guard number <= note.blocks.count else { return [] }
            let block = note.blocks[number - 1]
            return [Place(title: block.text.nonempty?.clipped(150) ?? block.role.rawValue, detail: "Section \(number)", target: item.reference(block: block.id))]
        default: return nil
        }
    }
}
