import SwiftUI

struct ReviewPage: View {
    @EnvironmentObject var desk: Desk
    @State private var discard: UUID?

    var body: some View {
        PaperScroll {
            HStack {
                Text("Review").serif(29)
                Spacer()
                Button("Check folder") { Task { await desk.refresh(true) } }
            }
            if let problem = desk.saveError {
                VStack(alignment: .leading, spacing: 9) {
                    Label("Unsaved edits", systemImage: "exclamationmark.triangle").foregroundStyle(Color.rust)
                    Text(problem)
                    ForEach(Array(desk.dirty), id: \.self) { id in
                        Text(mathLabel: desk.state.name(id)).fontWeight(.medium)
                        HStack {
                            Button("Save a separate copy") { desk.recover(id, copy: true) }
                            Button("Retry") { desk.attempt { try desk.flush() } }
                            Button("Discard draft…") { discard = id }
                        }
                    }
                }.tableSurface()
            }
            if !desk.state.pending.isEmpty {
                SectionTitle("Waiting for files", desk.state.pending.count)
                Text("Keep the whole workspace available offline on this Mac. Incomplete material stays out of search and conversation context until it arrives.")
                ForEach(desk.state.waiting.keys.sorted(by: { $0.uuidString < $1.uuidString }), id: \.self) { id in
                    VStack(alignment: .leading, spacing: 7) {
                        if let item = desk.state.current[id] {
                            Button("Open \(item.title)") { desk.visit(.item(id)) }.buttonStyle(.link)
                            Text("Edits use this last complete version. Formalith will compare them when the missing files arrive.")
                        } else { Text("No complete version yet · \(id)").fontWeight(.medium) }
                        DisclosureGroup("Missing data") {
                            Text((desk.state.waiting[id] ?? []).joined(separator: "\n"))
                                .font(.callout).textSelection(.enabled).foregroundStyle(.secondary)
                        }
                    }.tableSurface()
                }
                let grouped = Set(desk.state.waiting.values.joined())
                let ungrouped = desk.state.pending.filter { !grouped.contains($0) }
                if !ungrouped.isEmpty { Text(ungrouped.joined(separator: "\n")).font(.callout).textSelection(.enabled) }
            }
            if !desk.state.conflicts.isEmpty {
                SectionTitle("Concurrent edits", desk.state.conflicts.count)
                ForEach(desk.state.conflicts.keys.sorted(by: { $0.uuidString < $1.uuidString }), id: \.self) { id in
                    let versions = desk.state.conflicts[id] ?? []
                    HStack {
                        Label(MathLabel.plain(versions.first?.title ?? "Untitled"), systemImage: "arrow.triangle.branch")
                        Spacer()
                        Button("Compare \(versions.count) versions") { desk.panel = .merge(id) }
                    }.tableSurface()
                }
            }
            let comparisons = desk.state.pageReviews
            if !comparisons.isEmpty {
                SectionTitle("Cited pages in a new edition", comparisons.count)
                ForEach(comparisons, id: \.1.original) { source, link in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(mathLabel: source.title + " · " + link.original.locator).fontWeight(.medium)
                            Text(link.comparison).foregroundStyle(.secondary).font(.callout)
                        }
                        Spacer()
                        Button("Compare editions…") { desk.panel = .edition(source, link) }
                    }.tableSurface()
                }
            }
            if !desk.state.citationReviews.isEmpty {
                SectionTitle("Changed references", desk.state.citationReviews.count)
                ForEach(desk.state.citationReviews) { change in CitationReview(change: change) }
            }
            let steps = desk.state.reviewSteps
            if !steps.isEmpty {
                SectionTitle("Changed premises", steps.count)
                ForEach(steps) { step in
                    VStack(alignment: .leading, spacing: 9) {
                        Button(MathLabel.plain(desk.state.name(step.note))) {
                            if let note = desk.state.current[step.note] {
                                desk.visit(.item(step.note), anchor: note.reference(block: step.block))
                            }
                        }.buttonStyle(.link)
                        ReviewExplanation(step: step)
                    }.tableSurface()
                }
            }
            let proposals = desk.state.proposals
            if !proposals.isEmpty {
                SectionTitle("Suggested changes", proposals.count)
                ForEach(proposals) { item in
                    if let proposal = item.record.content.proposal {
                        EntryRow(item: item, detail: proposal.obstacle(in: desk.state)?.message ?? proposal.explanation)
                    }
                }
            }
            if desk.state.reviewCount == 0 && desk.saveError == nil {
                Empty("Nothing waiting", "No unresolved versions, pending changes or changed premises in this local copy.", symbol: "checkmark.circle")
            }
        }.confirmationDialog("Discard the unsaved edits?", isPresented: Binding(get: { discard != nil }, set: { if !$0 { discard = nil } })) {
            Button("Discard unsaved edits", role: .destructive) { if let discard { desk.recover(discard, copy: false) } }
        }
    }
}

struct ReviewExplanation: View {
    @EnvironmentObject var desk: Desk
    let step: ReviewStep
    @State private var evidence = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Needs review", systemImage: "exclamationmark.triangle").fontWeight(.semibold).foregroundStyle(Color.rust)
            if let issue = step.issue { Text(issue) }
            MathPaper([step.premise.reason, step.premise.requirement, step.gap].compactMap { $0 }.joined(separator: "\n\n"))
            if !step.statement.isEmpty {
                Text("Dependent step").subhead()
                MathPaper(step.statement)
            }
            ForEach(step.waitingOn, id: \.self) { ref in
                HStack {
                    Text("Waiting for").subhead()
                    ReferenceButton(ref: ref)
                }
                Text("Resolve this step first. If the argument is circular, replace a premise with independent evidence.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let previous = step.premise.accepted?.basis ?? step.premise.basis,
               let current = step.basis, current.assumptions != previous.assumptions {
                DisclosureGroup("Compare assumptions") {
                    HStack {
                        Text("Then")
                        ForEach(previous.goals, id: \.self) { ref in ReferenceButton(ref: ref) }
                    }
                    HStack {
                        Text("Now")
                        ForEach(current.goals, id: \.self) { ref in ReferenceButton(ref: ref) }
                    }
                }
            }
            Text("Premise as used").subhead()
            ReferenceButton(ref: step.premise.current)
            if !step.premise.current.quote.isEmpty { MathPaper(step.premise.current.quote) }
            if let fresh = step.changed {
                Text("Current premise").subhead()
                MathPaper(fresh.quote)
                ReferenceButton(ref: fresh)
                if step.waitingOn.isEmpty {
                    LabeledText("What did you find?", $evidence, "Explain the remaining gap or the evidence for this step", lines: 2)
                    ViewThatFits(in: .horizontal) {
                        HStack { assessmentActions }
                        VStack(alignment: .leading) { assessmentActions }
                    }.disabled(evidence.trimmed.isEmpty)
                }
                HStack {
                    Button("Discuss the gap") {
                        desk.extraContext.insert(step.note)
                        desk.askAbout(fresh, "Compare this with the old premise ‘\(step.premise.current.quote)’. What is missing from this step? \(step.premise.reason)", mode: .proof)
                    }
                }
            }
        }
        .onChange(of: step.check) { _, _ in evidence = "" }
    }

    @ViewBuilder private var assessmentActions: some View {
        Button("Record gap") { assess(unresolved: true) }
        Button("Accept with evidence") { assess(unresolved: false) }
    }

    private func assess(unresolved: Bool) {
        desk.attempt {
            try desk.flush()
            let library = try desk.store()
            let revised = try library.read().assessing(step.id, base: step.base, check: step.check ?? "", evidence: evidence, unresolved: unresolved)
            desk.accept(try library.save(revised, base: step.base))
        }
    }
}

struct ProposalPage: View {
    @EnvironmentObject var desk: Desk
    let item: Saved
    let proposal: Proposal
    @State private var showAll = false
    @State private var original: Saved?
    @State private var includeChat = true

    var body: some View {
        let candidate = try? proposal.proposedRecord()
        let obstacle = proposal.obstacle(in: desk.state)
        let chat = desk.state.startingChat(for: item)
        let base = proposal.target.flatMap { target -> Record? in
            let current = desk.state.current[target.record]
            if current?.revision == target.revision { return current?.record }
            return original?.id == target.record && original?.revision == target.revision ? original?.record : nil
        }
        PaperScroll {
            HStack {
                Badge(proposal.role.capitalized)
                Badge(proposal.state.rawValue.capitalized, proposal.state == .waiting ? .rust : .jade)
                Spacer()
                Toggle("Full record", isOn: $showAll)
            }
            Text(mathLabel: proposal.title).serif(26)
            if let explanation = proposal.reviewExplanation { Text(explanation).lineSpacing(3) }
            if let obstacle {
                Label(obstacle.message, systemImage: "exclamationmark.triangle").foregroundStyle(Color.rust)
                if let id = obstacle.requiredReview {
                    Button("Review \(desk.state.name(id))") { desk.visit(.item(id)) }.buttonStyle(.link)
                }
            }
            if let target = proposal.target { ReferenceButton(ref: target) }
            if !showAll, let base, let candidate, let changes = ProjectChanges(from: base, to: candidate) {
                if changes.otherChanges {
                    Text("This proposal also changes project details. Turn on Full record to compare them.").foregroundStyle(.secondary)
                }
                ForEach(changes.paths, id: \.self) { path in
                    ProjectFileChange(changes: changes, path: path).id(item.revision + path)
                }
            } else {
                if let base {
                    SectionTitle("Original")
                    content(base)
                }
                if let premise = proposal.proposedPremise, !showAll {
                    SectionTitle("Required premise")
                    ReferenceButton(ref: premise.reference)
                    if let quote = premise.reference.quote.nonempty { MathPaper(quote).tableSurface() }
                    if let requirement = premise.requirement { MathPaper(requirement) }
                } else {
                    SectionTitle("Proposed")
                    if let candidate { content(candidate) }
                    else { Text(proposal.change).textSelection(.enabled) }
                }
            }
            if proposal.state == .waiting {
                if let chat {
                    Toggle("File the starting chat here", isOn: $includeChat)
                    Text(mathLabel: chat.title).font(.callout).foregroundStyle(.secondary)
                }
                HStack {
                    Button("Decline") { decide(false) }
                    if base?.content.project == nil {
                        Button("Copy text") {
                            if let note = candidate?.content.note {
                                var copy = ReadingCopy(in: desk.state)
                                copyString(copy.note(note))
                            } else {
                                copyString(candidate?.content.goal?.outline(includeReferences: false) ?? proposal.change)
                            }
                        }
                    }
                    Spacer()
                    Button("Accept change") { decide(true, fileChat: includeChat ? chat?.ref : nil) }.buttonStyle(.borderedProminent)
                        .disabled(obstacle != nil || candidate == nil || (proposal.target != nil && base == nil))
                }
            }
        }
        .task(id: proposal.target) {
            guard let target = proposal.target, let library = desk.library else { return }
            let value = await Task.detached { try? library.dereference(target) }.value
            if !Task.isCancelled { original = value }
        }
    }

    @ViewBuilder
    private func content(_ record: Record) -> some View {
        if !showAll, let note = record.content.note {
            MathPaper(sections: note.blocks.map(PaperSection.init), size: TextSize.note, current: nil)
            let sources = note.reviewSources
            if !sources.isEmpty {
                if sources.count == 1, let source = sources.first {
                    ReferenceButton(ref: source)
                } else {
                    DisclosureGroup("Sources · \(sources.count)") {
                        ForEach(sources, id: \.self) { ReferenceButton(ref: $0) }
                    }.disclosureGroupStyle(SourceDisclosureStyle())
                }
            }
        } else {
            let value = showAll ? (try? Codec.encode(record, pretty: true)).map { String(decoding: $0, as: UTF8.self) } :
                record.content.project.flatMap { $0.files[proposal.target?.file ?? $0.root]?.text } ?? record.content.goal?.outline(includeReferences: false) ?? record.text
            Text(verbatim: value ?? "").textSelection(.enabled).font(.system(size: 12, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading).tableSurface()
        }
    }

    private func decide(_ accept: Bool, fileChat: Reference? = nil) {
        desk.attempt {
            try desk.flush()
            let library = try desk.store()
            let applied: Saved?
            do { applied = try library.review(item, accept: accept, fileChat: fileChat) }
            catch {
                if let state = try? library.read() { desk.adopt(state) }
                throw error
            }
            desk.adopt(try library.read())
            guard let applied else { return desk.visit(.inbox) }
            if let turn = proposal.turn, let next = desk.state.proposals.reversed().first(where: {
                guard let change = $0.record.content.proposal, change.turn == turn else { return false }
                return change.obstacle(in: desk.state) == nil
            }) {
                desk.visit(.item(next.id))
            } else if let target = proposal.target, let base = try? library.dereference(target),
                      let files = ProjectChanges(from: base.record, to: applied.record),
                      let path = files.paths.first(where: { files.proposed[$0]?.text != nil }) {
                desk.visit(.item(applied.id), anchor: applied.reference(file: path))
            } else {
                desk.visit(.item(applied.id))
            }
        }
    }
}

private struct ProjectFileChange: View {
    let changes: ProjectChanges
    let path: String
    @State private var lines: [RevisionDiff.Line]?
    @State private var issue: String?
    @State private var expand = false

    var body: some View {
        let before = changes.original[path]
        let after = changes.proposed[path]
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Label(path, systemImage: "doc.text").font(.callout.monospaced())
                Badge(before == nil ? "Added" : after == nil ? "Removed" : "Changed")
                Spacer()
                if let text = after?.text {
                    Button("Copy file") { copyString(text) }.buttonStyle(.link)
                }
            }
            if before != nil && before?.text == nil || after != nil && after?.text == nil {
                Text("Attachment changed. Full record shows the file references.")
            }
            if let issue { Text(issue).foregroundStyle(.secondary) }
            if let lines {
                ForEach(lines.indices.prefix(expand ? lines.count : 80), id: \.self) { index in
                    ChangeLine(line: lines[index])
                }
                if lines.count > 80 {
                    Button(expand ? "Show less" : "Show all \(lines.count) lines") { expand.toggle() }
                }
            } else if issue == nil { ProgressView().controlSize(.small) }
        }.tableSurface()
            .task {
                do {
                    let comparison = try await Task.detached { try changes.lines(in: path) }.value
                    if !Task.isCancelled { lines = comparison.lines }
                } catch { if !Task.isCancelled { issue = "Use Full record to compare this file." } }
            }
    }
}


struct MergePanel: View {
    @EnvironmentObject var desk: Desk
    let id: UUID
    @State private var versions: [Saved] = []
    @State private var selected = 0
    @State private var combined = ""
    @State private var structured = false
    @State private var instructions = ""
    @State private var job: UUID?
    @State private var clarification = ""
    @State private var receipt = ""
    @AppStorage("agent.review") private var review = false
    private var suggesting: Bool { job != nil }
    @AppStorage("agent.merge") private var allowAssistance = false
    private var source: Saved? { versions.indices.contains(selected) ? versions[selected] : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SheetTop("Resolve concurrent edits")
            Text("Start with one version and combine the parts you want to keep. All originals remain in the history.").foregroundStyle(.secondary)
            HStack {
                Picker("Starting version", selection: $selected) {
                    ForEach(versions.indices, id: \.self) { index in
                        let v = versions[index]
                        Text("Version \(index + 1) · \(v.author) · \(v.date.formatted())").tag(index)
                    }
                }
                Toggle("Full JSON", isOn: $structured).disabled(requiresJSON)
            }.disabled(suggesting)
            if let field = conflict, !structured {
                if let file = field.file { Label(file, systemImage: "doc.text").font(.callout.monospaced()) }
                if field.block != nil { Text("Note section").subhead() }
            } else if requiresJSON {
                Text("Changes affect multiple fields or attachments. Compare the complete records before saving.").foregroundStyle(.secondary)
            }
            HSplitView {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(versions.enumerated()), id: \.element.revision) { index, head in
                            Text("Version \(index + 1) · \(head.author)").subhead()
                            Text(verbatim: present(head)).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                            Divider()
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(minWidth: 255)
                TextEditor(text: $combined).font(.system(size: 12, design: .monospaced)).frame(minWidth: 315).disabled(suggesting)
            }.frame(height: min(370, max(160, desk.viewport.height - 400)))
            if allowAssistance && !structured {
                if !clarification.isEmpty { Text(clarification).foregroundStyle(Color.rust).textSelection(.enabled) }
                HStack {
                    TextField("How should the versions be combined?", text: $instructions).field().disabled(suggesting)
                    if suggesting {
                        Button("Stop") { stop() }
                    } else {
                        Button(review || instructions.nonempty == nil ? "Ask for draft" : "Merge with agent") { propose() }
                            .disabled(source.map(present) != combined)
                    }
                }
                if source.map(present) != combined {
                    Text("Save your changes manually or restore the starting text to ask for a merge.").font(.caption)
                } else if !review && instructions.nonempty != nil {
                    Text("A clear merge saves automatically. All versions stay in history.").font(.caption)
                }
            }
            HStack {
                if suggesting { ProgressView().controlSize(.small) }
                if !receipt.isEmpty { Text(receipt).font(.caption) }
                Spacer()
                Button("Save resolution") { resolve() }.buttonStyle(.borderedProminent).disabled(suggesting || source == nil)
            }
        }.sheetSurface(830)
            .onAppear {
                versions = desk.state.conflicts[id] ?? []
                structured = requiresJSON
                reset()
            }
            .onChange(of: selected) { _, _ in reset() }
            .onChange(of: structured) { _, _ in reset() }
            .onChange(of: allowAssistance) { _, enabled in if !enabled { stop() } }
            .onDisappear { stop() }
    }

    private var conflict: TextConflict? { TextConflict(versions) }
    private var requiresJSON: Bool { conflict == nil }

    private func present(_ item: Saved) -> String {
        if structured, let bytes = try? Codec.encode(item.record, pretty: true) { return String(decoding: bytes, as: UTF8.self) }
        return conflict?.value(item) ?? ""
    }
    private func reset() { combined = source.map(present) ?? "" }

    private func resolve() {
        desk.attempt {
            guard let source else { return }
            var record = source.record
            if structured {
                record = try Codec.decode(Record.self, combined.utf8Data)
                guard record.id == source.id, record.kind == source.kind else { throw Problem.message("Keep the original ID and record type.") }
            } else if let conflict { record = try conflict.resolve(source, replacement: combined) }
            else { throw Problem.message("Reopen the comparison to inspect the changes.") }
            let lib = try desk.store()
            let saved = try lib.resolve(record, heads: versions.map(\.revision))
            desk.adopt(try lib.read())
            desk.panel = nil
            desk.visit(.item(saved.id))
        }
    }

    private func stop() {
        desk.jobs.first { $0.id == job }?.cancel()
    }

    private func propose() {
        guard let source, source.record.id == id, allowAssistance, !structured, !suggesting,
              combined == present(source) else { return }
        let variants = versions
        let directions = instructions
        clarification = ""
        receipt = ""
        job = desk.perform("Merge suggestion", record: id, finish: { job = nil }) { library in
            let attempt = try MergeAssistance(source: source, versions: variants, instructions: directions,
                                              workspace: library.id, options: AgentOptions.load())
            try attempt.check(library.read(), excluded: desk.excludedContext)
            let reply = try await attempt.response.complete(timeout: .seconds(90), maxBytes: 68_000)
            try Task.checkCancellation()
            guard allowAssistance, desk.library === library, !desk.dirty.contains(id),
                  case .merge(let active) = desk.panel, active == id else { return }
            let usage = UsageTotals(reply.usage)
            receipt = reply.execution.model + " · " + usage.summary + " · " + usage.splitLabel
            switch try attempt.answer(reply.text, in: library.read(), options: AgentOptions.load(), excluded: desk.excludedContext) {
            case .question(let message): clarification = message
            case .review(let record): _ = try desk.add(record, author: "Agent")
            case .apply(let candidate):
                let merged = try library.resolve(candidate, heads: variants.map(\.revision), author: "Agent merge")
                desk.adopt(try library.read())
                desk.panel = nil
                desk.visit(.item(merged.id))
            }
        }
    }
}

private struct CitationReview: View {
    @EnvironmentObject var desk: Desk
    let change: CitationChange

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ReferenceButton(ref: change.manuscript)
            Text(change.reason)
            HStack {
                Text("Existing").subhead()
                ReferenceButton(ref: change.citation.current)
            }
            HStack {
                Text("Incoming").subhead()
                ReferenceButton(ref: change.latest)
            }
            DisclosureGroup("Compare proposed BibTeX · " + change.citation.key) {
                OutputText(text: change.replacement)
                Button("Copy entry") { copyString(change.replacement) }
            }
            HStack {
                Button("Keep current entry") { resolve(false) }.help("Pause updates for this reference. Resume them from Cite a source.")
                if change.file != nil {
                    Button("Use new metadata") { resolve(true) }
                } else {
                    Button("Open bibliography") {
                        let file = desk.state.current[change.manuscript.record]?.record.content.project?.files.keys.sorted()
                            .first { $0.lowercased().hasSuffix(".bib") }
                        var ref = change.manuscript
                        ref.file = file
                        desk.follow(ref)
                    }
                }
            }
        }.tableSurface()
    }

    private func resolve(_ update: Bool) {
        desk.attempt {
            try desk.flush()
            desk.accept(try desk.store().decideCitation(change, update: update))
            Task { await desk.refresh() }
        }
    }
}
