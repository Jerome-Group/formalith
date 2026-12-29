import SwiftUI
import Engines

struct CollaborationPanel: View {
    @EnvironmentObject var desk: Desk
    @Environment(\.dismiss) var dismiss
    var item: Saved?
    @State private var address = ""
    @State private var repository: URL?
    @State private var review: Collaboration?
    @State private var title = ""
    @State private var root = ""
    @State private var chosen = Set<String>()
    @State private var confirm = false
    @State private var issue = ""
    @State private var job: UUID?

    private var destination: String { repository?.path ?? address }
    private var connectionKey: String {
        "git.\(desk.library?.id.uuidString ?? "").\(item?.id.uuidString ?? "")"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SheetTop(item == nil ? "Import from Overleaf or Git" : "Exchange manuscript files").disabled(job != nil)
            Text("Compare an existing project. Only manuscript files are exchanged. Workspace notes, discussions and comments stay local.")
                .foregroundStyle(.secondary)
            HStack {
                if let repository {
                    Text(repository.path).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    Spacer()
                    Button("Use Overleaf") { self.repository = nil }
                } else {
                    TextField("Overleaf project ID or Git URL", text: $address).field()
                    Button("Use local Git…") { folder() }
                }
                Button("Compare") { fetch() }.disabled(destination.trimmed.isEmpty)
            }.disabled(job != nil)
            if repository == nil {
                HStack {
                    Text("Uses your Git token in macOS Keychain.").font(.callout)
                    Link("Set up Git access ↗", destination: URL(string: "https://docs.overleaf.com/integrations-and-add-ons/git-integration-and-github-synchronization/git-integration/git-integration-authentication-tokens")!)
                }.foregroundStyle(.secondary)
            }
            if let data = Binding($review) {
                let check = data.wrappedValue
                Divider()
                HStack {
                    Badge(check.connected ? "Shared version" : "Fetched")
                    Text(check.version.branch.replacingOccurrences(of: "refs/heads/", with: "") + " · " + check.version.commit.shortDigest)
                        .font(.callout.monospaced()).textSelection(.enabled)
                    Spacer()
                    Text("\(check.entries.count) files").subhead()
                }
                Group {
                    if check.local == nil { newProject(check) }
                    else if !check.connected {
                        if let changes = Binding(data.incoming) { integrate(changes) }
                    } else { sendFiles(check) }
                }.disabled(job != nil)
            }
            if !issue.isEmpty { Text(issue).foregroundStyle(Color.rust).textSelection(.enabled) }
            if let job {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Working with Git…")
                    Spacer()
                    Button("Cancel") { desk.jobs.first { $0.id == job }?.cancel() }
                }
            }
        }
        .sheetSurface(710)
        .onAppear {
            guard item != nil, let saved = Device.option(connectionKey) else { return }
            if saved.hasPrefix("/") { repository = URL(fileURLWithPath: saved, isDirectory: true) }
            else { address = saved }
        }
        .onChange(of: destination) { _, _ in review = nil; issue = ""; chosen = [] }
        .interactiveDismissDisabled(job != nil)
        .confirmationDialog("Publish \(chosen.count) selected file changes?", isPresented: $confirm) {
            Button("Publish selected changes") { if let review { publish(review) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Destination \(destination)\n" + chosen.sorted().joined(separator: "\n") +
                 "\nThese files will be visible to collaborators. Git updates can displace Overleaf comments and tracked changes.")
        }
    }

    private func newProject(_ data: Collaboration) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            TextField("Title for this manuscript", text: $title).field()
            if data.roots.isEmpty { Text("No TeX entry file found.").foregroundStyle(Color.rust) }
            else {
                Picker("Entry file", selection: $root) { ForEach(data.roots, id: \.self) { Text($0) } }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(data.entries.keys.sorted(), id: \.self) { name in Text(name).font(.callout.monospaced()) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 180)
                Button("Import manuscript") { apply(data) }.buttonStyle(.borderedProminent)
            }
        }
    }

    private func integrate(_ incoming: Binding<ProjectReturn>) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Review incoming files against the last shared version. Keep local files or combine edits here. Saving does not publish anything.")
            if !incoming.wrappedValue.changes.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(incoming.changes) { change in FileComparison(value: change) }
                    }
                }.frame(height: 265)
            }
            Button("Save comparison and local version") { if let review { apply(review) } }
                .buttonStyle(.borderedProminent).disabled(!incoming.wrappedValue.resolved)
        }
    }

    @ViewBuilder private func sendFiles(_ data: Collaboration) -> some View {
        if data.outgoing.isEmpty {
            Label("Local and remote files match.", systemImage: "checkmark.circle.fill").foregroundStyle(Color.jade)
        } else {
            Text("Select local files to publish. Deletions are listed separately. Git updates can displace comments and tracked changes in Overleaf.")
                .foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(data.outgoing, id: \.self) { path in
                        let local = data.local?.record.content.project?.files[path]
                        let remote = data.entries[path]
                        HStack {
                            Toggle(path, isOn: Binding(get: { chosen.contains(path) }, set: { value in
                                if value { chosen.insert(path) } else { chosen.remove(path) }
                            })).font(.callout.monospaced())
                            Spacer()
                            if local == nil { Badge("Delete remotely", .rust) }
                            else { Badge(remote == nil ? "Add" : "Update") }
                        }
                        DisclosureGroup("Compare files") {
                            HStack(alignment: .top) {
                                preview("Remote", remote)
                                preview("Local", local)
                            }
                        }
                        Divider()
                    }
                }
            }.frame(height: 250)
            HStack {
                Button("Select additions and updates") {
                    chosen = Set(data.outgoing.filter { data.local?.record.content.project?.files[$0] != nil })
                }
                Spacer()
                Button("Publish selected…") { confirm = true }.disabled(chosen.isEmpty)
            }
        }
    }

    private func preview(_ label: String, _ value: FileValue?) -> some View {
        VStack(alignment: .leading) {
            Text(label).subhead()
            ScrollView {
                if case .text(let text) = value { OutputText(text: text) }
                else if case .asset(let id) = value { Text("File · \(id.shortDigest)") }
                else { Text("Absent") }
            }.frame(height: 180)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func folder() {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        if picker.runModal() == .OK { repository = picker.url }
    }

    private func fetch() {
        issue = ""
        review = nil
        chosen = []
        let path = repository, projectID = address
        job = desk.perform("Compare manuscript", record: item?.id, finish: { job = nil }) { library in
            do {
                let remote = try path.map(ManuscriptGit.init(repository:)) ?? ManuscriptGit(overleaf: projectID)
                let local = try item.map { try library.get($0.id) }
                let data = try await Collaboration.compare(remote, in: library, project: local)
                root = data.roots.first ?? ""
                review = data
            } catch { issue = error.localizedDescription }
        }
    }

    private func apply(_ data: Collaboration) {
        issue = ""
        let goal = desk.goal
        job = desk.perform("Receive manuscript", record: item?.id, finish: { job = nil }) { library in
            do {
                let result = try await data.apply(title: title, goal: goal, root: root)
                remember(result, data)
                desk.accept(result)
                if item == nil { desk.visit(.item(result.id)); dismiss() }
                else { review = try Collaboration(library: library, remote: data.remote, version: data.version, local: result) }
            } catch { issue = error.localizedDescription }
        }
    }

    private func publish(_ data: Collaboration) {
        let selected = chosen
        issue = ""
        job = desk.perform("Publish manuscript", record: item?.id, finish: { job = nil }) { _ in
            do {
                let result = try await data.publish(paths: selected)
                remember(result, data)
                desk.accept(result)
                desk.tell("Confirmed \(selected.count) published file changes")
                dismiss()
            } catch { issue = error.localizedDescription }
        }
    }

    private func remember(_ result: Saved, _ data: Collaboration) {
        let key = "git.\(data.library.id).\(result.id)"
        UserDefaults.standard.set(repository?.path ?? data.remote.projectID, forKey: key)
    }
}
