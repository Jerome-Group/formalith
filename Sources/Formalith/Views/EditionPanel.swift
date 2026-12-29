import SwiftUI

struct EditionPanel: View {
    @EnvironmentObject private var desk: Desk
    @Environment(\.dismiss) private var dismiss
    let item: Saved
    let link: Source.EditionLink
    @StateObject private var prior = ReaderController()
    @StateObject private var latest = ReaderController()
    @State private var reason = ""
    @State private var error = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SheetTop(item.title)
            HStack {
                Text(link.comparison).foregroundStyle(.secondary)
                Spacer()
                if link.candidates.count > 1 {
                    Menu("Matching pages") {
                        ForEach(link.candidates, id: \.self) { page in
                            Button("Page \(page)") { latest.go(page) }
                        }
                    }.fixedSize()
                }
            }
            HStack(spacing: 12) {
                column(prior, title: "Cited copy · " + link.original.locator)
                column(latest, title: "Current edition")
            }.frame(height: min(880, max(240, desk.viewport.height - 302)))
            Text("The original citation stays intact. Your choice sets where links from \(link.original.locator) open. Assess proof steps separately.")
                .font(.callout).foregroundStyle(.secondary)
            TextField("Reason for your choice", text: $reason).field()
            HStack {
                if !error.isEmpty { Text(error).foregroundStyle(Color.rust).lineLimit(2) }
                Spacer()
                Button("Keep original") { decide(nil) }
                Button("Link to page \(latest.page)") { decide(latest.page) }.buttonStyle(.borderedProminent)
                    .disabled(latest.document == nil || prior.document == nil)
            }.disabled(reason.nonempty == nil)
        }.sheetSurface(min(1480, max(820, desk.viewport.width - 120)))
        .task {
            guard let library = desk.library, let digest = link.original.sourceDigest, let old = link.original.page else { return }
            switch link.route {
            case .page(_, let text), .original(let text): reason = text
            default: break
            }
            do {
                let original = try await Task.detached { try library.vault.data(digest) }.value
                let current = try await Task.detached { try library.vault.data(link.destination) }.value
                try Task.checkCancellation()
                prior.load(original, page: old)
                latest.load(current, page: link.currentPage ?? link.candidates.first ?? old)
            } catch { self.error = error.localizedDescription }
        }
    }

    private func column(_ reader: ReaderController, title: String) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(title).fontWeight(.medium).lineLimit(1)
                Spacer()
                PDFControls(reader: reader)
            }
            if let issue = reader.error { Text(issue).foregroundStyle(Color.rust) }
            PDFSurface(reader: reader)
        }
    }

    private func decide(_ page: Int?) {
        do {
            try desk.flush()
            let record = try item.record.decidingPage(link, page: page, reason: reason)
            let saved = try desk.store().save(record, base: item.revision, author: "Page comparison")
            desk.accept(saved)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

struct EditionLinks: View {
    @EnvironmentObject var desk: Desk
    let item: Saved
    let links: [Source.EditionLink]
    var body: some View {
        DisclosureGroup("Pages from earlier editions · \(links.count)") {
            LazyVStack(alignment: .leading) {
                ForEach(links) { link in
                    Button {
                        desk.panel = .edition(item, link)
                    } label: {
                        HStack {
                            Text(link.original.revision.shortDigest).font(.caption.monospaced())
                            Text(link.original.locator)
                            Spacer()
                            if let current = link.currentPage {
                                Text("→ p. \(current) · " + (link.matched ? "Matched" : "Linked"))
                            } else {
                                Text(link.route == .choose ? "Compare…" : "Original")
                            }
                        }
                    }.buttonStyle(.link).help(link.comparison)
                }
            }
        }
    }
}
