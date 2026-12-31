import SwiftUI
import Engines

struct Console: View {
    @EnvironmentObject var desk: Desk
    let item: Saved
    @ObservedObject var session: ProjectSession
    var repair: (TeXRepair.LineEdit) -> Void
    @State private var log = false
    @State private var historic: [EngineDiagnostic] = []
    private var current: (Saved, ResultRecord)? { desk.state.results(for: item.id).first }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                SectionTitle(item.kind == .lean ? "Proof state" : item.kind == .manuscript ? "Build" : "Output")
                if session.inspecting { ProgressView().controlSize(.mini); Button("Stop") { session.cancelInspection() } }
                Spacer()
                if item.kind == .manuscript {
                    if current?.1.state == .failed {
                        Button("Fix build") { log = false; session.repair(item.id, desk: desk) }
                            .help("Try up to three command spelling corrections and rebuild before saving.")
                            .disabled(session.job != nil).controlSize(.small)
                    }
                    Toggle("Log", isOn: $log).toggleStyle(.button).controlSize(.small)
                }
                Menu("History") {
                    ForEach(desk.state.results(for: item.id), id: \.0.id) { saved, result in
                        Button("\(result.started.formatted()) · \(result.state.rawValue)") { desk.visit(.item(saved.id)) }
                    }
                }.menuStyle(.borderlessButton).fixedSize()
                Glyph("Hide output", "xmark") { session.footer = false }
            }.padding(.horizontal, 10).frame(height: 31).background(Color.margin)
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    if let message = session.issue { Text(message).foregroundStyle(Color.rust) }
                    if let insight = session.insight { lean(insight) }
                    if log, let digest = current?.1.files["build.log"], let data = try? desk.library?.vault.data(digest) {
                        OutputText(text: String(decoding: data, as: UTF8.self))
                    } else if let (saved, result) = current {
                        let live = session.actual?.id == saved.id ? session.latest : nil
                        let reports = live?.diagnostics ?? historic
                        let stale = result.input?.revision != item.revision || desk.dirty.contains(item.id)
                        if item.kind == .manuscript {
                            diagnostics(reports.filter { $0.severity == .error }, stale: stale)
                            let messages = reports.filter { $0.severity != .error }
                            if !messages.isEmpty {
                                DisclosureGroup("Warnings and messages (\(messages.count))") {
                                    diagnostics(messages, stale: stale)
                                }.foregroundStyle(.secondary)
                            }
                        } else {
                            diagnostics(reports, stale: stale)
                        }
                        if let output = live {
                            if let tex = output.tex, !tex.succeeded {
                                ForEach(Array(tex.repairs.enumerated()), id: \.offset) { _, plan in
                                    Text(plan.summary)
                                    if let edit = plan.edit {
                                        HStack {
                                            Text(edit.replacement).font(.callout.monospaced()).lineLimit(3)
                                            Spacer()
                                            Button("Apply and rebuild") { repair(edit) }
                                                .disabled(session.version != item.revision || desk.dirty.contains(item.id) || session.job != nil)
                                        }
                                    }
                                }
                            }
                        }
                        RunSummary(item: saved, result: result, showDiagnostics: reports.isEmpty || item.kind != .manuscript)
                    } else if session.insight == nil && !session.inspecting && session.job == nil {
                        Text("Run this project to inspect the output.").foregroundStyle(.secondary)
                    }
                }.padding(11).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.background(Color.parchment)
            .task(id: current?.0.revision) {
                historic = []
                guard current?.0.id != session.actual?.id, let lib = desk.library,
                      let digest = current?.1.files["diagnostics.json"] else { return }
                let saved = try? await Task.detached {
                    try Codec.decode([EngineDiagnostic].self, lib.vault.data(digest))
                }.value
                if !Task.isCancelled { historic = saved ?? [] }
            }
    }

    private func diagnostics(_ messages: [EngineDiagnostic], stale: Bool) -> some View {
        ForEach(Array(messages.prefix(50).enumerated()), id: \.offset) { _, info in
            diagnostic(info, stale: stale)
        }
    }

    private func diagnostic(_ info: EngineDiagnostic, stale: Bool = false) -> some View {
        Button {
            if let location = info.location { session.jump(location.path, line: location.line, column: location.column ?? 1) }
        } label: {
            Text(verbatim: info.description).font(.callout.monospaced()).foregroundStyle(info.severity == .error ? Color.rust : .lake)
                .multilineTextAlignment(.leading).lineLimit(5)
        }.buttonStyle(.plain).disabled(info.location == nil || stale)
    }

    private func lean(_ insight: LeanFeedback) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            if let goals = insight.goals {
                if goals.isEmpty { Badge("No goals at this position") }
                ForEach(goals.indices, id: \.self) { index in OutputText(text: goals[index]) }
            }
            if let expected = insight.expectedType?.nonempty { Text("Expected type").subhead(); OutputText(text: expected) }
            if !insight.completions.isEmpty {
                Menu("Completions · \(insight.completions.count)") {
                    ForEach(Array(insight.completions.prefix(80).enumerated()), id: \.offset) { _, option in
                        Button(option.label + (option.detail.map { " · " + $0.clipped(60) } ?? "")) { insert(option) }
                    }
                }.fixedSize()
            }
            ForEach(Array(insight.diagnostics.prefix(50).enumerated()), id: \.offset) { _, value in diagnostic(value) }
            if insight.goals == nil && insight.expectedType == nil && insight.diagnostics.isEmpty {
                Text("No tactic goal reported at this position.").font(.caption)
            }
            Divider()
        }
    }

    private func insert(_ option: LeanCompletion) {
        let cursor = session.cursor
        guard let view = cursor.text else { return }
        let partial = (view.string as NSString).substring(to: cursor.location)
        let name = String(partial.reversed().prefix { $0.isLetter || $0.isNumber || $0 == "_" }.reversed())
        let insertion = option.insertText ?? option.label
        cursor.insert(insertion, replacing: insertion.hasPrefix(name) ? name.utf16.count : 0)
    }
}

struct ManuscriptPreview: View {
    @EnvironmentObject var desk: Desk
    var item: Saved
    @ObservedObject var session: ProjectSession
    @ObservedObject var reader: ReaderController
    private var builds: BuildPreview { BuildPreview(desk.state.results(for: item.id)) }
    private var visible: ResultRecord? { builds.visible(preferPartial: session.partial) }
    private var failed: Bool { desk.state.results(for: item.id).first?.1.state == .failed }
    private var digest: String? { visible?.files["manuscript.pdf"] ?? visible?.files["partial.pdf"] }
    private var stale: Bool { visible?.input?.revision != item.revision || desk.dirty.contains(item.id) }

    var body: some View {
        VStack(spacing: 0) {
            if let value = visible, let digest {
                if failed || stale || value.state != .completed || builds.partial != nil {
                    HStack {
                        if value.state != .completed { Badge("Partial PDF", .rust) }
                        else if stale || failed { Badge("Last successful build", .rust) }
                        Spacer()
                        if builds.partial != nil, builds.good != nil {
                            Button(session.partial ? "Last good" : "Partial") { session.partial.toggle() }.buttonStyle(.link)
                        }
                    }.padding(.horizontal, 8).frame(height: 28).background(Color.margin)
                }
                PDFSurface(reader: reader)
                    .task(id: digest) {
                        guard let lib = desk.library else { return }
                        do {
                            let bytes = try await Task.detached { try lib.vault.data(digest) }.value
                            try Task.checkCancellation()
                            reader.load(bytes, page: reader.page)
                        } catch { desk.report(error) }
                    }
                    .onAppear { hook() }
                    .onChange(of: item.revision) { _, _ in hook() }
                    .onChange(of: digest) { _, _ in hook() }
                HStack {
                    Spacer(minLength: 0)
                    let links = desk.state.paperLinks(for: item)
                    if !stale, links.count == 1, let link = links.first {
                        Button("Read source", systemImage: "book") { desk.openReference(link) }
                            .fixedSize().help(desk.state.caption(link))
                            .background { ReferenceAnchor(ref: link, desk: desk) }
                    } else if !stale, !links.isEmpty {
                        Menu {
                            ForEach(links, id: \.self) { ref in
                                Button(MathLabel.plain(desk.state.caption(ref))) { desk.openReference(ref) }
                            }
                        } label: {
                            Label("Sources · \(links.count)", systemImage: "books.vertical")
                        }.fixedSize().help("Read an exact source beside this paper")
                    }
                    if reader.canGoBack {
                        Glyph("Back in PDF", "arrow.uturn.backward", action: reader.back)
                    }
                    PDFControls(reader: reader).controlSize(.small)
                    if reader.canGoForward {
                        Glyph("Forward in PDF", "arrow.uturn.forward", action: reader.forward)
                    }
                    Spacer(minLength: 0)
                }.padding(.vertical, 3).background(Color.margin)
            } else {
                Spacer()
                if session.job != nil || session.buildScheduled { ProgressView(session.job == nil ? "Preparing preview…" : "Compiling…") }
                else if !Device.canTypeset {
                    Empty("Set up LaTeX", "Connect a TeX installation in Settings to build a PDF on this Mac.", symbol: "doc.richtext")
                    Button("Open Settings") { desk.visit(.settings) }
                }
                else {
                    Empty("Build the manuscript", "Compile the current entry file to preview your PDF and navigate back to its source.", symbol: "doc.richtext")
                    Button("Build PDF") { session.run(item.id, desk: desk) }.buttonStyle(.borderedProminent)
                }
                Spacer()
            }
        }.background(Color.margin)
    }

    private func hook() {
        let projectID = item.id
        let result = visible, input = item
        let target = visible?.input?.revision
        reader.onDoubleClick = { [weak session, weak desk] page, x, y in
            guard let desk, let session, let result, let target, input.revision == target,
                  desk.state.current[projectID]?.revision == target && !desk.dirty.contains(projectID) else {
                desk?.tell("Build the current revision to enable source navigation.")
                return
            }
            desk.perform("Sync to source") { lib in
                let build = try await Task.detached { try result.navigation(input, library: lib) }.value
                guard let location = try await Device.engines.pdfToTeX(build: build, page: page, x: x, y: y) else {
                    throw Problem.message("This point has no matching source location.")
                }
                if desk.state.current[projectID]?.revision == target && !desk.dirty.contains(projectID) {
                    session.jump(location.path, line: location.line, column: location.column ?? 1)
                }
            }
        }
    }
}
