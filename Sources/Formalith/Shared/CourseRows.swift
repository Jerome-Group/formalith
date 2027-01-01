import SwiftUI

/// A browsing index. Starting a chat or reading a solution never records an attempt.
struct CourseGuide {
    struct Row: Identifiable {
        let step: Milestone
        let number: Int
        let isCurrent: Bool
        let chat: Saved?
        let note: Saved?
        let exercises: [Saved]
        let replies: Int

        var id: UUID { step.id }
        var label: String {
            if step.stage != .next { return step.stage.rawValue }
            if isCurrent { return replies > 0 ? "Continue" : "Up next" }
            return replies > 0 ? "Started" : "Step \(number)"
        }
        var mapLabel: String {
            if isCurrent || step.stage != .next { return label }
            if replies > 0 { return replies == 1 ? "1 reply" : "\(replies) replies" }
            if !exercises.isEmpty { return exercises.count == 1 ? "1 exercise" : "\(exercises.count) exercises" }
            return "Planned"
        }
        var details: String {
            var items: [String] = []
            if replies > 0 { items.append(replies == 1 ? "1 reply" : "\(replies) replies") }
            if !exercises.isEmpty {
                items.append(exercises.count == 1 ? "1 exercise" : "\(exercises.count) exercises")
            }
            if let count = step.companions?.count, count > 0 {
                items.append(count == 1 ? "1 companion" : "\(count) companions")
            }
            return items.joined(separator: " · ")
        }
    }

    let rows: [Row]
    let represented: Set<UUID>
    let summary: String
    var current: Row? { rows.first(where: \.isCurrent) }
    func row(for step: Milestone) -> Row? { rows.first { $0.id == step.id } }

    init?(_ item: Saved, in state: LibraryState) {
        guard let goal = item.record.content.goal, goal.kind == .course, !goal.path.isEmpty,
              !item.record.archived, state.current[item.id]?.revision == item.revision,
              state.conflicts[item.id] == nil, state.waiting[item.id] == nil else { return nil }
        let focus = item.resumeStep(in: state)?.id
        func usable(_ id: UUID) -> Saved? {
            guard let value = state.current[id], !value.record.archived,
                  state.conflicts[id] == nil, state.waiting[id] == nil else { return nil }
            return value
        }

        let sources = Dictionary(grouping: goal.path.compactMap(\.source), by: \.record)
        var bank: [UUID: [Saved]] = [:]
        let chats = CourseDiscussion.chats(for: item, in: state)
        for entry in state.current.values where entry.kind == .exercise && entry.record.goals.contains(item.id) {
            guard usable(entry.id) != nil, let question = entry.record.content.exercise?.source,
                  sources[question.record] != nil, usable(question.record)?.contains(question) == true else { continue }
            bank[question.record, default: []].append(entry)
        }
        func practice(_ ref: Reference?) -> [Saved] {
            guard let ref, usable(ref.record)?.contains(ref) == true, let list = bank[ref.record] else { return [] }
            let onePaper = sources[ref.record]?.count == 1 && ref.unit == nil && ref.region == nil && ref.quote.isEmpty
            return list.filter { entry in
                guard let origin = entry.record.content.exercise?.source, origin.revision == ref.revision else { return false }
                if let unit = ref.unit { return unit == origin.unit }
                return onePaper || ref.sharesReadingPage(with: origin)
            }.sorted { lhs, rhs in
                let order = lhs.title.localizedStandardCompare(rhs.title)
                return order == .orderedSame ? lhs.id.uuidString < rhs.id.uuidString : order == .orderedAscending
            }
        }

        var linked = Set<UUID>()
        var questions: [UUID: Saved] = [:]
        rows = goal.path.enumerated().map { index, step in
            let chat = chats[step.id]
            let dialogue = chat?.record.content.conversation
            let note = (dialogue?.study ?? goal.study).flatMap(usable).flatMap { $0.kind == .note ? $0 : nil }
            let exercises = practice(step.source)
            for entry in exercises { questions[entry.id] = entry }
            for ref in [step.source].compactMap({ $0 }) + (step.companions ?? []) where usable(ref.record)?.contains(ref) == true {
                linked.insert(ref.record)
            }
            for entry in step.assignments ?? [] where entry.source(in: state) != nil { linked.insert(entry.start.record) }
            if let chat { linked.insert(chat.id) }
            if let note { linked.insert(note.id) }
            let replies = dialogue?.turns.filter { $0.status == .finished && !$0.answer.isEmpty }.count ?? 0
            return Row(step: step, number: index + 1, isCurrent: step.id == focus,
                       chat: chat, note: note, exercises: exercises, replies: replies)
        }
        represented = linked.union(questions.keys)
        let started = rows.filter { $0.replies > 0 }.count
        let attempted = questions.values.filter { $0.record.content.exercise?.attempts.isEmpty == false }.count
        summary = "\(started) of \(rows.count) \(rows.count == 1 ? "chat" : "chats") started" +
            (questions.isEmpty ? "" : " · \(attempted) of \(questions.count) \(questions.count == 1 ? "exercise" : "exercises") attempted")
    }
}

struct CourseRows<Chat: View, Link: View, Work: View>: View {
    let guide: CourseGuide
    let state: LibraryState
    var focus: UUID?
    let open: (Reference) -> Void
    let study: (Milestone, CourseReading) -> Void
    @ViewBuilder var chat: (Milestone) -> Chat
    @ViewBuilder var reading: (Reference) -> Link
    @ViewBuilder var work: (Saved) -> Work
    @State private var expanded: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(guide.rows) { row in
                if focus == nil || row.id == focus {
                    let open = row.id == focus || row.id == expanded
                    if row.number > 1 && focus == nil { Divider() }
                    VStack(alignment: .leading, spacing: 9) {
                        if focus == nil {
                            Button { expanded = open ? nil : row.id } label: {
                                heading(row, open: open)
                            }
                            .buttonStyle(.plain)
                            .accessibilityValue(open ? "Expanded" : "Collapsed")
                            #if os(macOS)
                            .reviewControl("course-step-\(row.number)")
                            #else
                            .accessibilityIdentifier("course-step-\(row.number)")
                            #endif
                        } else { heading(row, open: true) }
                        if open {
                            if let reason = row.step.reason.nonempty {
                                Text(reason).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                            chat(row.step)
                            if let primary = row.step.source { reading(primary) }
                            if let note = row.note { work(note) }
                            if let list = row.step.assignments, !list.isEmpty {
                                assignedReadings(list, row: row)
                            }
                            if let list = row.step.companions, !list.isEmpty {
                                Text("Read alongside").font(.callout.weight(.semibold))
                                ForEach(list, id: \.self) { ref in reading(ref) }
                            }
                            if !row.exercises.isEmpty {
                                Text("Practice").font(.callout.weight(.semibold))
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 162), alignment: .leading)],
                                          alignment: .leading, spacing: 6) {
                                    ForEach(row.exercises) { entry in work(entry) }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(row.isCurrent ? Theme.mist : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func assignedReadings(_ list: [CourseReading], row: CourseGuide.Row) -> some View {
        DisclosureGroup {
            VStack(spacing: 8) {
                ForEach(Array(list.enumerated()), id: \.element) { index, entry in
                    let turns = row.chat?.record.content.conversation?.turns ?? []
                    let part = entry.part(after: turns, in: state)
                    if index > 0 { Divider() }
                    HStack(alignment: .center, spacing: 10) {
                        Button { open(entry.start) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(mathLabel: entry.title).foregroundStyle(Theme.accent)
                                    .font(.callout.weight(.medium))
                                Text(detail(entry, part: part))
                                    .font(.caption).foregroundStyle(part == nil ? Theme.warning : Theme.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                            #if !os(macOS)
                            .frame(minHeight: 44)
                            #endif
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(entry.start.sourceTitle ?? entry.title)
                        if let part {
                            Button(part.action) { study(row.step, entry) }
                                .font(.callout).buttonStyle(ActionStyle()).fixedSize(horizontal: true, vertical: true)
                                .accessibilityHint("Prepare an editable question in this step’s chat")
                                #if os(macOS)
                                .reviewControl("study-reading-\(row.number)-\(index + 1)")
                                #else
                                .accessibilityIdentifier("study-reading-\(row.number)-\(index + 1)")
                                #endif
                        }
                    }
                }
            }
        } label: {
            Text("Reading list · \(list.count)")
        }
        .disclosureGroupStyle(SourceDisclosureStyle(control: "reading-list-\(row.number)"))
    }

    private func detail(_ entry: CourseReading, part: CourseReading.Part?) -> String {
        var details = [entry.location]
        if let heading = entry.stopBefore { details.append("Stop before “\(heading)”") }
        if let part {
            if let pages = entry.pages, part.discussed > 0 {
                details.append("\(part.discussed) of \(pages.count) discussed")
            }
        } else { details.append("Check this edition") }
        return details.joined(separator: " · ")
    }

    private func heading(_ row: CourseGuide.Row, open: Bool) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(String(format: "%02d", row.number)).font(.callout.monospacedDigit().weight(.medium))
                .foregroundStyle(row.isCurrent ? Theme.accent : Theme.secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text(mathLabel: row.step.title).fontWeight(.medium)
                    .fixedSize(horizontal: false, vertical: true)
                let status = row.isCurrent || row.step.stage != .next ? row.label : ""
                let subtitle = [status, row.details].filter { !$0.isEmpty }.joined(separator: " · ")
                if !subtitle.isEmpty {
                    Text(subtitle).font(.callout)
                        .foregroundStyle(row.isCurrent ? Theme.accent : Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if focus == nil {
                Image(systemName: open ? "chevron.up" : "chevron.down")
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.secondary)
            }
        }
        .multilineTextAlignment(.leading)
        #if !os(macOS)
        .frame(minHeight: 44)
        #endif
        .contentShape(Rectangle())
    }
}
