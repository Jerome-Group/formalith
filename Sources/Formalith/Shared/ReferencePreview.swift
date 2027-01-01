import PDFKit

struct ReferencePreview: Sendable {
    let text: String
    var image: Data?
    var source: String
    var continues = false
    var typeset = false

    enum Presentation { case excerpt, quoted, location }

    func presentation(in paragraph: String) -> Presentation {
        guard !continues, let statement = NamedStatement.statementText(text) else { return .excerpt }
        if statement.body.isEmpty { return image == nil ? .location : .excerpt }
        guard let displayed = NamedStatement.statementText(paragraph), displayed == statement else { return .excerpt }
        return .quoted
    }

    static func linkedStatement(_ link: PDFAnnotation) -> Self? {
        guard let page = link.page, let document = page.document,
              let destination = (link.action as? PDFActionGoTo)?.destination ?? link.destination,
              let target = destination.page, target.document === document,
              let label = page.selection(for: link.bounds)?.string?.trimmed, !label.isEmpty,
              let text = target.string else { return nil }
        let key = NamedStatement.key(label)
        let number = label.wholeMatch(of: #/\d+(?:\.\d+)+/#)
        guard key != nil || number != nil else { return nil }
        let matches = NamedStatement.find(in: text).filter { entry in
            if let key { return NamedStatement.key(entry.name) == key }
            return entry.name.hasSuffix(" " + label)
        }
        guard matches.count == 1, let statement = matches.first,
              let selection = target.selection(for: NSRange(statement.range, in: text)),
              let first = selection.selectionsByLine().first,
              abs(first.bounds(for: target).maxY - destination.point.y) <= 36,
              let crop = selection.preview(on: target) else { return nil }
        let source = statement.name + " · p. " + String(document.index(for: target) + 1)
        return Self(text: String(text[statement.range]), image: crop, source: source)
    }

    private static func noteStatement(_ statement: NamedStatement, at index: Int, in blocks: [Block]) -> String {
        let block = blocks[index]
        let title = String(block.text[statement.range])
        guard block.role == .heading, let label = NamedStatement.statementText(title), label.body.isEmpty,
              block.text[statement.range.upperBound...].allSatisfy(\.isWhitespace),
              let next = blocks.dropFirst(index + 1).first else { return title }
        let kind = label.key.prefix(while: { $0 != " " })
        switch next.role {
        case .paragraph, .equation: break
        case .definition where kind == "definition": break
        case .theorem where ["lemma", "theorem", "proposition", "corollary"].contains(kind): break
        default: return title
        }
        let joined = title + "\n\n" + (next.role == .equation ? next.markdown : next.text)
        guard let first = NamedStatement.find(in: joined).first else { return title }
        return String(joined[first.range])
    }

    static func load(_ ref: Reference, in library: Library) throws -> Self {
        let saved = try library.dereference(ref)
        guard saved.contains(ref) else { throw Problem.message("The cited location is unavailable.") }
        let excerpt: String
        var image: Data?
        var origin = saved.caption(for: ref)
        if let source = saved.record.content.source, let page = ref.page, let original = source.original {
            let data = try library.vault.data(original)
            let document = source.isPDF ? PDFDocument(data: data) : nil
            let pdf = document?.page(at: page - 1)
            defer { withExtendedLifetime(document) {} }
            let anchor = saved.readingAnchor(ref)
            let native = pdf?.string?.pdfReadingText
            let nativeMatch = native.flatMap { NamedStatement.passage(anchor.quote, in: $0) }
            let transcription = nativeMatch == nil ? source.transcription(page) : nil
            let text = transcription?.passage ?? native ?? (source.isReadingText ? Catalog.decodeText(data) : nil)
            if let region = ref.region, let pdf {
                image = try region.png(from: pdf)
                excerpt = ref.quote
            } else if let text {
                let range: Range<String.Index>
                if let exact = nativeMatch ?? NamedStatement.passage(anchor.quote, in: text) {
                    range = exact
                } else if anchor.quote.isEmpty {
                    range = text.startIndex..<text.endIndex
                } else {
                    throw Problem.message("Open the cited page to check the exact wording.")
                }
                excerpt = String(text[range])
                if let transcription { origin += " · " + transcription.label }
                if transcription == nil, let pdf, !anchor.quote.isEmpty, excerpt.count <= 1200,
                   let selection = pdf.selection(for: NSRange(range, in: text)) {
                    image = selection.preview(on: pdf)
                }
            } else {
                throw Problem.message("Page text unavailable. Open the original to read it.")
            }
        } else if let note = saved.record.content.note {
            if let index = note.blocks.firstIndex(where: { $0.id == ref.block }) {
                let block = note.blocks[index]
                if block.role != .code, let statement = try NamedStatement.unique(in: block.text, matching: ref.quote) {
                    excerpt = noteStatement(statement, at: index, in: note.blocks)
                } else if NamedStatement.key(ref.quote) != nil,
                          NamedStatement.passage(ref.quote, in: block.text) == nil {
                    throw Problem.message("Open the cited note to check the exact statement.")
                } else { excerpt = block.text }
            } else {
                let body = note.blocks.prefix(while: { $0.role != .proof }).map(\.text).joined(separator: "\n\n")
                if let statement = try NamedStatement.unique(in: body, matching: ref.quote) {
                    excerpt = String(body[statement.range])
                } else { excerpt = body }
            }
        } else if let dialogue = saved.record.content.conversation,
                  let turn = ref.block.map({ id in dialogue.turns.first { $0.id == id } }) ?? dialogue.turns.last {
            excerpt = [turn.question, turn.reviewedAnswer].joined(separator: "\n\n")
        } else if let file = ref.file, let text = saved.record.content.project?.files[file]?.text {
            let start = max(0, (ref.line ?? 1) - 1)
            excerpt = text.components(separatedBy: "\n").dropFirst(start).prefix(12).joined(separator: "\n")
        } else {
            excerpt = ref.quote.nonempty ?? saved.record.text
        }
        let limit = 1200
        return Self(text: String(excerpt.prefix(limit)), image: image, source: origin,
                    continues: excerpt.count > limit,
                    typeset: [.note, .conversation, .exercise].contains(saved.kind) || saved.record.content.source?.isReadingText == true)
    }
}

private extension PDFSelection {
    func preview(on page: PDFPage) -> Data? {
        let area = bounds(for: page).insetBy(dx: -5, dy: -4)
        return try? SelectionRegion.capture(page: page, crop: area)?.png(from: page)
    }
}
