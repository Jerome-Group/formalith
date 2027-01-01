import Foundation
import PDFKit
import Vault

struct PageText: Identifiable, Sendable {
    let item: Saved
    let page: Int
    var batch = false
    var id: String { "\(item.revision)/\(page)" }
    var existing: Source.Transcription? { item.record.content.source?.transcription(page) }

    private func pdf(in library: Library) throws -> PDFDocument {
        guard let source = item.record.content.source, source.isPDF, let original = source.original,
              let pdf = PDFDocument(data: try library.vault.data(original)), page > 0, page <= pdf.pageCount else {
            throw Problem.message("Choose a local PDF and a valid page.")
        }
        return pdf
    }

    private func render(_ index: Int, in pdf: PDFDocument) throws -> Data {
        guard let number = pdf.page(at: index - 1) else { throw Problem.message("Page \(index) is unavailable.") }
        return try SelectionRegion(x: 0, y: 0, width: 1, height: 1).png(from: number)
    }

    func preview(in library: Library) async throws -> Data {
        try render(page, in: pdf(in: library))
    }

    func fillingMissing(in library: Library, through last: Int) async throws -> Record {
        guard var source = item.record.content.source, last >= page, last <= source.pages,
              page > 0, last - page < 24 else { throw Problem.message("Choose up to 24 pages in this PDF.") }
        let pdf = try pdf(in: library)
        for number in page...last {
            try Task.checkCancellation()
            if source.transcription(number) != nil { continue }
            if last > page && pdf.page(at: number - 1)?.string?.pdfReadingText != nil { continue }
            try autoreleasepool {
                let recognized = try PageOCR.recognize(render(number, in: pdf))
                if !recognized.trimmed.isEmpty {
                    try source.transcribe(page: number, recognized: recognized, text: recognized)
                }
            }
        }
        try Task.checkCancellation()
        guard source != item.record.content.source else {
            throw Problem.message("No new text was found. Use a region image or enter a transcription manually.")
        }
        var record = item.record
        record.content = .source(source)
        return record
    }

    func editing(recognized: String?, text: String?) throws -> Record {
        guard var source = item.record.content.source else { throw Problem.message("Choose a source.") }
        try source.transcribe(page: page, recognized: recognized, text: text)
        var record = item.record
        record.content = .source(source)
        return record
    }
}

extension CommandService {
    func transcribe(_ request: Invocation, args: CommandArguments) async throws -> Reply {
        let base = try args.required("base")
        let id = try args.id(args.argument(1))
        let item = try library.dereference(Reference(record: id, revision: base))
        guard let page = Int(try args.required("page")), let last = Int(args.option("through") ?? String(page)) else {
            throw Problem.message("Supply a page number.")
        }
        let target = PageText(item: item, page: page)
        let remove = args.values.contains("--remove")
        let text = args.option("text")
        let record: Record
        let author: String
        if remove || text != nil {
            guard last == page, !remove || text == nil else { throw Problem.message("Edit one page at a time.") }
            record = try target.editing(recognized: target.existing?.recognized, text: text)
            author = "CLI"
        } else {
            author = "Vision OCR · pp. \(page)–\(last)"
            if let earlier = try library.vault.receipt(request.operation) {
                guard earlier.author == author, earlier.record == id, earlier.parents == [base] else {
                    throw VaultError.operationReused(request.operation)
                }
                return try .success(RecordSummary(Saved(earlier), full: true))
            }
            record = try await target.fillingMissing(in: library, through: last)
        }
        try await prepare()
        try Task.checkCancellation()
        let saved = try library.save(record, base: base, author: author, operation: request.operation)
        return try .success(RecordSummary(saved, full: true))
    }
}
