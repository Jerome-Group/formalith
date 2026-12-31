import AppKit
import SwiftUI

struct DevicesButton: View {
    @EnvironmentObject private var desk: Desk
    @ObservedObject var host: MacHost
    var opensDirectory = false

    var body: some View {
        Button { desk.panel = opensDirectory ? .joinMac : .nearby } label: {
            HStack(spacing: 6) {
                if desk.link.connected || host.hosting {
                    Circle().fill(Color.jade).frame(width: 6, height: 6)
                }
                Label(label, systemImage: "desktopcomputer.and.macbook")
                    .lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.right").font(.caption2)
            }.font(.callout)
        }.buttonStyle(.plain).foregroundStyle(Color.jade)
            .help("Use a Mac, iPhone or iPad with this workspace")
    }

    private var label: String {
        if desk.link.paired { return desk.link.status }
        if opensDirectory { return "Connect to a Mac" }
        if host.hosting { return "Hosting · \(host.shares.count) shared" }
        if host.paused { return "Hosting paused" }
        return "Connect devices"
    }
}

struct NearbyPanel: View {
    @EnvironmentObject private var desk: Desk
    private enum Tab: String, CaseIterable { case host = "Host on this Mac", join = "Connect to a Mac" }
    @State private var tab: Tab = .host
    var opensDirectory = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SheetTop("Devices")
            Picker("Connection", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            ScrollView {
                Group {
                    if tab == .host { ShareMac(host: desk.host) }
                    else { UseMac(link: desk.link) }
                }.padding(2).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: min(tab == .join && !desk.link.paired ? 254 : 500, max(245, desk.viewport.height - 220)))
        }.sheetSurface(606)
        .onAppear { tab = opensDirectory || desk.link.paired || (desk.library == nil && desk.host.devices.isEmpty) ? .join : .host }
    }
}

private struct ShareMac: View {
    @EnvironmentObject private var desk: Desk
    @ObservedObject var host: MacHost
    @State private var issue: String?
    @State private var copied = false
    @State private var removing: MacHost.Device?
    @State private var guest = false

    private var local: Library? {
        guard let library = desk.library, library.root.path != desk.link.location(library.id).path else { return nil }
        return library
    }

    private func attempt(_ body: () throws -> Void) {
        issue = nil
        do { try body() } catch { issue = error.localizedDescription }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Image(systemName: "desktopcomputer").font(.title).foregroundStyle(Color.jade)
                VStack(alignment: .leading, spacing: 3) {
                    Text(host.name).font(.headline)
                    Text(host.paused ? "Hosting paused" : "Keep Formalith open on the same network.").foregroundStyle(.secondary)
                }
                Spacer()
                if !host.devices.isEmpty || host.paused {
                    Button(host.paused ? "Resume hosting" : "Pause hosting") { attempt { try host.setPaused(!host.paused) } }
                }
            }
            Toggle("Use this Mac’s Codex and math tools", isOn: Binding(get: { host.allowsWork }, set: { value in
                attempt { try host.setAllowsWork(value) }
            }))
            Text(host.allowsWork
                 ? "A paired device can spend your Codex allowance and build papers. You approve code runs on this Mac."
                 : "Devices can still open, edit and create shared workspaces.").foregroundStyle(.secondary)
            if let issue = issue ?? host.failure { Text(issue).foregroundStyle(Color.rust) }
            if let invite = host.invitation {
                pairing(invite)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Connect your Mac, iPhone or iPad").font(.headline)
                    Text("Paired devices can read and edit shared workspaces, including attachments and history. They can create new workspaces here.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button(host.shares.isEmpty && local != nil ? "Share this workspace and pair" : "Pair a device") {
                        attempt {
                            if host.shares.isEmpty, let local { try host.share(local) }
                            copied = false
                            try host.invite()
                        }
                    }.buttonStyle(ActionStyle(.primary)).disabled(host.paused)
                }.frame(maxWidth: .infinity, alignment: .leading).tableSurface(15)
            }
            if !host.devices.isEmpty {
                SectionTitle("Paired devices", host.devices.count)
                ForEach(host.devices) { device in
                    HStack {
                        Label(device.kind.rawValue, systemImage: device.kind.icon).fontWeight(.medium)
                        Text(device.added.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                        Spacer()
                        Button("Remove", role: .destructive) { removing = device }
                    }
                }
            }
            Divider()
            HStack {
                SectionTitle("Shared workspaces", host.shares.count)
                Spacer()
                if let local, !host.shares.contains(where: { $0.id == local.id }) {
                    Button("Share current workspace") { attempt { try host.share(local) } }
                }
            }
            if host.shares.isEmpty {
                Text(local == nil ? "Open a workspace to add it here." : "Only the workspaces you add here are shared.").foregroundStyle(.secondary)
            }
            ForEach(host.shares) { share in
                HStack {
                    Label(share.space.name, systemImage: "folder").lineLimit(1).help(share.root.path)
                    Spacer()
                    Button("Stop sharing") { attempt { try host.hide(share.id) } }
                }
            }
            if FileManager.default.fileExists(atPath: host.directory.path) {
                Button("Show workspaces created by other devices in Finder") { NSWorkspace.shared.open(host.directory) }.buttonStyle(.link)
            }
            if local != nil {
                Divider()
                DisclosureGroup("Guest access for questions and calculations", isExpanded: $guest) {
                    GuestAccess().padding(.top, 10)
                }
            }
        }
        .onDisappear { host.endInvitation() }
        .alert("Remove this device?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { if let removing { attempt { try host.revoke(removing.id) } } }
        } message: { Text("This stops new requests. Work already saved on that device stays there.") }
    }

    private func pairing(_ invitation: MacHost.Invitation) -> some View {
        HStack(spacing: 24) {
            if let image = invitation.code.pairingImage {
                Image(decorative: image, scale: 1).interpolation(.none).resizable().scaledToFit()
                    .frame(width: 191).clipShape(RoundedRectangle(cornerRadius: 10)).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Scan once to connect").font(.headline)
                Text("On iPhone or iPad, tap Connect to Mac. On another Mac, open Devices → Connect to a Mac and paste the code.")
                    .fixedSize(horizontal: false, vertical: true)
                Text("Keep this code private. Valid until \(invitation.expires.formatted(date: .omitted, time: .shortened)) or until you close this panel.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(copied ? "Copied" : "Copy code") {
                        let board = NSPasteboard.general
                        board.clearContents()
                        copied = board.setString(invitation.code, forType: .string)
                        let stamp = board.changeCount
                        host.onInvitationEnd = { if board.changeCount == stamp { board.clearContents() } }
                    }
                    Button("Cancel") { host.endInvitation() }
                }
            }
        }.tableSurface(15)
    }
}

private struct UseMac: View {
    @EnvironmentObject private var desk: Desk
    let link: MacLink
    @State private var code = ""
    @State private var title = ""
    @State private var issue: String?
    @State private var busy = false
    @State private var forget = false
    @State private var merge: HostedSpace?

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            if link.paired {
                HStack {
                    Label(link.status, systemImage: "desktopcomputer").font(.headline)
                    Spacer()
                    Button("Reconnect") { link.reconnect() }
                    Button("Forget…") { forget = true }
                }
                Text("Open a workspace from this Mac or create one on it. Edits save locally while you’re offline and sync when you reconnect.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    TextField("New workspace name", text: $title).field().onSubmit { create() }
                    Button("Create on Mac", action: create).buttonStyle(ActionStyle(.primary)).disabled(title.nonempty == nil)
                }.disabled(!link.connected)
                Divider()
                ForEach(link.spaces) { item in
                    Button { open(item) } label: {
                        HStack(spacing: 9) {
                            Image(systemName: "folder").foregroundStyle(Color.jade)
                            Text(mathLabel: item.name).fontWeight(.medium)
                            Spacer()
                            if link.includes(item.id) { Text("Available offline").foregroundStyle(.secondary) }
                            Image(systemName: "chevron.right")
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                if link.spaces.isEmpty { Text("No workspaces shared yet.").foregroundStyle(.secondary) }
                if let current = desk.connectedSpace, link.connected {
                    Button("Sync this workspace now") { run { try await link.sync(current.id) } }
                }
            } else {
                Text("Work from your main Mac").serif(19)
                Text("On the Mac with your workspace, choose File → Connect Devices → Host on this Mac. Pair a device and copy the code. Both Macs need to be on the same network.")
                    .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
                HStack {
                    SecureField("Paste pairing code", text: $code).field().onSubmit { pair() }
                    Button("Connect", action: pair).buttonStyle(ActionStyle(.primary)).disabled(code.nonempty == nil)
                }.tableSurface(16)
                Text("Only workspaces you open are saved on this Mac. No shared folder, account or Git setup needed.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if busy || link.connecting { ProgressView().controlSize(.small) }
            if let message = issue ?? link.problem { Text(message).foregroundStyle(Color.rust).fixedSize(horizontal: false, vertical: true) }
        }
        .disabled(busy)
        .alert("Forget the host Mac?", isPresented: $forget) {
            Button("Cancel", role: .cancel) {}
            Button("Forget", role: .destructive) {
                run {
                    for item in link.cached { desk.workspaces.register(link.location(item.id)) }
                    try link.forget()
                }
            }
        } message: { Text("Further changes won’t sync. Saved copies will remain on this Mac.") }
        .alert("Combine with saved work?", isPresented: Binding(get: { merge != nil }, set: { if !$0 { merge = nil } })) {
            Button("Cancel", role: .cancel) {}
            Button("Combine") { if let merge { run { try await desk.openConnected(merge, merging: true) } } }
        } message: { Text("This device has an earlier copy. Combining it sends its saved history and files to the host Mac.") }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        issue = nil
        Task {
            defer { busy = false }
            do { try await operation() } catch { issue = error.localizedDescription }
        }
    }

    private func pair() {
        guard let invitation = code.nonempty else { return }
        code = ""
        run {
            try await link.pair(invitation, as: .mac, excluding: desk.host.hostID)
            if link.spaces.count == 1, let item = link.spaces.first, !link.requiresMerge(item.id) {
                try await desk.openConnected(item)
            }
        }
    }

    private func create() {
        guard let name = title.nonempty else { return }
        run {
            let item = try await link.create(name)
            title = ""
            try await desk.openConnected(item)
        }
    }

    private func open(_ item: HostedSpace) {
        if link.requiresMerge(item.id) { merge = item }
        else { run { try await desk.openConnected(item) } }
    }
}
