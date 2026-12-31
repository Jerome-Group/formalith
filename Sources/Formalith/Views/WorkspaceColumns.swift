import SwiftUI

extension EnvironmentValues {
    @Entry var inInspector = false
}

struct WorkspaceColumns<Content: View>: View {
    @EnvironmentObject var desk: Desk
    @ViewBuilder var document: () -> Content
    @GestureState private var left: CGFloat = 0
    @GestureState private var right: CGFloat = 0

    var body: some View {
        let base = desk.display
        let size = adjusted(base, leading: left, trailing: right)
        HStack(spacing: 0) {
            if size.navigation {
                Navigator().frame(width: size.navigatorWidth)
                grip("Navigator width", leading: true, base: base)
            } else if size.rail {
                NavigationRail().frame(width: size.navigatorWidth)
                Divider().frame(width: 1)
            }
            document().frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
            if size.inspector {
                grip("Inspector width", leading: false, base: base)
                InspectorPane().environment(\.inInspector, true).frame(width: size.inspectorWidth)
            }
        }
    }

    private func adjusted(_ base: WorkspaceLayout, leading: CGFloat, trailing: CGFloat) -> WorkspaceLayout {
        if leading == 0 && trailing == 0 { return base }
        var choices = desk.panelChoices
        if leading != 0 { choices.navigationWidth = base.navigatorWidth + leading }
        if trailing != 0 { choices.inspectorWidth = base.inspectorWidth - trailing }
        return desk.display(using: choices)
    }

    private func grip(_ title: String, leading: Bool, base: WorkspaceLayout) -> some View {
        Color.rule.frame(width: 1)
            .overlay {
                Rectangle().fill(.clear).frame(width: 8).contentShape(Rectangle())
                    .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .updating(leading ? $left : $right) { value, state, _ in state = value.translation.width }
                        .onEnded { value in resize(leading, delta: value.translation.width, base) })
                    .onTapGesture(count: 2) {
                        if leading { desk.panelChoices.navigationWidth = nil }
                        else { desk.panelChoices.inspectorWidth = nil }
                    }
            }
            .accessibilityLabel(title)
            .accessibilityAdjustableAction { direction in
                resize(leading, delta: (direction == .increment ? 20 : -20) * (leading ? 1 : -1), base)
            }.zIndex(1)
    }

    private func resize(_ leading: Bool, delta: CGFloat, _ base: WorkspaceLayout) {
        let clamped = adjusted(base, leading: leading ? delta : 0, trailing: leading ? 0 : delta)
        if leading { desk.panelChoices.navigationWidth = clamped.navigatorWidth.rounded() }
        else { desk.panelChoices.inspectorWidth = clamped.inspectorWidth.rounded() }
    }
}

private struct NavigationRail: View {
    @EnvironmentObject var desk: Desk

    var body: some View {
        VStack(spacing: 12) {
            Button { desk.sidebar = true } label: { Brand(size: 25) }.buttonStyle(.plain).help("Show navigator").accessibilityLabel("Show navigator")
            ScrollView {
                VStack(spacing: 10) {
                    NavigatorMenu(compact: true)
                    entry(.home)
                    Glyph("Workspace chat", "bubble.left.and.bubble.right") { desk.workspaceChat() }
                    entry(.inbox).overlay(alignment: .topTrailing) {
                        if desk.state.reviewCount > 0 { Circle().fill(Color.rust).frame(width: 6, height: 6) }
                    }
                    Divider().padding(.horizontal, 8)
                    ForEach(CollectionView.allCases, id: \.self) { kind in entry(.collection(kind)) }
                    Divider().padding(.horizontal, 8)
                    entry(.discover)
                    entry(.calculator)
                }.frame(maxWidth: .infinity)
            }.scrollIndicators(.hidden)
            entry(.settings)
        }.padding(.vertical, 13).background(Color.margin)
    }

    private func entry(_ screen: Screen) -> some View {
        Glyph(screen.title(desk.state), screen.symbol(desk.state), active: screen == desk.location.screen) {
            desk.visit(screen)
        }
    }
}

struct LayoutPreferences: View {
    @AppStorage("reader.fit") private var readingFit = ReadingFit.automatic
    @AppStorage("window.fullScreen") private var fullScreen = true
    @EnvironmentObject var desk: Desk

    var body: some View {
        let band = desk.windowBand
        SettingsColumns {
            HStack {
                SectionTitle(band.rawValue + " window")
                Spacer()
                Text("\(Int(desk.viewport.width)) × \(Int(desk.viewport.height)) pt").monospacedDigit().foregroundStyle(.secondary)
                if !desk.fullScreen { Button("Fit display") { desk.attempt { try desk.fitWindow() } } }
            }
            Toggle("Start in full screen on this Mac", isOn: $fullScreen)
            Picker("Source PDFs", selection: $readingFit) {
                ForEach(ReadingFit.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
            }.pickerStyle(.segmented)
            Text("Panels adapt to the space inside the window. Formalith remembers your choices for this width and work goal on this Mac.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if desk.library != nil {
                VStack(alignment: .leading, spacing: 13) {
                    Text(mathLabel: desk.state.name(desk.goal)).fontWeight(.medium)
                    option("Navigator", value: $desk.panelChoices.navigation, off: "Icons")
                    option("Inspector", value: $desk.panelChoices.inspector, off: "Hidden")
                    Text("Drag either divider to resize a panel. Double-click the divider to restore its automatic width.")
                        .foregroundStyle(.secondary).font(.callout)
                    Button("Restore automatic panels") { desk.panelChoices = PanelChoices(); desk.focusMode = false }
                        .disabled(desk.panelChoices == PanelChoices() && !desk.focusMode)
                }.tableSurface()
            }
        } secondary: {
            SectionTitle("Automatic layouts")
            ForEach(WindowBand.allCases, id: \.rawValue) { size in
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(size.rawValue).fontWeight(.medium).foregroundStyle(size == band ? Color.jade : .primary)
                        .frame(width: 80, alignment: .leading)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(size.range + " pt").monospacedDigit().foregroundStyle(.secondary)
                        Text(summary(size)).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Divider()
            }
            Text("⌘0 toggles navigation. ⌥⌘0 toggles the inspector. ⇧⌘\\ focuses the active document and restores the previous arrangement when pressed again.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private func option(_ label: String, value: Binding<Bool?>, off: String) -> some View {
        HStack {
            Text(label).frame(width: 82, alignment: .leading)
            Picker(label, selection: value) {
                Text("Automatic").tag(nil as Bool?)
                Text("Open").tag(true as Bool?)
                Text(off).tag(false as Bool?)
            }.labelsHidden().pickerStyle(.segmented)
        }
    }

    private func summary(_ size: WindowBand) -> String {
        switch size {
        case .narrow: "Use icons beside the document. Hide the inspector when comparing documents or writing LaTeX."
        case .standard: "Read with the agent beside you. Use icons to keep room for the page."
        case .laptop: "Show the navigator for single documents and fold it into icons for paired work."
        case .wide: "Keep both side panels open while comparing two documents."
        case .studio: "Give the navigator and agent wider columns around the writing area."
        }
    }
}
