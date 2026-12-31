import SwiftUI

enum WindowBand: String, Codable, CaseIterable {
    case narrow = "Narrow"
    case standard = "Standard"
    case laptop = "Laptop"
    case wide = "Wide"
    case studio = "Studio"

    init(width: CGFloat) {
        switch width {
        case ..<1220: self = .narrow
        case ..<1536: self = .standard
        case ..<1900: self = .laptop
        case ..<2220: self = .wide
        default: self = .studio
        }
    }

    var range: String {
        switch self {
        case .narrow: "Under 1220"
        case .standard: "1220–1535"
        case .laptop: "1536–1899"
        case .wide: "1900–2219"
        case .studio: "2220 and above"
        }
    }

    var navigator: CGFloat {
        switch self {
        case .narrow, .standard: 206
        case .laptop: 223
        case .wide: 236
        case .studio: 258
        }
    }

    func inspector(_ width: CGFloat) -> CGFloat {
        switch self {
        case .narrow: max(314, width * 0.30)
        case .standard: max(362, width * 0.265)
        case .laptop: max(404, width * 0.252)
        case .wide: width * 0.233
        case .studio: min(650, width * 0.217)
        }
    }
}

struct PanelChoices: Codable, Equatable {
    var navigation: Bool?
    var inspector: Bool?
    var navigationWidth: CGFloat?
    var inspectorWidth: CGFloat?
}

struct WorkspaceLayout: Codable, Equatable {
    let width: CGFloat
    let height: CGFloat
    let band: WindowBand
    let navigation: Bool
    let navigatorWidth: CGFloat
    let inspectorWidth: CGFloat
    let focused: Bool
    var rail: Bool { !navigation && navigatorWidth > 0 }
    var inspector: Bool { inspectorWidth > 0 }
    var center: CGFloat { width - navigatorWidth - inspectorWidth - (focused ? 0 : 1) - (inspector ? 1 : 0) }

    init(size: CGSize, choices: PanelChoices, document: Kind?, pair: Bool, screen: Screen, focus: Bool) {
        width = size.width
        height = size.height
        band = WindowBand(width: size.width)
        focused = focus
        let reference = document == .manuscript || pair
        let automaticNavigation = document == nil || document == .goal || document == .subject ||
            width >= (reference ? 1900 : 1536)
        let automaticInspector: Bool
        switch screen {
        case .settings: automaticInspector = false
        case .home, .collection, .discover, .map, .inbox: automaticInspector = width >= 1536
        default: automaticInspector = !reference || width >= 1250
        }
        navigation = !focus && (choices.navigation ?? automaticNavigation)
        let showInspector = !focus && (choices.inspector ?? automaticInspector)
        let reserved: CGFloat = showInspector ? 314 : 0
        let limit = min(400, width - 466 - reserved)
        navigatorWidth = focus ? 0 : navigation ? max(178, min(choices.navigationWidth ?? band.navigator, limit)) : 46
        let maximum = min(840, width - navigatorWidth - 462)
        let desired = choices.inspectorWidth ?? band.inspector(width).rounded()
        inspectorWidth = showInspector ? max(304, min(desired, maximum)) : 0
    }

    static func initial(in available: CGSize) -> CGSize {
        CGSize(width: max(960, min(available.width - 24, (available.width * 0.95).rounded())),
               height: max(620, min(available.height - 40, (available.height * 0.936).rounded())))
    }
}

extension Desk {
    var windowBand: WindowBand { WindowBand(width: viewport.width) }
    var panelChoices: PanelChoices {
        get { layout.panels?[windowBand.rawValue] ?? PanelChoices() }
        set {
            var values = layout.panels ?? [:]
            values[windowBand.rawValue] = newValue == PanelChoices() ? nil : newValue
            layout.panels = values.isEmpty ? nil : values
        }
    }

    var display: WorkspaceLayout { display(using: panelChoices) }

    func display(using requested: PanelChoices) -> WorkspaceLayout {
        var choices = requested
        if let referencePane, choices.inspector == nil {
            choices.inspector = referencePane.fromInspector || viewport.width >= 1900
        }
        if starting || (selected?.kind == .conversation && inspector == .chat) { choices.inspector = false }
        return WorkspaceLayout(size: viewport, choices: choices, document: selected?.kind, pair: sideDocument != nil || referencePane != nil,
                               screen: location.screen, focus: focusMode)
    }

    var sidebar: Bool {
        get { display.navigation }
        set { focusMode = false; panelChoices.navigation = newValue }
    }

    var inspect: Bool {
        get { display.inspector }
        set { focusMode = false; panelChoices.inspector = newValue }
    }

    var mainWindow: NSWindow? {
        NSApp.windows.first(where: { $0.identifier?.rawValue == "desk" }) ??
            NSApp.windows.first(where: { $0.canBecomeMain && $0.contentView != nil })
    }

    var fullScreen: Bool { windowVisible && mainWindow?.styleMask.contains(.fullScreen) == true }

    var windowVisible: Bool { mainWindow?.isVisible == true && mainWindow?.isMiniaturized == false }

    static let windowTimeout = Duration.seconds(4)

    private var changingFullScreen: Bool {
        fullScreenTransitionDeadline.map { $0 > .now } ?? false
    }

    func applyStartupPresentation() {
        guard launchPresentationPending, !quitting, !changingFullScreen, NSApp.isActive,
              let window = mainWindow, window.identifier?.rawValue == "desk", window.isVisible,
              window.isKeyWindow, window.attachedSheet == nil, !window.isMiniaturized else { return }
        launchPresentationPending = false
        if fullScreen != UserDefaults.standard.bool(forKey: "window.fullScreen") {
            window.toggleFullScreen(nil)
        }
    }

    func closeWindow() throws {
        guard let window = mainWindow else { return }
        guard window.attachedSheet == nil else { throw Problem.message("Finish the open dialog before closing this window.") }
        try flush()
        saveArrangement()
        window.performClose(nil)
    }

    func changeWindow(_ mode: String) async throws {
        if mode == "normal" || mode == "fullscreen" { launchPresentationPending = false }
        if mode == "close" {
            if mainWindow?.isVisible == true || mainWindow?.isMiniaturized == true { try closeWindow() }
        } else {
            NSApp.activate(ignoringOtherApps: true)
            if mainWindow?.isMiniaturized == true { mainWindow?.deminiaturize(nil) }
            if !windowVisible { reopenWindow?() }
            mainWindow?.makeKeyAndOrderFront(nil)
        }
        var toggled = false
        let deadline = ContinuousClock.now + Self.windowTimeout
        while ContinuousClock.now < deadline {
            if mode == "close" {
                if mainWindow?.isVisible != true && mainWindow?.isMiniaturized != true { return }
            } else if windowVisible && !changingFullScreen {
                if mode == "show" || (mode == "fullscreen") == fullScreen { return }
                if !toggled {
                    mainWindow?.toggleFullScreen(nil)
                    toggled = true
                }
            }
            try await Task.sleep(for: .milliseconds(40))
        }
        throw Problem.message("The window did not finish changing. Inspect it with observe.")
    }

    func fitWindow(_ size: CGSize? = nil) throws {
        guard let window = mainWindow, windowVisible, let screen = window.screen, !fullScreen, !changingFullScreen else {
            throw Problem.message("Open a workspace window outside full screen first.")
        }
        let available = screen.visibleFrame
        let chosen = size ?? WorkspaceLayout.initial(in: available.size)
        let frame = window.frameRect(forContentRect: CGRect(origin: .zero, size: chosen))
        guard chosen.width >= 960, chosen.height >= 620, frame.width <= available.width, frame.height <= available.height else {
            throw Problem.message("Choose a window of at least 960 × 620 points that fits this display.")
        }
        let origin = CGPoint(x: (available.midX - frame.width / 2).rounded(), y: (available.midY - frame.height / 2).rounded())
        window.setFrame(CGRect(origin: origin, size: frame.size), display: true)
        window.contentView?.layoutSubtreeIfNeeded()
    }
}
