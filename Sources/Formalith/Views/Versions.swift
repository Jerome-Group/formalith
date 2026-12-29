import SwiftUI

struct EarlierPanel: View {
    @EnvironmentObject var desk: Desk
    let item: Saved
    let ref: Reference
    var compared: Saved?
    @State private var captured: Saved?
    @State private var json = false
    @State private var mode = "Version"
    @State private var restoring = false
    @State private var file: String?
    @State private var render = false
    private var other: Saved? { compared ?? captured }
    private var current: Saved? { desk.state.current[item.id] }
    private var laterEdits: Bool { other?.revision != current?.revision || desk.dirty.contains(item.id) }
    private var files: [String] {
        let a = item.record.content.project?.files ?? [:]
        let b = other?.record.content.project?.files ?? [:]
        return Set(a.keys).union(b.keys).sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            SheetTop(item.title)
            HStack {
                Picker("Display", selection: $mode) {
                    Text("Version").tag("Version")
                    if other != nil {
                        Text("Side by side").tag("Compare")
                        Text("Changes").tag("Changes")
                    }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                if !files.isEmpty {
                    Picker("File", selection: $file) {
                        ForEach(files, id: \.self) { name in Text(name).tag(Optional(name)) }
                    }.labelsHidden().disabled(json || render)
                }
                Spacer()
                if item.kind == .manuscript && mode != "Changes" {
                    Toggle("Compiled PDF", isOn: $render).disabled(json)
                }
                Toggle("Structured", isOn: $json)
            }
            if !ref.quote.isEmpty { Text(ref.quote).textSelection(.enabled).lineLimit(3).foregroundStyle(Color.jade) }
            Group {
                if mode == "Changes", let other {
                    ChangeLines(before: item, after: other, file: file, structured: json)
                } else {
                    HSplitView {
                        version(item)
                        if mode == "Compare", let other { version(other) }
                    }
                }
            }.frame(height: min(680, max(260, desk.viewport.height - 310)))
            if laterEdits {
                Label("Newer edits exist. Open the latest version to review them.", systemImage: "clock.arrow.circlepath")
                    .font(.callout).foregroundStyle(Color.rust)
            }
            HStack {
                if ![.conversation, .proposal].contains(item.kind) {
                    Button("Use as context") { desk.askAbout(ref) }
                }
                Button("Open latest") { desk.panel = nil; desk.visit(.item(item.id)) }.disabled(current == nil)
                Spacer()
                Button(compared == nil ? "Restore this version…" : "Undo this change…") { restoring = true }
                    .disabled(laterEdits || other == nil || item.revision == other?.revision)
                    .confirmationDialog("Restore the full record from \(item.revision.shortDigest) as a new version?", isPresented: $restoring) {
                        Button("Restore full version") {
                            desk.attempt {
                                try desk.flush()
                                guard let other, !laterEdits else { throw Problem.message("Compare with the latest changes first.") }
                                let saved = try desk.store().save(item.record, base: other.revision, author: "Restored")
                                desk.accept(saved)
                                desk.panel = nil
                            }
                        }
                    }
            }
        }.sheetSurface(min(1320, max(760, desk.viewport.width - 110)))
            .onAppear {
                captured = current
                if compared != nil { mode = "Changes" }
                if let project = item.record.content.project {
                    file = ref.file ?? files.first { project.files[$0] != other?.record.content.project?.files[$0] } ?? project.root
                }
            }
    }

    private func version(_ version: Saved) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Badge(version.revision.shortDigest)
                Text(version.author).lineLimit(1)
                Text(version.date.formatted(date: .abbreviated, time: .standard)).foregroundStyle(.secondary)
            }.font(.callout)
            if !json, let source = version.record.content.source, source.isPDF, let digest = source.original, let library = desk.library {
                ReadOnlyPDF(library: library, digest: digest, page: ref.page ?? 1, anchor: ref.sourceDigest == digest ? ref : nil)
            } else if !json && render, let library = desk.library {
                let result = desk.state.results(for: version.id).map(\.1).first {
                    $0.input?.revision == version.revision && $0.state == .completed
                }
                if let digest = result?.files["manuscript.pdf"] {
                    ReadOnlyPDF(library: library, digest: digest)
                } else { Empty("No matching build", "A successful PDF for these exact inputs is unavailable.") }
            } else {
                ScrollView {
                    let value = (try? RevisionDiff.content(version.record, file: file, structured: json)) ?? ""
                    if !json, let block = ref.block, let turn = version.record.content.conversation?.turns.first(where: { $0.id == block }) {
                        VStack(alignment: .leading, spacing: 9) {
                            Text("You").subhead()
                            MathPaper(turn.question)
                            Divider()
                            Text(turn.provider.nonempty ?? "Agent").subhead()
                            MathPaper(turn.answer, reading: true, links: turn.inlineLinks)
                        }
                    } else if !json, let blocks = version.record.content.note?.blocks {
                        MathPaper(sections: blocks.map { PaperSection(key: $0.id, source: $0.markdown, links: $0.inlineLinks) },
                                  size: 14, current: ref.block)
                    } else if !json && [.exercise, .annotation].contains(version.kind) {
                        MathPaper(value, reading: true)
                    } else {
                        Text(verbatim: value).textSelection(.enabled).font(.system(size: 12, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.tableSurface()
            }
        }.frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(.horizontal, 6)
    }
}

private struct ChangeLines: View {
    let before: Saved
    let after: Saved
    let file: String?
    let structured: Bool
    @State private var change: RevisionDiff?
    @State private var issue = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text(before.revision.shortDigest)
                Image(systemName: "arrow.right")
                Text(after.revision.shortDigest)
                Text(after.author)
                Spacer()
                if let change {
                    if change.structured { Badge("Structured") }
                    Text("+\(change.added)").foregroundStyle(Color.jade)
                    Text("−\(change.removed)").foregroundStyle(Color.rust)
                }
            }.font(.callout.monospaced())
            if let change {
                if change.replacementsGrouped {
                    Text("Large change. Showing the replaced range together.").foregroundStyle(.secondary)
                }
                if change.lines.isEmpty {
                    Empty("No text changes here", "Choose another file or turn on Structured to see the full record.")
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(change.lines.indices, id: \.self) { index in ChangeLine(line: change.lines[index]) }
                        }
                    }
                }
            } else if !issue.isEmpty { Text(issue) }
            else { ProgressView() }
        }.frame(maxHeight: .infinity, alignment: .top)
            .task(id: [before.revision, after.revision, file ?? "", String(structured)]) {
                change = nil
                issue = ""
                do {
                    let delta = try await Task.detached { try RevisionDiff(before, after, file: file, structured: structured) }.value
                    if !Task.isCancelled { change = delta }
                } catch { if !Task.isCancelled { issue = error.localizedDescription } }
            }
    }

}

struct ChangeLine: View {
    let line: RevisionDiff.Line
    var body: some View {
        let sign = line.before == nil ? "+" : line.after == nil ? "−" : " "
        let color = line.before == nil ? Color.jade : line.after == nil ? Color.rust : Color.clear
        return HStack(alignment: .firstTextBaseline, spacing: 9) {
            Text(line.before.map(String.init) ?? "").frame(width: 43, alignment: .trailing).foregroundStyle(.secondary)
            Text(line.after.map(String.init) ?? "").frame(width: 43, alignment: .trailing).foregroundStyle(.secondary)
            Text(sign).foregroundStyle(color)
            Text(verbatim: line.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }.font(.system(size: 12, design: .monospaced)).padding(.vertical, 4).padding(.horizontal, 6)
            .background(color.opacity(0.11))
    }
}
