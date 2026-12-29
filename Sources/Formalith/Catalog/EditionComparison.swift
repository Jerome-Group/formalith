import PDFKit

extension Library {
    func compareEditions(of id: UUID, with replacement: Source) throws -> [Source.EditionLink]? {
        guard replacement.isPDF, let digest = replacement.original else { return nil }
        let state = try read()
        var cited: [String: [Int: Reference]] = [:]
        for item in state.active {
            for reading in item.record.readingGroups {
                for ref in reading.refs where ref.record == id && state.available(ref) {
                    guard let file = ref.sourceDigest, file != digest, let page = ref.page, page > 0 else { continue }
                    cited[file, default: [:]][page] = Reference(record: id, revision: ref.revision, page: page, sourceDigest: file)
                }
            }
        }
        guard !cited.isEmpty, let book = PDFDocument(data: try vault.data(digest)) else { return nil }
        let scanLimit = 2_000
        let complete = book.pageCount <= scanLimit
        var pages: [String: [Int]] = [:]
        for index in 0..<min(scanLimit, book.pageCount) {
            try Task.checkCancellation()
            if let text = autoreleasepool(invoking: { book.page(at: index)?.textFingerprint }) {
                pages[text, default: []].append(index + 1)
            }
        }
        var links = [Source.EditionLink]()
        var imagesRemaining = 96
        for file in cited.keys.sorted() {
            let original = (try? vault.data(file)).flatMap { PDFDocument(data: $0) }
            for (number, ref) in (cited[file] ?? [:]).sorted(by: { $0.key < $1.key }) {
                try Task.checkCancellation()
                let link: Source.EditionLink = autoreleasepool {
                    let old = original?.page(at: number - 1)
                    let options = old?.textFingerprint.flatMap { pages[$0] } ?? []
                    var result = Source.EditionLink(original: ref, destination: digest, candidates: options,
                                                    comparison: "The page text changed or could not be extracted.", route: .choose)
                    if !complete {
                        result.comparison = "Only the first \(scanLimit) pages were compared."
                    } else if options.count > 1 {
                        result.comparison = "Several pages have the same text."
                    } else if let number = options.first, let old, let new = book.page(at: number - 1) {
                        if imagesRemaining == 0 {
                            result.comparison = "The text matches. Check the layout and mathematical symbols."
                        } else {
                            imagesRemaining -= 1
                            if old.matchesAppearance(of: new) {
                                result.comparison = "Unique page text and identical page rendering at 144 dpi."
                                result.route = .automatic(number)
                            } else {
                                result.comparison = "The text matches but the page rendering differs or is unavailable."
                            }
                        }
                    }
                    return result
                }
                links.append(link)
            }
        }
        return links.isEmpty ? nil : links
    }
}

private extension PDFPage {
    var textFingerprint: String? {
        guard let text = string, text.nonempty != nil else { return nil }
        return text.utf8Data.digest
    }

    func matchesAppearance(of other: PDFPage) -> Bool {
        let bounds = bounds(for: .cropBox)
        guard bounds == other.bounds(for: .cropBox), rotation == other.rotation, annotations.isEmpty, other.annotations.isEmpty,
              let pageRef, let next = other.pageRef, bounds.width >= 1, bounds.height >= 1,
              bounds.width <= 1_800, bounds.height <= 1_800, let first = pageRef.renderedPage(bounds) else { return false }
        return first == next.renderedPage(bounds)
    }
}

private extension CGPDFPage {
    func renderedPage(_ bounds: CGRect) -> String? {
        let width = Int(ceil(bounds.width * 2))
        let height = Int(ceil(bounds.height * 2))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: 2, y: 2)
        context.translateBy(x: -bounds.minX, y: -bounds.minY)
        context.drawPDFPage(self)
        guard let data = context.data else { return nil }
        return withExtendedLifetime(context) {
            Data(bytesNoCopy: data, count: height * context.bytesPerRow, deallocator: .none).digest
        }
    }
}

extension Record {
    func decidingPage(_ link: Source.EditionLink, page: Int?, reason: String) throws -> Record {
        guard case .source(var source) = content, let i = source.editionLinks?.firstIndex(of: link),
              let why = reason.nonempty, page.map({ $0 > 0 && $0 <= source.pages }) ?? true else {
            throw Problem.message("Check the latest edition, choose an available page and give a reason.")
        }
        source.editionLinks?[i].route = page.map { .page($0, why) } ?? .original(why)
        var result = self
        result.content = .source(source)
        return result
    }
}

extension LibraryState {
    var pageReviews: [(Saved, Source.EditionLink)] {
        records(.source).flatMap { item in
            (item.record.content.source?.editionLinks ?? []).filter { $0.route == .choose }.map { (item, $0) }
        }
    }

    func readingLocation(_ ref: Reference) -> Reference? {
        guard available(ref), waiting[ref.record] == nil, conflicts[ref.record] == nil,
              let item = current[ref.record], !item.record.archived else { return nil }
        return item.readingLocation(for: ref)
    }
}
