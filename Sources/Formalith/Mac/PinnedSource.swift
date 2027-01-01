import PDFKit
import AppKit

extension Library {
    func pin(_ link: Reference, rectangle: String?, quote: String?) throws -> Reference {
        let item = try dereference(link)
        guard let source = item.record.content.source, let original = source.original,
              let number = link.page, number > 0, number <= source.readingPages,
              link.unit == nil || source.units.contains(where: { $0.id == link.unit && $0.first <= number && number <= $0.last }) else {
            throw Problem.message("Choose a local copy, page and matching unit.")
        }
        var reference = link
        if let rectangle {
            let parts = rectangle.split(separator: ",", omittingEmptySubsequences: false)
            let n = parts.compactMap { Double(String($0).trimmed) }
            guard source.isPDF, parts.count == 4, n.count == 4, n.allSatisfy(\.isFinite),
                  n[0] >= 0, n[1] >= 0, n[2] >= 1, n[3] >= 1,
                  let page = PDFDocument(data: try vault.data(original))?.page(at: number - 1) else {
                throw Problem.message("Use x,y,width,height in points from the top left of the page.")
            }
            let bounds = page.bounds(for: .cropBox)
            let rect = page.pageRect(fromTopLeft: CGRect(x: n[0], y: n[1], width: n[2], height: n[3]))
            guard bounds.contains(rect), var region = SelectionRegion.capture(page: page, crop: rect) else {
                throw Problem.message("Select a rectangle within the page.")
            }
            region.snapshot = try vault.put(region.png(from: page))
            reference.region = region
            reference.quote = page.selection(for: rect)?.string?.pdfReadingText?.trimmed ?? ""
        }
        if let quote = quote?.nonempty {
            let text = try rectangle != nil ? reference.quote : self.text(from: source, page: number)
            guard text.contains(quote) else { throw Problem.message("The selected page or region does not contain that quotation.") }
            reference.quote = quote
        }
        return reference
    }

    func restoreOriginal(_ url: URL, for ref: Reference) throws -> URL? {
        guard let expected = ref.sourceDigest else { throw Problem.message("This reference has no recorded file digest.") }
        let data = try Data(contentsOf: url)
        guard data.digest == expected else {
            throw Problem.message("This is a different file. No changes were made. Choose the exact copy with SHA-256 \(expected).")
        }
        return try vault.restoreAsset(data, record: ref.record, revision: ref.revision, digest: expected)
    }
}

extension Desk {
    func nextReading(after turn: Turn) -> ReadingRange? {
        let empty = attachment == nil && readAlong.isEmpty
        let restored = attachment == turn.passage && readAlong == (turn.companions ?? [])
        guard empty || restored, let source = turn.passage?.record, !excludedContext.contains(source),
              composer.trimmed.isEmpty, preparedQuestion == nil, retryOf == nil, replyingTo == nil,
              sketch == nil, drawing == nil, extraContext.isEmpty else { return nil }
        return turn.nextPages(in: state)
    }

    func prepareReading(_ range: ReadingRange, reveal: Bool = false) throws {
        let advancing = chat?.record.content.conversation?.turns.last.flatMap { nextReading(after: $0) } == range
        guard preparedQuestion == nil, retryOf == nil, replyingTo == nil, readAlong.isEmpty || advancing else {
            throw Problem.message("Finish or detach the current reading before choosing another range.")
        }
        guard !excludedContext.contains(range.first.record) else {
            throw Problem.message("This reading is excluded. Check Context before attaching it.")
        }
        try flush()
        let library = try store()
        let source = try library.get(range.first.record)
        guard !source.record.archived, source.revision == range.first.revision else {
            throw Problem.message("Reopen the current edition before choosing a range.")
        }
        let images = try library.pageImages(range.first, through: range.pages.upperBound)
        let empty = composer.trimmed.isEmpty
        askAbout(images.first, empty ? range.question : nil, mode: empty ? .teach : nil)
        readAlong = images.rest
        clip = images.first
        if reveal { openReference(images.first, fromInspector: selected?.kind != .conversation) }
    }

    func restoreOriginal(_ ref: Reference) {
        let picker = NSOpenPanel()
        picker.message = "Choose the original file. Formalith will check every byte against the saved digest before restoring the copy."
        picker.prompt = "Restore exact copy"
        guard picker.runModal() == .OK, let url = picker.url else { return }
        perform("Restore original", record: ref.record) { [self] library in
            let backup = try await Task.detached { try library.restoreOriginal(url, for: ref) }.value
            await refresh()
            if let backup { tell("Damaged copy preserved in " + backup.deletingLastPathComponent().lastPathComponent) }
            else if state.available(ref) { tell("Exact copy restored") }
            else { tell("Original available. Other files are still missing.") }
        }
    }

    func noteFromReading(_ ref: Reference, title: String) {
        attempt {
            try flush()
            let note = Note(originGoal: goal, blocks: [Block(citations: [ref])], sources: [ref])
            let name = [title, ref.locator.nonempty].compactMap { $0 }.joined(separator: " · ")
            let targets = goal.map { [$0] } ?? []
            let saved = try add(Record(title: name, content: .note(note), goals: targets,
                                       subjects: state.current[ref.record]?.record.subjects ?? []))
            if display.center >= 925 && ref.record != saved.id { pin(ref.record) }
        }
    }
}
