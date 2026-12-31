import SwiftUI

struct RequestPanel: View {
    @EnvironmentObject private var desk: Desk
    let turn: Turn
    let trace: AgentTrace
    @State private var tab = "Run"
    @State private var index = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            SheetTop("Request and tool history")
            HStack {
                Badge(turn.mode.rawValue)
                Badge(turn.status.rawValue.capitalized, turn.status == .finished ? .jade : .rust)
                Text(turn.question).lineLimit(1)
                Spacer()
                Text(turn.date.formatted()).font(.caption).foregroundStyle(.secondary)
            }
            Picker("Details", selection: $tab) {
                ForEach(["Run", "Context", "Actions", "Requests"], id: \.self) { value in Text(value).tag(value) }
            }.pickerStyle(.segmented).labelsHidden()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch tab {
                    case "Context": context
                    case "Actions": actions
                    case "Requests": payload
                    default: details
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(3)
            }.frame(height: min(495, desk.viewport.height * 0.55)).tableSurface().id(tab)
            HStack {
                Button("Copy complete receipt") {
                    desk.attempt {
                        let data = try Codec.encode(trace, pretty: true)
                        copyString(String(decoding: data, as: UTF8.self))
                    }
                }
                Text("Includes private context and any attached images.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { desk.panel = nil }.keyboardShortcut(.defaultAction)
            }
        }.sheetSurface(745)
    }

    @ViewBuilder private var details: some View {
        if let chosen = trace.requested {
            HStack(alignment: .top, spacing: 24) {
                provider("Requested", chosen)
                Divider()
                if let actual = trace.execution { provider("Observed", actual) }
                else { Text("No provider run was confirmed.").frame(maxWidth: .infinity, alignment: .leading) }
            }
            Text("The account label identifies a ChatGPT login on this Mac or a saved API key version. Usage totals come from the provider. Check the account for billing.")
                .font(.callout).foregroundStyle(.secondary)
        } else { Text(turn.provider) }
        Divider()
        LabeledContent("Workspace authority", value: trace.access)
        LabeledContent("Review edits", value: trace.reviewChanges ? "Every change" : "Automatic within scope")
        LabeledContent("Guided drafts", value: trace.reviewChanges || trace.reviewDrafts ? "Review first" : "Save automatically")
        if let entry = turn.recordedUsage {
            let value = UsageTotals(entry)
            LabeledContent("Usage", value: value.summary)
            LabeledContent("Tokens", value: value.splitLabel)
        }
        Divider()
        LabeledContent("Task", value: trace.turn.uuidString)
        if let value = turn.trace.nonempty { Text(verbatim: value).font(.caption.monospaced()) }
    }

    private func provider(_ label: String, _ info: AgentTrace.Provider) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionTitle(label)
            Text(info.route).fontWeight(.medium)
            Text(info.billing).foregroundStyle(.secondary)
            Text((info.model ?? "Account default") + " · " + (info.effort ?? "Default effort")).monospaced()
            if let client = info.client { Text("Codex CLI " + client) }
            if let account = info.account { Text("Account label " + account.shortDigest).font(.caption.monospaced()) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var context: some View {
        let manifest = trace.manifest
        SectionTitle("At send time")
        if let version = manifest.policyVersion {
            Text("Context policy \(version) · rank affects attention only. Check the assumptions and sources of each claim.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Text("The context below excludes your new message and earlier chat. The Requests tab shows the full input sent to the adapter.")
            .font(.callout).foregroundStyle(.secondary)
        if let digest = manifest.textDigest { Text(digest).font(.caption.monospaced()) }
        if let ref = manifest.selection {
            ReferenceButton(ref: ref)
            if let quote = ref.quote.nonempty {
                DisclosureGroup(manifest.selectedReply == true ? "Selected exchange" : "Selected text") { Text(verbatim: quote) }
            }
        }
        let unavailable = (manifest.citations ?? []).filter { $0.status != "Available" }
        if !unavailable.isEmpty {
            DisclosureGroup("Unavailable or excluded citations (\(unavailable.count))") {
                ForEach(Array(unavailable.enumerated()), id: \.offset) { _, entry in
                    Text(entry.status + " · " + desk.state.caption(entry.reference)).foregroundStyle(Color.rust)
                }
            }
        }
        ForEach(Array(((manifest.passages ?? []) + manifest.excerpts).enumerated()), id: \.offset) { _, row in
            DisclosureGroup {
                if let reasons = row.reasons { Text(reasons.joined(separator: " · ")).font(.caption).foregroundStyle(Color.jade) }
                ReferenceButton(ref: row.reference)
                Text(verbatim: row.text)
            } label: {
                HStack {
                    Text(mathLabel: row.title).lineLimit(1)
                    Spacer()
                    Badge(row.label)
                    Text(row.reference.revision.shortDigest).font(.caption.monospaced())
                }
            }
        }
        if manifest.omitted > 0 { Text("\(manifest.omitted) omitted to fit the request.").foregroundStyle(Color.rust) }
        Button("Copy context text") { copyString(manifest.text) }
    }

    @ViewBuilder private var actions: some View {
        if trace.actions.isEmpty { Text("No workspace tools called.") }
        ForEach(Array(trace.actions.enumerated()), id: \.offset) { number, text in
            Text("\(number + 1). \(text)").font(.callout.monospaced())
        }
        if let changes = turn.changes, !changes.isEmpty {
            Divider()
            SectionTitle("Saved changes", changes.count)
            ForEach(Array(changes.enumerated()), id: \.offset) { _, change in
                ReferenceButton(ref: change.saved)
                Text(change.reason).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var payload: some View {
        if trace.requests.indices.contains(index) {
            Picker("Request", selection: $index) {
                ForEach(trace.requests.indices, id: \.self) { i in
                    let value = trace.requests[i]
                    Text("\(i + 1) · \(value.boundary) · \(value.data.utf8.count.formatted()) bytes").tag(i)
                }
            }
            let text = trace.requests[index].data
            Text("Codex records the local App Server input. API requests show the prepared JSON body. These records cannot establish what a remote model processed.")
                .font(.callout).foregroundStyle(.secondary)
            Button("Copy exact body") { copyString(text) }
            if text.utf8.count > 65_536 { Badge("Long request · preview truncated", .rust) }
            Text(verbatim: display(text)).font(.system(size: 11, design: .monospaced))
        } else { Text("No request body was recorded.") }
    }

    private func display(_ text: String) -> String {
        if text.utf8.count > 65_536 { return String(decoding: text.utf8.prefix(65_536), as: UTF8.self) }
        guard let json = try? JSONSerialization.jsonObject(with: text.utf8Data),
              let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else {
            return text
        }
        return String(decoding: data, as: UTF8.self)
    }
}
