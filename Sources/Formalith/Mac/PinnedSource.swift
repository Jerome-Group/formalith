import PDFKit
import AppKit

extension Library {
    func pageImages(_ ref: Reference, through last: Int? = nil) throws -> (first: Reference, rest: [Reference]) {
        let saved = try dereference(ref)
        guard saved.contains(ref), let first = ref.page, let source = saved.record.content.source,
              source.isPDF, let digest = source.original else {
            throw Problem.message("Choose a page of an available PDF.")
        }
        let end = last ?? first
        guard end >= first, end - first < 4, end <= source.pages,
              saved.contains(saved.reference(page: end, unit: ref.unit)),
              let document = PDFDocument(data: try vault.data(digest)), end <= document.pageCount else {
            throw Problem.message("Choose up to four consecutive pages in this reading.")
        }
        func capture(_ number: Int) throws -> Reference {
            try autoreleasepool {
                guard let page = document.page(at: number - 1) else {
                    throw Problem.message("The selected PDF page is unavailable.")
                }
                var region = SelectionRegion(x: 0, y: 0, width: 1, height: 1)
                region.snapshot = try vault.put(region.png(from: page))
                return saved.reference(page: number, unit: ref.unit, region: region)
            }
        }
        return try (capture(first), (first..<end).map { try capture($0 + 1) })
    }

    func pin(_ link: Reference, rectangle: String?, quote: String?) throws -> Reference {
        let item = try dereference(link)
        guard let source = item.record.content.source, let original = source.original,
              let number = link.page, number > 0, number <= max(1, source.pages),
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
