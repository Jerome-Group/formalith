import PDFKit
import SwiftUI

class SinglePagePDFView: PDFView {
    override var displayMode: PDFDisplayMode {
        get { super.displayMode }
        set {
            super.displayMode = newValue == .singlePage || newValue == .twoUp ? .singlePage : .singlePageContinuous
        }
    }
}

enum PDFPaper: String {
    case automatic, original, dark

    func isDark(in scheme: ColorScheme) -> Bool {
        self == .dark || (self == .automatic && scheme == .dark)
    }
}

struct PDFHistory<Position> {
    private var previous: [Position] = []
    private var following: [Position] = []

    var canGoBack: Bool { !previous.isEmpty }
    var canGoForward: Bool { !following.isEmpty }

    mutating func leave(_ here: Position) {
        if previous.count >= 100 { previous.removeFirst() }
        previous.append(here)
        following.removeAll()
    }

    mutating func back(from here: Position) -> Position? {
        guard let target = previous.popLast() else { return nil }
        following.append(here)
        return target
    }

    mutating func forward(from here: Position) -> Position? {
        guard let target = following.popLast() else { return nil }
        previous.append(here)
        return target
    }
}

@MainActor
protocol PDFNavigation {
    var canGoBack: Bool { get }
    var canGoForward: Bool { get }
    func back()
    func forward()
}

struct PDFHistoryActions: View {
    let history: any PDFNavigation

    var body: some View {
        Button("Back in PDF", systemImage: "arrow.uturn.backward", action: history.back)
            .disabled(!history.canGoBack)
        Button("Forward in PDF", systemImage: "arrow.uturn.forward", action: history.forward)
            .disabled(!history.canGoForward)
    }
}

struct PDFPaperPicker: View {
    @AppStorage("pdfPaper") private var paper = PDFPaper.automatic

    var body: some View {
        Picker("PDF appearance", selection: $paper) {
            Label("Match system", systemImage: "circle.lefthalf.filled").tag(PDFPaper.automatic)
            Label("Original colors", systemImage: "sun.max").tag(PDFPaper.original)
            Label("Dark paper", systemImage: "moon").tag(PDFPaper.dark)
        }
        .pickerStyle(.inline)
    }
}

struct PDFPaperStyle: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @AppStorage("pdfPaper") private var paper = PDFPaper.automatic

    func body(content: Self.Content) -> some View {
        let dark = paper.isDark(in: scheme)
        content
            .contrast(dark ? -0.88 : 1)
            .hueRotation(.degrees(dark ? 180 : 0))
    }
}
