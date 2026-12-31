import SwiftUI

struct ArrangementMenu: View {
    @EnvironmentObject var desk: Desk
    @State private var selecting = false

    var body: some View {
        Menu {
            if let current = desk.selected, current.canPin, current.id != desk.layout.pinned {
                Button("Pin “" + MathLabel.plain(current.title).clipped(30) + "”") { desk.pin(current.id) }
            }
            Button("Choose a companion…") { selecting = true }
            if let pinned = desk.layout.pinned {
                Button("Unpin “" + MathLabel.plain(desk.state.name(pinned)).clipped(30) + "”") { desk.layout.pinned = nil }
                if desk.sideDocument != nil {
                    Button(desk.layout.leading ? "Place companion last" : "Place companion first") { desk.layout.leading.toggle() }
                    if desk.selected?.canPin == true { Button("Make companion active") { desk.swapPanes() } }
                }
                Divider()
                Picker("Arrangement", selection: $desk.layout.axis) {
                    ForEach(PaneLayout.Axis.allCases, id: \.self) { Text($0.rawValue) }
                }
            }
            Divider()
            Button(desk.focusMode ? "Exit focus" : "Focus active document") { desk.focusMode.toggle() }
            if !desk.fullScreen { Button("Fit workspace to display") { desk.attempt { try desk.fitWindow() } } }
            Button("Automatic panels · " + desk.windowBand.rawValue) { desk.panelChoices = PanelChoices(); desk.focusMode = false }
            Button("Reset panes for " + MathLabel.plain(desk.state.name(desk.goal)).clipped(36)) { desk.layout = PaneLayout() }
        } label: {
            MenuGlyph("Arrange documents", desk.layout.axis == .rows ? "rectangle.split.1x2" : "rectangle.split.2x1")
                .foregroundStyle(desk.sideDocument == nil ? Color.ink : .jade).frame(width: 24)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Arrange documents")
            .accessibilityLabel("Arrange documents")
            .popover(isPresented: $selecting) { CompanionPicker() }
    }
}

private struct CompanionPicker: View {
    @EnvironmentObject var desk: Desk
    @Environment(\.dismiss) var dismiss
    @State private var query = ""
    private var entries: [Saved] {
        desk.state.active.filter {
            $0.canPin && $0.id != desk.selected?.id && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query))
        }.sorted {
            let first = $0.record.belongs(to: desk.goal), second = $1.record.belongs(to: desk.goal)
            return first == second ? $0.date > $1.date : first
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Read side by side")
            TextField("Find a note, paper or project", text: $query).textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if entries.isEmpty { Text("No other documents found.").foregroundStyle(.secondary) }
                    ForEach(entries) { item in
                        Button {
                            dismiss()
                            desk.pin(item.id)
                            if desk.selected == nil { desk.visit(.item(item.id), goal: desk.goal) }
                        } label: {
                            HStack {
                                Image(systemName: item.kind.symbol).frame(width: 20).foregroundStyle(Color.jade)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(mathLabel: item.title).lineLimit(2)
                                    Text(mathLabel: item.kind.label + " · " + desk.state.name(item.record.goals.first)).subhead().lineLimit(1)
                                }
                                Spacer()
                                if item.id == desk.layout.pinned { Image(systemName: "pin.fill") }
                            }.contentShape(Rectangle()).padding(.vertical, 3)
                        }.buttonStyle(.plain)
                    }
                }
            }
            Text("Layouts are saved per goal on this Mac.").subhead()
        }.padding(14).frame(width: 365, height: 385)
    }
}

private struct DocumentSizeKey: EnvironmentKey {
    static let defaultValue = CGSize(width: 850, height: 850)
}

extension EnvironmentValues {
    var documentSize: CGSize {
        get { self[DocumentSizeKey.self] }
        set { self[DocumentSizeKey.self] = newValue }
    }
}

struct ReadingPanes<Content: View>: View {
    @EnvironmentObject private var desk: Desk
    @GestureState private var translation: CGSize = .zero
    @ViewBuilder var primary: () -> Content

    var body: some View {
        GeometryReader { bounds in
            let size = bounds.size
            let reading = desk.referencePane
            let companion = reading?.item ?? desk.sideDocument
            let leading = reading == nil && desk.layout.leading
            let needsRoom = [desk.selected?.kind, companion?.kind].contains(.manuscript)
            let vertical = desk.layout.axis == .rows || size.width < 828 ||
                (desk.layout.axis == .automatic && size.width < (needsRoom ? 1020 : 922) && size.height >= 710)
            let total = max(0, (vertical ? size.height : size.width) - 6)
            let minimum = min(total * 0.49, vertical ? 284 : 435)
            let drag = vertical ? translation.height : translation.width
            let sign: Double = leading ? 1 : -1
            let share = min(total - minimum, max(minimum, total * desk.layout.fraction + sign * drag))
            let extent = companion == nil ? 0 : share + 6
            let primarySize = CGSize(width: max(0, size.width - (vertical ? 0 : extent)), height: max(0, size.height - (vertical ? extent : 0)))
            let companionSize = CGSize(width: vertical ? size.width : share, height: max(0, (vertical ? share : size.height) - 32))
            let inset = leading ? extent : 0
            ZStack(alignment: .topLeading) {
                primary()
                    .environment(\.documentSize, primarySize)
                    .frame(width: primarySize.width, height: primarySize.height)
                    .clipped()
                    .offset(x: vertical ? 0 : inset, y: vertical ? inset : 0)
                if let companion {
                    let origin = leading ? 0 : total - share + 6
                    let divider = leading ? share : total - share
                    VStack(spacing: 0) {
                        if let reading {
                            ReferencePane(reading: reading).id(reading.ref).environment(\.documentSize, companionSize)
                        } else {
                            pinBar(companion)
                            Divider()
                            DocumentPage(item: companion).id(companion.id).environment(\.documentSize, companionSize)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }.frame(width: vertical ? size.width : share, height: vertical ? share : size.height).clipped()
                        .offset(x: vertical ? 0 : origin, y: vertical ? origin : 0)
                    grip(vertical)
                        .frame(width: vertical ? size.width : 6, height: vertical ? 6 : size.height)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .updating($translation) { value, state, _ in state = value.translation }
                            .onEnded { value in
                                let delta = vertical ? value.translation.height : value.translation.width
                                desk.layout.fraction = min(0.78, max(0.22, desk.layout.fraction + sign * delta / max(total, 1)))
                            })
                        .onTapGesture(count: 2) { desk.layout.fraction = 0.5 }
                        .accessibilityLabel("Companion size")
                        .accessibilityAdjustableAction { direction in
                            desk.layout.fraction = max(0.22, min(0.78, desk.layout.fraction + (direction == .increment ? 0.05 : -0.05)))
                        }
                        .offset(x: vertical ? 0 : divider, y: vertical ? divider : 0)
                }
            }
        }
    }

    private func pinBar(_ companion: Saved) -> some View {
        HStack {
            Image(systemName: "pin.fill").font(.caption).foregroundStyle(Color.jade)
            Text(mathLabel: companion.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
            Spacer(minLength: 4)
            if desk.selected?.canPin == true {
                Glyph("Make active", "arrow.left.arrow.right") { desk.swapPanes() }
            } else {
                Glyph("Open document", "arrow.up.right") { desk.visit(.item(companion.id), goal: desk.goal) }
            }
            Glyph("Unpin", "xmark") { desk.layout.pinned = nil }
        }.padding(.horizontal, 9).frame(height: 31).background(Color.margin)
    }

    private func grip(_ vertical: Bool) -> some View {
        Color.margin.overlay {
            Capsule().fill(Color.secondary.opacity(0.35)).frame(width: vertical ? 25 : 2, height: vertical ? 2 : 25)
        }.onHover { inside in
            if inside { (vertical ? NSCursor.resizeUpDown : NSCursor.resizeLeftRight).push() }
            else { NSCursor.pop() }
        }
    }
}
