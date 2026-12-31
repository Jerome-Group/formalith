import PDFKit
import SwiftUI

struct PDFContents: View {
    let source: Source
    let control: ReaderControl
    let count: Int
    let open: (SourceUnit) -> Void
    @State private var previews = false

    var body: some View {
        VStack(spacing: 0) {
            if !source.units.isEmpty {
                Picker("Browse PDF", selection: $previews) {
                    Text("Contents").tag(false)
                    Text("Pages").tag(true)
                }
                .pickerStyle(.segmented)
                .padding()
            }
            if previews || source.units.isEmpty {
                PagePreviews(control: control, count: count, horizontal: false)
            } else {
                contents
            }
        }
        .background(Theme.paper)
    }

    private var contents: some View {
        let active = source.uniqueUnit(on: control.page, preferred: control.unit)?.id
        return ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(source.units) { unit in
                        let selected = unit.id == active
                        Button {
                            open(unit)
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(mathLabel: unit.title).font(.subheadline).multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(source.printedPages?[String(unit.first)] ?? "\(unit.first)")
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            .foregroundStyle(selected ? Theme.accent : Theme.ink)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .frame(minHeight: 44)
                            .background(selected ? Theme.mist : .clear, in: RoundedRectangle(cornerRadius: 10))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .id(unit.id)
                    }
                }
                .padding(.horizontal, 8)
            }
            .onChange(of: active, initial: true) { _, id in
                if let id { scroll.scrollTo(id) }
            }
        }
    }
}

struct PagePreviews: View {
    let control: ReaderControl
    let count: Int
    let horizontal: Bool
    @State private var pages: PreviewPages?

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView(horizontal ? .horizontal : .vertical) {
                if let pages {
                    Group {
                        if horizontal {
                            LazyHStack(spacing: 12) { buttons(pages, side: 86) }
                        } else {
                            LazyVStack(spacing: 14) { buttons(pages, side: 164) }
                        }
                    }
                    .padding(10)
                    .onChange(of: control.page, initial: true) { _, number in
                        scroll.scrollTo(number, anchor: .center)
                    }
                }
            }
            .background(Theme.paper)
            .task { pages = PreviewPages(data: control.data) }
        }
    }

    private func buttons(_ pages: PreviewPages, side: CGFloat) -> some View {
        ForEach(1...count, id: \.self) { page in
            let selected = page == control.page
            Button {
                control.jump(page)
            } label: {
                VStack(spacing: 4) {
                    PageImage(pages: pages, number: page)
                        .frame(width: side, height: side)
                        .padding(3)
                        .overlay { RoundedRectangle(cornerRadius: 5).stroke(selected ? Theme.accent : .clear, lineWidth: 2) }
                    Text("\(page)").font(.caption.monospacedDigit()).foregroundStyle(selected ? Theme.accent : Theme.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Preview page \(page)")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .id(page)
        }
    }
}

private actor PreviewPages {
    let data: Data
    private var document: PDFDocument?

    init(data: Data) { self.data = data }

    func thumbnail(_ page: Int) -> UIImage? {
        guard !Task.isCancelled else { return nil }
        if document == nil { document = PDFDocument(data: data) }
        return document?.page(at: page - 1)?.thumbnail(of: CGSize(width: 164, height: 164), for: .cropBox)
    }
}

private struct PageImage: View {
    let pages: PreviewPages
    let number: Int
    @State private var thumbnail: UIImage?

    var body: some View {
        ZStack {
            if let thumbnail {
                Image(uiImage: thumbnail).resizable().scaledToFit().modifier(PDFPaperStyle())
            } else {
                Rectangle().fill(Theme.mist)
            }
        }
        .task {
            let image = await pages.thumbnail(number)
            if !Task.isCancelled { thumbnail = image }
        }
        .onDisappear { thumbnail = nil }
    }
}
