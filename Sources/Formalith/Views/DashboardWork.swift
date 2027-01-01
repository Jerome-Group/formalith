import SwiftUI

struct GoalCompanions: View {
    @EnvironmentObject private var desk: Desk
    let item: Saved
    let overview: WorkspaceOverview

    var body: some View {
        let course = overview.courses[item.id] != nil
        let links = overview.companions(of: item, in: desk.state).filter { !course || $0.item.kind != .conversation }
        if !links.isEmpty {
            Divider()
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 178), spacing: 16, alignment: .topLeading)],
                      alignment: .leading, spacing: 12) {
                ForEach(links) { link in
                    Button { desk.follow(link.target, in: item.id) } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Label([course ? link.courseAction : link.role, link.target.locator.nonempty].compactMap { $0 }.joined(separator: " · "),
                                  systemImage: link.item.kind.symbol)
                                .font(.callout.weight(.medium)).foregroundStyle(Theme.secondary)
                            if !course || link.item.kind == .source && link.item.record.displayTitle != overview.courses[item.id]?.current?.step.displayTitle {
                                Text(mathLabel: link.item.record.displayTitle).fontWeight(.medium).multilineTextAlignment(.leading).lineLimit(2)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(desk.state.caption(link.target))
                }
            }
        }
    }
}

struct NextWork: View {
    @EnvironmentObject private var desk: Desk
    let overview: WorkspaceOverview
    let featured: Saved?

    var body: some View {
        let suggestions = overview.suggestions(for: featured?.id)
        let scoped = !suggestions.isEmpty
        let rows = scoped ? suggestions : overview.suggestions(for: nil)
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    SectionTitle(scoped && featured != nil ? "Next in this goal" : "Next in this workspace")
                    Spacer()
                    Button {
                        let topic = scoped ? featured?.title ?? desk.title : desk.title
                        desk.workspaceChat(draft: "Help me prioritize the unfinished work in “\(topic)”. Use the steps, exercises and drafts already here. Link each suggestion to its source. Leave the records unchanged.")
                    } label: { Label("Plan with chat", systemImage: "bubble.left") }.buttonStyle(ActionStyle(.plain))
                }
                ForEach(rows) { row in
                    Button { desk.follow(row.target, in: scoped ? featured?.id : row.item.record.goals.first) } label: {
                        HStack(spacing: 13) {
                            Image(systemName: row.symbol).foregroundStyle(Color.jade).frame(width: 22)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(row.action).font(.callout).foregroundStyle(.secondary)
                                Text(mathLabel: row.title).fontWeight(.medium).multilineTextAlignment(.leading).lineLimit(2)
                            }
                            Spacer()
                            Image(systemName: "arrow.right").foregroundStyle(Color.jade)
                        }.contentShape(Rectangle()).padding(.vertical, 4)
                    }.buttonStyle(.plain).help(row.title)
                    if row.id != rows.last?.id { Divider() }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
