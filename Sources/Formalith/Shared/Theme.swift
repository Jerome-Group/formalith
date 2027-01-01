import SwiftUI

enum Theme {
    static let paper = adaptive(0xF8F9FA, 0x191A1D)
    static let card = adaptive(0xFFFFFF, 0x222428)
    static let sidebar = adaptive(0xF0F1F3, 0x141518)
    static let control = adaptive(0xECEEF1, 0x303236)
    static let sketchPaper = adaptive(0xFFFFFF, 0x0E1013)
    static let ink = adaptive(0x1C2026, 0xECEEF0)
    static let secondary = adaptive(0x585F6B, 0xADB1BA)
    static let border = adaptive(0xDFE2E6, 0x35373C)
    static let accent = adaptive(0x086959, 0x80D9C1)
    static let onAccent = adaptive(0xFFFFFF, 0x102A23)
    static let mist = adaptive(0xE5F2EF, 0x203732)
    static let warning = adaptive(0x9A431E, 0xF1AD77)
    static let blue = adaptive(0x395FA9, 0x9FBEFF)
    static let navy = Color(red: 0.09, green: 0.14, blue: 0.18)
    static let cream = Color.white
    static let seafoam = Color(red: 0.62, green: 0.88, blue: 0.81)

    private static func adaptive(_ light: Int, _ dark: Int) -> Color {
        #if os(macOS)
        Color(nsColor: NSColor(name: nil) { appearance in
            let n = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(n >> 16) / 255, green: CGFloat(n >> 8 & 255) / 255,
                           blue: CGFloat(n & 255) / 255, alpha: 1)
        })
        #else
        Color(uiColor: UIColor { style in
            let n = style.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(n >> 16) / 255, green: CGFloat(n >> 8 & 255) / 255,
                           blue: CGFloat(n & 255) / 255, alpha: 1)
        })
        #endif
    }
}

struct Brand: View {
    let size: CGFloat
    private static let mark: Image = {
        let file = Bundle.main.url(forResource: "FormalithMark", withExtension: "png")
        #if os(macOS)
        if let file, let image = NSImage(contentsOf: file) { return Image(nsImage: image) }
        #else
        if let file, let image = UIImage(contentsOfFile: file.path) { return Image(uiImage: image) }
        #endif
        return Image(systemName: "function")
    }()

    var body: some View {
        Self.mark.resizable().interpolation(.high)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.224, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct ActionStyle: ButtonStyle {
    enum Weight { case primary, secondary, plain }
    let weight: Weight
    @Environment(\.isEnabled) private var enabled
    #if os(macOS)
    @State private var hovering = false
    private let height: CGFloat = 30
    #else
    private let hovering = false
    private let height: CGFloat = 44
    #endif

    init(_ weight: Weight = .secondary) { self.weight = weight }

    func makeBody(configuration: Configuration) -> some View {
        let primary = weight == .primary
        let background = primary ? Theme.accent : weight == .secondary ? Theme.control : .clear
        configuration.label
            .fontWeight(.medium)
            .padding(.horizontal, weight == .plain ? 8 : 12)
            .frame(minHeight: height)
            .foregroundStyle(primary ? Theme.onAccent : weight == .secondary ? Theme.ink : Theme.secondary)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(background)
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.ink.opacity(hovering ? 0.06 : 0)))
            }
            .contentShape(Rectangle())
            .opacity(!enabled ? 0.52 : configuration.isPressed ? 0.68 : 1)
            #if os(macOS)
            .onHover { hovering = $0 }
            #endif
    }
}

struct SourceDisclosureStyle: DisclosureGroupStyle {
    var control = "source-disclosure"
    #if os(macOS)
    private let height: CGFloat = 28
    #else
    private let height: CGFloat = 44
    #endif

    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                configuration.isExpanded.toggle()
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "books.vertical")
                    configuration.label.fontWeight(.medium)
                    Spacer()
                    Image(systemName: configuration.isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity, minHeight: height)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(configuration.isExpanded ? "Expanded" : "Collapsed")
            #if os(macOS)
            .reviewControl(control)
            #else
            .accessibilityIdentifier(control)
            #endif
            if configuration.isExpanded { configuration.content }
        }
    }
}
