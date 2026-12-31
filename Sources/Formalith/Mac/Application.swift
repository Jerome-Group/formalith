import AppKit
import SwiftUI

@main
enum Launch {
    @MainActor static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if let first = arguments.first, first != "--gui", !first.hasPrefix("-psn"), !first.hasPrefix("-NS"), !first.hasPrefix("-Apple") {
            Task.detached {
                let reply = await CLI.dispatch(arguments)
                let channel = reply.code == 0 ? FileHandle.standardOutput : FileHandle.standardError
                channel.write(reply.data + Data([10]))
                exit(reply.code)
            }
            dispatchMain()
        }
        UserDefaults.standard.register(defaults: ["window.fullScreen": true])
        FormalithApp.main()
    }
}

@MainActor
private final class ApplicationDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let center = NotificationCenter.default
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didEndSheetNotification,
                     NSWindow.didDeminiaturizeNotification, NSWindow.willCloseNotification,
                     NSWindow.willEnterFullScreenNotification, NSWindow.willExitFullScreenNotification,
                     NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
            center.addObserver(self, selector: #selector(workspaceReadinessChanged(_:)), name: name, object: nil)
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        scheduleStartupPresentation()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        scheduleStartupPresentation()
    }

    @objc private func workspaceReadinessChanged(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window.identifier?.rawValue == "desk" else { return }
        let desk = Desk.shared
        switch notification.name {
        case NSWindow.willCloseNotification:
            desk.stopNearby()
            desk.launchPresentationPending = false
            desk.fullScreenTransitionDeadline = nil
            return
        case NSWindow.willEnterFullScreenNotification, NSWindow.willExitFullScreenNotification:
            desk.fullScreenTransitionDeadline = .now + Desk.windowTimeout
            return
        case NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification:
            desk.fullScreenTransitionDeadline = nil
        default: break
        }
        scheduleStartupPresentation()
    }

    private func scheduleStartupPresentation() {
        let desk = Desk.shared
        guard desk.launchPresentationPending else { return }
        DispatchQueue.main.async { desk.applyStartupPresentation() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let desk = Desk.shared
        do { try desk.flush() } catch {
            let alert = NSAlert(error: error)
            alert.messageText = "Resolve unsaved edits before quitting"
            alert.runModal()
            return .terminateCancel
        }
        if !desk.jobs.isEmpty || ProjectSession.hasWorkers || desk.loading {
            let alert = NSAlert()
            alert.messageText = "Stop running work and quit?"
            alert.informativeText = "Formalith will wait for active tools to stop and save their outcomes."
            alert.addButton(withTitle: "Keep Working")
            alert.addButton(withTitle: "Stop and Quit")
            guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        }
        desk.stopNearby()
        desk.host.stop()
        desk.link.suspend()
        desk.quitting = true
        desk.stopEditors()
        guard !desk.jobs.isEmpty || ProjectSession.hasWorkers else { return .terminateNow }
        desk.jobs.forEach { $0.cancel() }
        Task {
            await ProjectSession.drain()
            while !desk.jobs.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
            do { try desk.flush(); sender.reply(toApplicationShouldTerminate: true) }
            catch {
                desk.quitting = false
                try? desk.host.resume()
                desk.link.resume()
                sender.reply(toApplicationShouldTerminate: false)
                desk.report(error)
            }
        }
        return .terminateLater
    }
}

private struct FormalithApp: App {
    @NSApplicationDelegateAdaptor(ApplicationDelegate.self) var delegate
    @StateObject private var desk = Desk.shared

    var body: some Scene {
        Window("Formalith", id: "desk") {
            Workbench().environmentObject(desk)
                .frame(minWidth: 960, minHeight: 620)
                .tint(.jade)
                .onAppear { desk.start() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in
                    do { try desk.flush() } catch { desk.saveError = error.localizedDescription }
                }
        }
        .defaultSize(WorkspaceLayout.initial(in: NSScreen.main?.visibleFrame.size ?? CGSize(width: 1728, height: 1079)))
        .windowStyle(.hiddenTitleBar)
        .commands { DeskCommands(desk: desk) }
    }
}

private struct DeskCommands: Commands {
    @ObservedObject var desk: Desk
    @FocusedValue(\.dashboardQuery) private var dashboardQuery
    @Environment(\.openWindow) var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Show Workspace") { openWindow(id: "desk") }.keyboardShortcut("1")
            Button("Workspaces…") { openWindow(id: "desk"); desk.showWorkspaces() }
                .keyboardShortcut("2").disabled(desk.panel != nil || desk.loading)
            Button("Connect Devices…") { openWindow(id: "desk"); desk.panel = .nearby }
            Button("New Workspace…") { desk.choose(create: true) }
            Button("Open Workspace…") { desk.choose(create: false) }.keyboardShortcut("o", modifiers: [.command, .shift])
            Divider()
            Button("New Note…") { desk.panel = .create(.note) }.keyboardShortcut("n").disabled(desk.library == nil)
            Button("New Chat") { desk.newChat() }.keyboardShortcut("n", modifiers: [.command, .shift]).disabled(desk.library == nil)
            Menu("New") {
                ForEach(Kind.creatable, id: \.self) { kind in
                    Button(kind.label + "…") { desk.begin(kind) }
                }
            }.disabled(desk.library == nil)
            Button("Import from Overleaf or Git…") { desk.panel = .exchange(nil) }.disabled(desk.library == nil)
            Button("Import…") { desk.chooseImport() }.keyboardShortcut("o").disabled(desk.library == nil)
            Button("Export…") { if let item = desk.selected { desk.panel = .export(item) } }
                .keyboardShortcut("e", modifiers: [.command, .shift]).disabled(desk.selected == nil)
        }
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { openWindow(id: "desk"); desk.visit(.settings) }.keyboardShortcut(",")
        }
        CommandGroup(replacing: .saveItem) {
            Button("Close Window") { desk.attempt { try desk.closeWindow() } }
                .keyboardShortcut("w")
            Button("Save Now") { desk.attempt { try desk.flush(); desk.tell("Saved") } }
                .keyboardShortcut("s").disabled(desk.library == nil)
        }
        CommandGroup(after: .sidebar) {
            Button("Search Workspace…") { desk.panel = .search(dashboardQuery ?? "") }.keyboardShortcut("k").disabled(desk.library == nil)
            Button("Go to Page, Section or Line…") { desk.panel = .switcher(.document) }
                .keyboardShortcut("l").disabled(desk.library == nil)
            Button("Show Commands…") { desk.panel = .switcher(.commands) }
                .keyboardShortcut("p", modifiers: [.shift, .command]).disabled(desk.library == nil)
            Button("Toggle Navigator") { desk.sidebar.toggle() }.keyboardShortcut("0")
            Button("Toggle Inspector") { desk.inspect.toggle() }.keyboardShortcut("0", modifiers: [.command, .option])
            Button("Show Agent") { desk.focusAgent() }.keyboardShortcut("j").disabled(desk.library == nil)
            Button(desk.focusMode ? "Exit Focus" : "Focus Document") { desk.focusMode.toggle() }
                .keyboardShortcut("\\", modifiers: [.command, .shift])
            Button("Fit Workspace to Display") { desk.attempt { try desk.fitWindow() } }.disabled(desk.fullScreen)
            Button("Use Automatic Layout") { desk.panelChoices = PanelChoices(); desk.focusMode = false }
            Divider()
            Button("Go Back") { desk.back() }.keyboardShortcut("[")
            Button("Go Forward") { desk.forward() }.keyboardShortcut("]")
            Button("Close Document") { desk.close(desk.location.screen) }
                .keyboardShortcut("w", modifiers: [.command, .option]).disabled(!desk.tabs.contains(desk.location.screen))
        }
        CommandMenu("Mathematics") {
            Button("Attention Map") { desk.visit(desk.attentionScreen) }.keyboardShortcut("m", modifiers: [.option, .command])
            Button("Find Literature") { desk.visit(.discover) }.keyboardShortcut("l", modifiers: [.option, .command])
            Button("Calculator") { desk.visit(.calculator) }.keyboardShortcut("=", modifiers: [.command, .option])
            Button("Review Changes") { desk.visit(.inbox) }.keyboardShortcut("r", modifiers: [.command, .shift])
            Divider()
            Button("Running Tasks…") { desk.panel = .jobs }
            Button("Refresh Workspace") { Task { await desk.refresh(true) } }
        }
    }
}
