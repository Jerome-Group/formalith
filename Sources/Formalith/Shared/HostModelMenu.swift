import SwiftUI

struct HostModelMenu: View {
    let link: MacLink

    var body: some View {
        if let service = link.services, let model = link.model {
            Menu {
                Button("Use host default · " + (service.model?.label ?? "Codex")) { link.choose(nil) }
                ForEach(MathProfile.allCases, id: \.self) { profile in
                    if let pick = service.choices.first(where: { $0.id == profile.model && $0.effort == profile.effort }) {
                        Button(profile.rawValue + " · " + pick.label) { link.choose(pick) }
                    }
                }
                Divider()
                let grouped = Dictionary(grouping: service.choices, by: \.id)
                ForEach(grouped.keys.sorted(), id: \.self) { name in
                    Menu(name) {
                        ForEach(grouped[name] ?? [], id: \.self) { choice in
                            Button { link.choose(choice) } label: {
                                if choice == link.override { Label(choice.effort ?? "Default", systemImage: "checkmark") }
                                else { Text(choice.effort ?? "Default") }
                            }
                        }
                    }
                }
            } label: {
                Label(model.label, systemImage: "desktopcomputer").lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }.disabled(service.choices.isEmpty)
        } else {
            Text(link.connected ? "Codex unavailable" : "Mac offline").foregroundStyle(.secondary)
        }
    }
}
