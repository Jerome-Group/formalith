import SwiftUI

struct WorkspacePicker: View {
    @EnvironmentObject private var desk: Desk
    @ObservedObject var list: WorkspaceList
    @State private var query = ""
    @State private var selected = 0

    var body: some View {
        let matches = list.matching(query)
        VStack(alignment: .leading, spacing: 14) {
            if desk.library == nil { Text("Workspaces").serif(26) }
            else { SheetTop("Workspaces") }
            if list.folders.isEmpty {
                Text("Create a workspace in an empty folder or open one you already have. It will appear here on this Mac.")
                    .foregroundStyle(.secondary).lineSpacing(3)
            } else {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    SwitcherField(query: $query, prompt: "Find a workspace by name or path",
                                  move: { selected = max(0, min(matches.count - 1, selected + $0)) },
                                  submit: { if matches.indices.contains(selected) { desk.open(matches[selected]) } })
                    if !query.isEmpty { Glyph("Clear search", "xmark.circle.fill") { query = "" } }
                }.frame(height: 25).field()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            if matches.isEmpty { Text("No matching workspaces").foregroundStyle(.secondary).padding() }
                            ForEach(matches, id: \.path) { root in
                                row(root, selected: matches.indices.contains(selected) && matches[selected] == root)
                            }
                        }
                    }
                    .frame(height: min(310, desk.viewport.height * 0.43))
                    .onChange(of: selected) {
                        if matches.indices.contains(selected) { proxy.scrollTo(matches[selected].path) }
                    }
                }
            }
            if list.remembersFolders {
                DevicesButton(host: desk.host, opensDirectory: true)
            }
            Divider()
            HStack {
                Button("Create Workspace…") { desk.choose(create: true) }.buttonStyle(.borderedProminent)
                Button("Open Folder…") { desk.choose(create: false) }
                Spacer()
                if desk.loading { ProgressView().controlSize(.small) }
            }.controlSize(.large)
            switch list.feedback {
            case .problem(let message):
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Color.rust).lineLimit(3).help(message)
            case .added(let count):
                Label(count == 0 ? "Already in Workspaces" : count == 1 ? "Added one workspace" : "Added \(count) workspaces",
                      systemImage: "checkmark.circle").foregroundStyle(Color.jade)
            case nil:
                Text("Open a local folder or connect to your main Mac.").foregroundStyle(.secondary)
            }
            if list.remembersFolders {
                Toggle("Show workspaces at launch", isOn: $list.showAtLaunch)
            }
        }
        .disabled(desk.loading)
        .onChange(of: query) { selected = 0 }
        .onChange(of: list.folders) { query = ""; selected = 0 }
    }

    private func row(_ root: URL, selected: Bool) -> some View {
        let current = desk.library?.root.path == root.path
        return HStack(spacing: 10) {
            Button { desk.open(root) } label: {
                HStack(spacing: 12) {
                    Image(systemName: current ? "folder.fill" : "folder").font(.title3).foregroundStyle(Color.jade)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(WorkspaceList.displayName(root)).font(.headline)
                        Text((root.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                            .font(.callout).foregroundStyle(.secondary)
                    }.lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    if current { Badge("Current") }
                    if selected { Image(systemName: "return").foregroundStyle(Color.jade) }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help(root.path)
            Menu {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([root]) }
                if !current {
                    Button("Remove from List") { list.forget(root) }
                }
            } label: { MenuGlyph("Options for \(WorkspaceList.displayName(root))", "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Options for \(WorkspaceList.displayName(root))")
        }
        .padding(9)
        .background(selected ? Color.chalk : Color.clear, in: RoundedRectangle(cornerRadius: 7))
    }
}
