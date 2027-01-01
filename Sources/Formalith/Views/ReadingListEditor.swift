import SwiftUI

struct ReadingListEditor: View {
    @EnvironmentObject private var desk: Desk
    let list: [CourseReading]
    let update: ([CourseReading]) -> Void
    @State private var selected: Reference?
    @State private var editing: CourseReading?
    @State private var title = ""
    @State private var first = ""
    @State private var last = ""
    @State private var stop = ""
    @State private var warning: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack {
                Text("Reading list").fontWeight(.medium)
                Spacer()
                SourceMenu(sources: sources, title: "Add reading") { choose($0) }
                    .fixedSize().disabled(selected != nil)
            }
            ForEach(list, id: \.self) { entry in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(mathLabel: entry.title)
                        Text(entry.location + (entry.stopBefore.map { " · Stop before “\($0)”" } ?? ""))
                            .font(.callout).foregroundStyle(Theme.secondary)
                    }
                    Spacer()
                    Glyph("Edit reading", "pencil") { choose(entry.start, entry: entry) }
                    Glyph("Remove from list", "minus.circle") { update(list.filter { $0 != entry }) }
                }.disabled(selected != nil)
            }
            if let ref = selected, let source = desk.state.current[ref.record] {
                Text(source.title).font(.callout).foregroundStyle(Theme.secondary)
                TextField("Section title", text: $title).field()
                if source.record.content.source?.isPDF == true {
                    HStack {
                        Text("PDF pages")
                        TextField("First", text: $first).field().frame(width: 65)
                        Text("to")
                        TextField("Last", text: $last).field().frame(width: 65)
                    }
                    TextField("Stop before heading on last page (optional)", text: $stop).field()
                }
                HStack {
                    Button(editing == nil ? "Add to list" : "Save reading") { save(ref) }
                    Button("Cancel") { reset() }
                }
            }
            if let warning { Text(warning).foregroundStyle(Theme.warning) }
        }
    }

    private var sources: [Saved] {
        desk.state.records(.source).filter {
            guard let book = $0.record.content.source else { return false }
            return book.original != nil && (book.isPDF || book.isReadingText)
        }
    }

    private func reset() {
        selected = nil
        editing = nil
        warning = nil
    }

    private func choose(_ ref: Reference, entry: CourseReading? = nil) {
        guard let book = desk.state.current[ref.record], let source = book.record.content.source,
              book.revision == ref.revision else {
            warning = "This edition changed. Add the section from the current source."
            return
        }
        warning = nil
        selected = ref
        editing = entry
        let unit = source.units.first { $0.id == ref.unit }
        title = entry?.title ?? unit?.title ?? book.title
        first = source.isPDF ? String(ref.page ?? 1) : ""
        last = source.isPDF ? String(entry?.through ?? unit?.last ?? ref.page ?? source.pages) : ""
        stop = entry?.stopBefore ?? ""
    }

    private func save(_ ref: Reference) {
        do {
            let request = ReadingAssignment(title: title, record: ref.record, revision: ref.revision,
                                            page: Int(first.trimmed), through: Int(last.trimmed),
                                            stopBefore: stop.nonempty, unit: ref.unit)
            let entry = try request.resolve(in: desk.state)
            var next = list
            if let editing, let index = next.firstIndex(of: editing) { next[index] = entry }
            else { next.append(entry) }
            try CourseReading.validate(next)
            update(next)
            reset()
        } catch { warning = error.localizedDescription }
    }
}
