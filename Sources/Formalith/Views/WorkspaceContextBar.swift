import SwiftUI

struct WorkspaceContextBar: View {
    @EnvironmentObject private var desk: Desk
    @State private var picking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Workspace chat", systemImage: "square.grid.2x2").fontWeight(.medium).foregroundStyle(Color.jade)
                Text(desk.effectiveAccess == .full ? desk.title : "Attached material").lineLimit(1).foregroundStyle(.secondary)
                Spacer()
                Button("Link workspace…") { picking = true }.buttonStyle(.link)
                    .disabled(desk.connectedSpace != nil || desk.linkedWorkspaces.count >= 3 || desk.effectiveAccess != .full)
                    .help("Attach a read-only outline for the next message with Full access.")
                    .popover(isPresented: $picking) { OutlinePicker().environmentObject(desk) }
            }
            ForEach(desk.linkedWorkspaces) { brief in
                HStack {
                    Label(brief.name, systemImage: "link").lineLimit(1)
                    Text("\(brief.titles.count) titles · next message").foregroundStyle(.secondary)
                    Spacer()
                    Glyph("Remove \(brief.name)", "xmark") { desk.linkedWorkspaces.removeAll { $0.id == brief.id } }
                }
            }
        }.font(.callout)
    }
}

private struct OutlinePicker: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var desk: Desk
    @State private var url: URL?
    @State private var outline: WorkspaceBrief?
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Link a workspace").font(.headline)
                Spacer()
                Glyph("Close", "xmark") { dismiss() }
            }
            Text("Preview up to 40 active subject and goal titles. This copy goes to your selected provider with the next message and stays in its saved request. The other workspace stays read-only.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let outline {
                Text(outline.name).fontWeight(.semibold)
                ScrollView {
                    Text(verbatim: outline.titles.joined(separator: "\n")).textSelection(.enabled).lineSpacing(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 215)
                HStack {
                    Button("Back") { url = nil; self.outline = nil }
                    Spacer()
                    Button("Attach outline") {
                        guard desk.isWorkspaceChat, desk.effectiveAccess == .full, desk.linkedWorkspaces.count < 3,
                              !desk.linkedWorkspaces.contains(where: { $0.id == outline.id }) else { return }
                        desk.linkedWorkspaces.append(outline)
                        dismiss()
                    }.buttonStyle(.borderedProminent)
                }
            } else if url != nil && failure == nil {
                ProgressView("Reading titles…")
            } else {
                if let failure { Text(failure).foregroundStyle(Color.rust) }
                let other = desk.workspaces.folders.filter { $0.standardizedFileURL != desk.library?.root.standardizedFileURL }
                ForEach(other.prefix(6), id: \.self) { folder in
                    Button(WorkspaceList.displayName(folder)) { preview(folder) }.buttonStyle(.link).help(folder.path)
                }
                Button("Choose workspace folder…") {
                    let panel = NSOpenPanel()
                    panel.canChooseFiles = false
                    panel.canChooseDirectories = true
                    panel.canCreateDirectories = false
                    panel.prompt = "Preview outline"
                    if panel.runModal() == .OK, let folder = panel.url { preview(folder) }
                }
            }
        }.padding(18).frame(width: 370)
            .task(id: url) {
                guard let url, let id = desk.library?.id, let chat = desk.activeChat else { return }
                do {
                    let brief = try await Task.detached { try WorkspaceBrief(library: Library(url), excluding: id) }.value
                    try Task.checkCancellation()
                    guard desk.library?.id == id, desk.activeChat == chat else { return }
                    guard !desk.linkedWorkspaces.contains(where: { $0.id == brief.id }) else {
                        throw Problem.message("This workspace is already linked.")
                    }
                    outline = brief
                } catch { if !Task.isCancelled { failure = error.localizedDescription } }
            }
    }

    private func preview(_ folder: URL) {
        failure = nil
        url = folder
    }
}
