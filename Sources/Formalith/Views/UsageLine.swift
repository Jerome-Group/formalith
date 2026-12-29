import SwiftUI

struct UsageLine: View {
    @EnvironmentObject private var desk: Desk
    var value: UsageTotals?
    let scope: UUID?
    var request: UUID?
    var title: String?

    private var totals: UsageTotals? {
        if let value { return value }
        if let scope { return desk.usage?.group(scope)?.totals }
        return desk.usage?.workspace
    }

    var body: some View {
        if let totals, totals.requests > 0 {
            let name = title.map { $0 + " · " } ?? ""
            let heading = name + totals.summary
            Button {
                desk.panel = .usage(scope, request: request)
            } label: {
                ViewThatFits(in: .horizontal) {
                    Text(heading + " · " + totals.splitLabel).fixedSize()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(heading)
                        Text(totals.splitLabel).foregroundStyle(.secondary)
                    }
                }.multilineTextAlignment(.leading)
            }.font(.caption.monospacedDigit()).buttonStyle(.plain).foregroundStyle(Color.jade)
                .accessibilityLabel(heading + " · " + totals.splitLabel).help("Model usage")
        }
    }
}

struct ChatCosts: View {
    @EnvironmentObject private var desk: Desk

    var body: some View {
        if let report = desk.usage, report.workspace.requests > 0 {
            let chat = desk.activeChat.flatMap(report.group)
            let project = desk.modelProject.flatMap(report.group)
            let goal = desk.modelGoal.flatMap(report.group)
            let related = project ?? goal
            let title = project != nil ? "Project" : goal != nil ? "Goal" : "Workspace"
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    if let chat { button("Chat", chat, report, tokens: true) }
                    button(title, related, report, tokens: true)
                }.fixedSize()
                HStack(spacing: 10) {
                    if let chat { button("Chat", chat, report, tokens: false) }
                    button(title, related, report, tokens: false)
                }.fixedSize()
                VStack(alignment: .leading, spacing: 2) {
                    if let chat { button("Chat", chat, report, tokens: true) }
                    button(title, related, report, tokens: true)
                }
            }.font(.caption.monospacedDigit()).buttonStyle(.plain).foregroundStyle(Color.jade)
        }
    }

    private func button(_ title: String, _ group: UsageReport.Group?, _ report: UsageReport, tokens: Bool) -> some View {
        let value = group?.totals ?? report.workspace
        let summary = tokens ? value.summary : value.priceLabel
        return Button(title + " " + summary) { desk.panel = .usage(group?.id) }
            .help("API equivalent").accessibilityLabel(title + " · " + value.summary + " · " + value.splitLabel)
    }
}
