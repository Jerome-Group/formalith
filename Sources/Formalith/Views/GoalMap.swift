import SwiftUI

struct WorkspaceMap: View {
    @EnvironmentObject private var desk: Desk
    let root: UUID?
    @State private var links = false

    var body: some View {
        if let root, let item = desk.state.current[root], let goal = item.record.content.goal,
           desk.location.anchor?.block == nil {
            VStack(spacing: 0) {
                HStack {
                    Button { desk.visit(.item(root)) } label: {
                        Label(MathLabel.plain(item.record.displayTitle), systemImage: "scope").lineLimit(1)
                    }.buttonStyle(.plain).help(item.title)
                    Spacer()
                    Picker("Map", selection: $links) {
                        Text("Roadmap").tag(false)
                        Text("All links").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                }.padding(.horizontal, 18).padding(.vertical, 10)
                Divider()
                if links { AttentionMap(root: root) }
                else { GoalMap(item: item, goal: goal) }
            }
        } else {
            AttentionMap(root: root)
        }
    }
}

private struct GoalMap: View {
    @EnvironmentObject private var desk: Desk
    @Environment(\.documentSize) private var space
    let item: Saved
    let goal: Goal
    @State private var sourcesExpanded = false

    var body: some View {
        PaperScroll(maxWidth: 1160) {
            VStack(alignment: .leading, spacing: 8) {
                Text(mathLabel: item.title).serif(28)
                if !goal.objective.isEmpty {
                    MathPaper(goal.objective, size: TextSize.note)
                }
            }
            if space.width >= 850 {
                HStack(alignment: .top, spacing: 42) {
                    path
                    material.frame(width: min(400, space.width * 0.34))
                }
            } else {
                path
                material
            }
        }
    }

    private var path: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                SectionTitle("Reading path", goal.path.count)
                Spacer()
                Button("Open goal") { desk.visit(.item(item.id)) }.buttonStyle(.link)
            }
            if goal.path.isEmpty {
                Text("Add steps to the path in your goal, or ask for a reading plan.").foregroundStyle(.secondary)
                Button("Plan in chat") { desk.visit(.item(item.id)); desk.newChat(expanded: true) }
            } else {
                let current = item.resumeStep(in: desk.state)?.id
                let guide = desk.overview.courses[item.id]
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(goal.path.enumerated()), id: \.element.id) { index, step in
                        let color = step.stage == .revisit ? Color.rust : current == step.id || step.stage == .done ? Color.jade : .secondary
                        HStack(alignment: .top, spacing: 14) {
                            VStack(spacing: 0) {
                                Text("\(index + 1)").monospacedDigit().font(.callout.weight(.semibold))
                                    .frame(width: 28, height: 28)
                                    .foregroundStyle(current == step.id ? Color.parchment : color)
                                    .background(current == step.id ? color : color.opacity(0.13), in: Circle())
                                if index + 1 < goal.path.count {
                                    Rectangle().fill(Color.rule).frame(width: 2)
                                    Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            VStack(alignment: .leading, spacing: 7) {
                                Button {
                                    desk.visit(.item(item.id), anchor: item.reference(block: step.id))
                                } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(guide?.row(for: step)?.mapLabel ?? step.stage.rawValue).font(.caption.weight(.semibold)).foregroundStyle(color)
                                        Text(mathLabel: step.displayTitle).font(.title3.weight(.medium))
                                    }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                }.buttonStyle(.plain).help(step.title)
                                if step.id == current, !step.reason.isEmpty {
                                    Text(step.reason).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                }
                                if let ref = step.source {
                                    ReferenceButton(ref: ref, title: "Read " + (desk.state.current[ref.record]?.record.displayTitle ?? "source"))
                                }
                            }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                                .background(current == step.id ? Theme.card : Color.clear, in: RoundedRectangle(cornerRadius: 10))
                                .padding(.bottom, 10)
                        }
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var material: some View {
        let materials = GoalMaterials(item, in: desk.state)
        let guide = desk.overview.courses[item.id]
        let work = materials.work.filter { $0.kind != .exercise || guide?.represented.contains($0.id) != true }
        let sources = materials.sources
        return VStack(alignment: .leading, spacing: 15) {
            SectionTitle("Work in this goal", work.count)
            if work.isEmpty { Text("Notes, exercises and conversations will appear here.").foregroundStyle(.secondary) }
            ForEach(work) { entry in
                HStack {
                    EntryRow(item: entry, detail: entry.kind.label, compact: true)
                    Glyph("Explore links", "point.3.connected.trianglepath.dotted") { desk.visit(.map(entry.id)) }
                }
                Divider()
            }
            if sources.count == 1, let source = sources.first {
                SectionTitle("Source")
                EntryRow(item: source, compact: true)
            } else if !sources.isEmpty {
                DisclosureGroup("Sources · \(sources.count)", isExpanded: $sourcesExpanded) {
                    ForEach(sources) { source in EntryRow(item: source, compact: true) }
                }.disclosureGroupStyle(SourceDisclosureStyle())
            }
        }.frame(maxWidth: .infinity, alignment: .leading).tableSurface(16)
    }
}
