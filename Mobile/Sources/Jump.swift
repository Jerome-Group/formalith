import SwiftUI

struct JumpButton: ToolbarContent {
    @Environment(ReadingPath.self) private var path
    @Environment(\.dynamicTypeSize) private var typeSize
    let title: String

    var body: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Button {
                path.showNavigator = true
            } label: {
                HStack(spacing: 4) {
                    if !typeSize.isAccessibilitySize {
                        Text(mathLabel: title).font(.subheadline.weight(.semibold))
                            .lineLimit(1).truncationMode(.tail)
                    }
                    Image(systemName: "chevron.down.circle.fill")
                        .font(.caption).foregroundStyle(Theme.accent)
                }
                .foregroundStyle(Theme.ink).frame(minHeight: 44)
            }
            .accessibilityLabel("Go to")
            .accessibilityValue(title)
            .accessibilityHint("Search, see recent work or switch workspaces")
        }
    }
}

struct JumpList: View {
    @Environment(MobileWorkspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @State var searching: Bool
    @State private var search = ""
    @State private var failure: String?
    let choose: (Destination) -> Void

    private var matches: [Saved] {
        let terms = search.split(whereSeparator: \.isWhitespace).map(String.init)
        var titles: [Saved] = []
        var passages: [Saved] = []
        var connections: [Saved] = []
        for item in workspace.state.active {
            let titleMatch = terms.allSatisfy(item.title.localizedStandardContains)
            if !titleMatch {
                let text = ([item.title, item.record.text] + item.record.tags).joined(separator: " ")
                guard terms.allSatisfy(text.localizedStandardContains) else { continue }
            }
            if item.kind == .relation { connections.append(item) }
            else if titleMatch { titles.append(item) }
            else { passages.append(item) }
        }
        return workspace.state.readingList(titles + passages) + connections
    }

    var body: some View {
        NavigationStack {
            List {
                if search.trimmed.isEmpty {
                    Section {
                        HStack {
                            destination(.overview)
                            Divider()
                            destination(.map)
                        }.buttonStyle(.borderless)
                    }
                    if !workspace.continuing.isEmpty {
                        Section("Recent") { records(workspace.continuing) }
                    }
                    Section {
                        ForEach(Shelf.allCases.filter { $0 != .overview && $0 != .map }) { shelf in
                            destination(shelf)
                        }
                    }
                } else {
                    let results = matches
                    if results.isEmpty {
                        ContentUnavailableView.search(text: search)
                    } else {
                        records(results)
                    }
                }
                if let failure { Text(failure).foregroundStyle(.red) }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.paper)
            .searchable(text: $search, isPresented: $searching, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search this workspace")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Menu {
                        Section("Switch workspace") {
                            ForEach(workspace.folders) { folder in
                                Button {
                                    guard workspace.folder != folder else { return }
                                    Task {
                                        if await workspace.run({ try await workspace.disk.open(folder.id) }) {
                                            dismiss()
                                        } else {
                                            failure = workspace.alert
                                            workspace.alert = nil
                                        }
                                    }
                                } label: {
                                    if workspace.folder == folder { Label(folder.name, systemImage: "checkmark") }
                                    else { Text(folder.name) }
                                }
                            }
                        }
                        Button("Manage workspaces", systemImage: "externaldrive") { choose(.shelf(.workspace)) }
                    } label: {
                        HStack {
                            Text(workspace.folder?.name ?? "Workspaces").font(.headline).lineLimit(1)
                            Image(systemName: "chevron.down").font(.caption)
                        }
                    }
                    .disabled(workspace.busy)
                    .accessibilityLabel("Switch workspace")
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func destination(_ shelf: Shelf) -> some View {
        Button { choose(.shelf(shelf)) } label: {
            Label(shelf.title, systemImage: shelf.icon)
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                .contentShape(Rectangle())
        }
    }

    private func records(_ items: [Saved]) -> some View {
        ForEach(items) { item in
            Button { choose(.record(item.id)) } label: {
                HStack {
                    Image(systemName: item.kind.glyph).frame(width: 26)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(mathLabel: item.title).font(.body.weight(.medium)).foregroundStyle(Theme.ink).lineLimit(2)
                        Text(item.kind.label).font(.caption).foregroundStyle(Theme.secondary)
                    }
                }.frame(maxWidth: .infinity, minHeight: 45, alignment: .leading)
            }
        }
    }
}

struct CitationChoices: View {
    @Environment(MobileWorkspace.self) private var workspace
    let link: InlineLink

    var body: some View {
        if link.targets.isEmpty {
            ContentUnavailableView("Citation unavailable", systemImage: "link",
                                   description: Text(link.label))
        } else {
            Page {
                SectionTitle("Choose edition or passage")
                ForEach(link.targets, id: \.self) { ref in
                    NavigationLink(value: Destination.record(ref.record, ref)) {
                        let title = workspace.state.current[ref.record]?.caption(for: ref)
                        Label(MathLabel.plain(title ?? ref.sourceTitle ?? link.label), systemImage: "link")
                    }
                }
            }
        }
    }
}

struct HistoryPage: View {
    @Environment(MobileWorkspace.self) private var workspace
    let id: UUID
    @State private var versions: [Saved]?
    @State private var failure: String?

    var body: some View {
        List {
            if let versions {
                ForEach(versions, id: \.revision) { version in
                    NavigationLink(value: Destination.snapshot(version)) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(mathLabel: version.title).font(.subheadline.weight(.semibold))
                            Subtitle(version.date.formatted(date: .abbreviated, time: .shortened) + " · " + version.author)
                        }
                    }
                }
            } else if let failure {
                Text(failure)
            } else { ProgressView("Reading history") }
        }
        .navigationTitle("Revision history")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { JumpButton(title: "History") }
        .task(id: id) {
            do { versions = try await workspace.disk.history(id) }
            catch { failure = error.localizedDescription }
        }
    }
}
