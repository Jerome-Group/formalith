import SwiftUI

struct ReadingPathBuilder: View {
    @EnvironmentObject private var desk: Desk
    let item: Saved
    @State private var selected: [ReadingPart] = []
    @State private var search = ""
    @State private var together = false
    @State private var reason = ""
    @State private var all = false
    @State private var pages: [UUID: Int] = [:]

    private var sources: [Saved] {
        desk.state.records(.source, goal: all ? nil : item.id).filter { item in
            search.isEmpty || item.title.localizedCaseInsensitiveContains(search) ||
            item.record.content.source?.units.contains(where: { $0.title.localizedCaseInsensitiveContains(search) }) == true
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            SheetTop("Readings for " + item.title)
            HStack {
                TextField("Book, lecture or unit", text: $search).textFieldStyle(.roundedBorder)
                Toggle("All sources", isOn: $all)
            }
            HStack(alignment: .top) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if sources.isEmpty {
                            Text("No matching sources here. Try all sources or import a document.").foregroundStyle(.secondary)
                        }
                        ForEach(sources) { source in
                            if let book = source.record.content.source {
                                Text(mathLabel: source.title).fontWeight(.medium)
                                HStack {
                                    Text(book.type.rawValue + " · p.")
                                    let page = pages[source.id] ?? 1
                                    TextField("Page", value: Binding(get: { page }, set: { pages[source.id] = $0 }), format: .number)
                                        .frame(width: 53)
                                    Text("/ \(max(book.pages, 1))")
                                    Spacer()
                                    choose(ReadingPart(record: source.id, revision: source.revision, page: page))
                                        .disabled(page < 1 || page > max(book.pages, 1))
                                }.foregroundStyle(.secondary)
                                ForEach(book.units) { unit in
                                    HStack {
                                        Text(mathLabel: unit.title).lineLimit(2)
                                        Spacer()
                                        Text(unit.label).font(.caption).foregroundStyle(.secondary)
                                        choose(ReadingPart(record: source.id, revision: source.revision, unit: unit.id))
                                    }
                                }
                                Divider()
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.tableSurface()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionTitle(together ? "One step" : "New steps", selected.count)
                        if selected.isEmpty {
                            Text("Choose readings on the left. Their order here determines the order in your path.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(Array(selected.enumerated()), id: \.element) { index, part in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(together ? index == 0 ? "Main reading" : "Companion" : "Step \(index + 1)").subhead()
                                    Spacer()
                                    Glyph("Earlier", "arrow.up") { move(part, -1) }.disabled(index == 0)
                                    Glyph("Later", "arrow.down") { move(part, 1) }.disabled(index + 1 == selected.count)
                                    Glyph("Remove", "minus.circle") { selected.removeAll { $0 == part } }
                                }
                                if let pair = try? part.resolve(in: desk.state) {
                                    Text(pair.1)
                                    if part.unit != nil { Text(mathLabel: desk.state.caption(pair.0)).font(.caption).foregroundStyle(.secondary) }
                                } else { Text("Edition changed. Reselect this unit.").foregroundStyle(Color.rust) }
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.tableSurface().frame(width: 280)
            }.frame(height: min(375, desk.viewport.height * 0.43))
            Toggle("Read these together in one step", isOn: $together)
            Text(together ? "Start from the main unit. Teach me also attaches the opening page of each companion." : "Append up to 40 steps. You can edit each one later.")
                .font(.callout).foregroundStyle(.secondary)
            TextField("Why these readings?", text: $reason).textFieldStyle(.roundedBorder)
            HStack {
                if together && selected.count > 4 { Text("Choose up to four readings together.").foregroundStyle(Color.rust) }
                Spacer()
                Button("Cancel") { desk.panel = nil }.keyboardShortcut(.cancelAction)
                Button("Append to path") {
                    desk.attempt {
                        let library = try desk.store()
                        let next = try library.read().appendingPath(to: item, parts: selected, together: together, reason: reason, operation: UUID())
                        desk.accept(try library.save(next, base: item.revision))
                        desk.panel = nil
                    }
                }.keyboardShortcut(.defaultAction).disabled(selected.isEmpty || (together && selected.count > 4))
            }
        }.sheetSurface(735).onAppear { all = desk.state.records(.source, goal: item.id).isEmpty }
    }

    private func choose(_ part: ReadingPart) -> some View {
        let added = selected.contains(part)
        return Glyph(added ? "Remove reading" : "Choose reading", added ? "checkmark.circle.fill" : "plus.circle") {
            if added { selected.removeAll { $0 == part } }
            else { selected.append(part) }
        }.disabled(!added && selected.count >= (together ? 4 : 40))
    }

    private func move(_ part: ReadingPart, _ amount: Int) {
        guard let index = selected.firstIndex(of: part), selected.indices.contains(index + amount) else { return }
        selected.swapAt(index, index + amount)
    }
}

struct ReadingHistory: View {
    @EnvironmentObject private var desk: Desk
    let passage: Reference
    @State private var query = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SheetTop("Other readings")
            Text(desk.state.shortcutName(passage)).fontWeight(.medium)
            Text("Locations can be shared across goals. Check the original notation and assumptions before using an earlier argument.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextField("Filter by title, question or goal", text: $query).textFieldStyle(.roundedBorder)
            let rows = desk.state.previousReadings(passage).filter { row in
                query.isEmpty || row.title.localizedCaseInsensitiveContains(query) ||
                row.goals.contains { desk.state.name($0).localizedCaseInsensitiveContains(query) }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 11) {
                    if rows.isEmpty { Empty("No earlier reading", "Notes and discussions you link to this passage will appear here.") }
                    ForEach(rows) { row in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(mathLabel: row.title).fontWeight(.medium).lineLimit(2)
                                Spacer()
                                if row.earlierEdition { Badge("Different edition", .rust) }
                            }
                            if let origin = row.origin { Text("Started in " + desk.state.name(origin)).foregroundStyle(.secondary) }
                            Text(row.goals.map { desk.state.name($0) }.joined(separator: " · ")).font(.callout)
                            HStack {
                                ReferenceButton(ref: row.document)
                                Spacer()
                                Button("Source") { desk.follow(row.source) }
                                if desk.state.current[row.document.record]?.kind == .note {
                                    Button("Add note to chat") {
                                        desk.excludedContext.remove(row.document.record)
                                        desk.extraContext.insert(row.document.record)
                                        desk.panel = nil
                                        desk.inspect = true
                                        desk.inspector = .chat
                                    }
                                }
                            }
                        }.tableSurface(11)
                    }
                }
            }.frame(height: min(490, desk.viewport.height * 0.54))
        }.sheetSurface(670)
    }
}
