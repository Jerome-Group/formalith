import SwiftUI

enum TextSize {
    static let interface = 12.0
    static let note = 14.0
    static let editor = 13.0
    static let conversation = 13.0
}

extension Color {
    static let jade = adaptive(0x126957, 0x77D7BD)
    static let parchment = adaptive(0xFCFBF8, 0x202221)
    static let margin = adaptive(0xF2F3EF, 0x1B1D1D)
    static let ink = adaptive(0x1F3230, 0xE9EDE7)
    static let chalk = adaptive(0xEBF3EF, 0x223831)
    static let rust = adaptive(0xA64622, 0xF19D70)
    static let rule = adaptive(0xDCDFD9, 0x3D4342)
    static let lake = adaptive(0x326B8F, 0x8ABDD8)

    private static func adaptive(_ light: Int, _ dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let n = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(n >> 16) / 255, green: CGFloat(n >> 8 & 255) / 255,
                           blue: CGFloat(n & 255) / 255, alpha: 1)
        })
    }
}

extension View {
    func serif(_ size: CGFloat = 26, _ weight: Font.Weight = .medium) -> some View {
        font(.system(size: size, weight: weight, design: .serif)).foregroundStyle(Color.ink)
    }

    func tableSurface(_ inset: CGFloat = 12) -> some View {
        padding(inset).background(Color(nsColor: .textBackgroundColor).opacity(0.62), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.rule, lineWidth: 0.7))
    }

    func subhead() -> some View {
        font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
    }

    func field() -> some View {
        textFieldStyle(.plain).padding(.horizontal, 9).padding(.vertical, 7)
            .background(Color(nsColor: .textBackgroundColor).opacity(0.68), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.rule, lineWidth: 0.8))
    }

    func sheetSurface(_ width: CGFloat = 520, padding: CGFloat = 22) -> some View {
        self.padding(padding).frame(width: width).background(Color.parchment)
    }
}

struct MenuGlyph: View {
    let title: String
    let symbol: String

    init(_ title: String, _ symbol: String) {
        self.title = title
        self.symbol = symbol
    }

    var body: some View {
        Label {
            Text(title)
        } icon: {
            if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
                Image(nsImage: image)
            }
        }.labelStyle(.iconOnly).accessibilityLabel(title).help(title)
    }
}

struct Glyph: View {
    var text: String
    var name: String
    var active: Bool
    var action: () -> Void
    @State private var hover = false

    init(_ text: String, _ name: String, active: Bool = false, action: @escaping () -> Void) {
        self.text = text
        self.name = name
        self.active = active
        self.action = action
    }
    var body: some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 13, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? Color.jade : Color.primary)
                .frame(width: 25, height: 25)
                .background(active ? Color.jade.opacity(0.12) : hover ? Color.secondary.opacity(0.12) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(text).accessibilityLabel(text).onHover { hover = $0 }
    }
}

struct Badge: View {
    var text: String
    var colour: Color
    init(_ text: String, _ colour: Color = .jade) { self.text = text; self.colour = colour }
    var body: some View {
        Text(text).font(.system(size: 10, weight: .semibold)).lineLimit(1).foregroundStyle(colour)
            .padding(.horizontal, 6).padding(.vertical, 3).background(colour.opacity(0.10), in: RoundedRectangle(cornerRadius: 4))
    }
}

struct PaperScroll<Content: View>: View {
    @Environment(\.documentSize) private var space
    var maxWidth: CGFloat
    @ViewBuilder var content: Content

    init(maxWidth: CGFloat = 850, @ViewBuilder content: () -> Content) {
        self.maxWidth = maxWidth
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) { content }
                .frame(maxWidth: maxWidth, alignment: .leading).padding(.horizontal, space.width < 555 ? 14 : space.width < 720 ? 20 : 30)
                .padding(.top, space.height < 650 ? 15 : 28).padding(.bottom, 80).frame(maxWidth: .infinity)
        }.background(Color.parchment)
    }
}

struct Empty: View {
    let title: String
    let detail: String
    let symbol: String
    init(_ title: String, _ detail: String, symbol: String = "square.and.pencil") {
        self.title = title
        self.detail = detail
        self.symbol = symbol
    }
    var body: some View {
        VStack(spacing: 9) {
            Image(systemName: symbol).font(.system(size: 26, weight: .light)).foregroundStyle(Color.jade)
            Text(title).serif(19)
            Text(detail).font(.callout).foregroundStyle(.secondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        }.multilineTextAlignment(.center).frame(maxWidth: 380).padding(25).frame(maxWidth: .infinity)
    }
}

struct EntryRow: View {
    @EnvironmentObject private var desk: Desk
    let item: Saved
    var detail: String?
    var showDate = false
    var action: (() -> Void)?
    @State private var hover = false

    var body: some View {
        Button {
            if let action { action() } else { desk.visit(.item(item.id)) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: item.kind.symbol).font(.system(size: 14)).foregroundStyle(Color.jade).frame(width: 21)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).fontWeight(.medium).lineLimit(1)
                    if let detail = detail?.nonempty { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                }
                Spacer(minLength: 4)
                if item.record.content.note?.draft == true { Badge("Draft", .rust) }
                if item.record.archived { Badge("Archived", .secondary) }
                if showDate { Text(item.date, style: .relative).font(.caption).foregroundStyle(.tertiary).lineLimit(1) }
            }.padding(.vertical, 8).padding(.horizontal, 7).contentShape(Rectangle())
                .background(hover ? Color.jade.opacity(0.065) : .clear, in: RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(.plain).onHover { hover = $0 }.contextMenu { ItemMenu(item: item) }
    }
}

struct ItemMenu: View {
    @EnvironmentObject private var desk: Desk
    let item: Saved
    var body: some View {
        Button("Open") { desk.visit(.item(item.id)) }
        if ![.proposal, .relation].contains(item.kind) { Button("Show attention map") { desk.visit(.map(item.id)) } }
        Button("Include in next question") { desk.extraContext.insert(item.id); desk.inspect = true; desk.inspector = .chat }
        Button("Link to…") { desk.panel = .connect(item.ref) }
        Button("Copy record ID") { copyString(item.id.uuidString) }
        Button("Export…") { desk.panel = .export(item) }
        Divider()
        Button(item.record.archived ? "Return to workspace" : "Move to archive") {
            desk.mutate(item.id) { $0.archived.toggle() }
        }
    }
}

struct ReferenceButton: View {
    @EnvironmentObject private var desk: Desk
    var ref: Reference
    var title: String?
    var body: some View {
        if let digest = ref.sourceDigest, !desk.state.available(ref) {
            VStack(alignment: .leading, spacing: 5) {
                Label(desk.state.caption(ref), systemImage: "icloud.slash").lineLimit(2).foregroundStyle(Color.rust)
                Text("Original unavailable").font(.caption)
                Button("Restore exact copy…") { desk.restoreOriginal(ref) }.buttonStyle(.link)
            }.help(digest)
        } else {
            let location = desk.state.readingLocation(ref)
            let moved = location?.sourceDigest != ref.sourceDigest && location != nil
            let link = desk.state.current[ref.record]?.record.content.source?.link(for: ref)
            HStack(spacing: 4) {
                Button { desk.follow(location ?? ref) } label: {
                    let target = moved ? " → \(location?.locator ?? "")" : ""
                    Label((title ?? desk.state.caption(ref)) + target, systemImage: title == nil ? "arrow.up.left" : "book")
                        .font(.callout).lineLimit(2).multilineTextAlignment(.leading)
                }.buttonStyle(.link).help(title == nil ? (ref.quote.nonempty ?? "Open reference") : desk.state.caption(ref))
                if moved {
                    Glyph("Open original", "clock.arrow.circlepath") { desk.follow(ref) }
                } else if let link, link.route == .choose, let item = desk.state.current[ref.record] {
                    Glyph("Compare editions", "rectangle.split.2x1") { desk.panel = .edition(item, link) }
                }
            }
                .contextMenu {
                    Button("Attach to question") { desk.askAbout(ref) }
                    if let location, location.revision != ref.revision {
                        Button("Open exact original") { desk.follow(ref) }
                    }
                    if let link, let item = desk.state.current[ref.record] {
                        Button("Compare editions…") { desk.panel = .edition(item, link) }
                    }
                    Button("Copy quotation") { copyString(ref.quote) }.disabled(ref.quote.isEmpty)
                    Button("Copy revision") { copyString(ref.revision) }
                    if let digest = ref.sourceDigest { Button("Copy source digest") { copyString(digest) } }
                }
        }
    }
}

struct LabeledText: View {
    let label: String
    let prompt: String
    @Binding var value: String
    var lines = 1
    init(_ label: String, _ value: Binding<String>, _ prompt: String = "", lines: Int = 1) {
        self.label = label
        self.prompt = prompt
        self._value = value
        self.lines = lines
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).subhead()
            TextField(prompt, text: $value, axis: .vertical).lineLimit(lines...max(lines, 24)).field().accessibilityLabel(label)
        }
    }
}

struct SectionTitle: View {
    var name: String
    var count: Int?
    init(_ name: String, _ count: Int? = nil) { self.name = name; self.count = count }
    var body: some View {
        HStack(spacing: 8) {
            Text(name).font(.system(size: 14, weight: .semibold))
            if let count { Text("\(count)").font(.caption).foregroundStyle(.secondary).monospacedDigit() }
        }
    }
}

@MainActor func copyString(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

extension Desk {
    func discussAnnotation(_ item: Saved) {
        attempt {
            try flush()
            let saved = try store().get(item.id)
            guard let mark = saved.record.content.annotation, !saved.record.archived else { throw Problem.message("Open a current annotation.") }
            askAbout(mark.passage, mark.answer.isEmpty ? mark.question : "")
            extraContext.insert(item.id)
            excludedContext.remove(item.id)
            excludedContext.remove(mark.passage.record)
            replyingTo = saved.ref
        }
    }

    func askAbout(_ ref: Reference, _ prompt: String? = nil, mode preset: TutorMode? = nil) {
        panel = nil
        replyingTo = nil
        readAlong = []
        attachment = ref
        focusAgent()
        if let prompt { composer = prompt }
        if let preset { mode = preset }
    }
}
