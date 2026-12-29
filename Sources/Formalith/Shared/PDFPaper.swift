import PDFKit
import SwiftUI

enum PDFPaper: String {
    case automatic, original, dark

    func isDark(in scheme: ColorScheme) -> Bool {
        self == .dark || (self == .automatic && scheme == .dark)
    }
}

@MainActor @Observable
final class PDFHistory: NSObject {
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private weak var view: PDFView?

    func observe(_ view: PDFView?) {
        let center = NotificationCenter.default
        center.removeObserver(self, name: .PDFViewChangedHistory, object: self.view)
        self.view = view
        if let view {
            center.addObserver(self, selector: #selector(changed), name: .PDFViewChangedHistory, object: view)
        }
        changed()
    }

    @objc private func changed() {
        canGoBack = view?.canGoBack == true
        canGoForward = view?.canGoForward == true
    }

    func back() { view?.goBack(nil) }
    func forward() { view?.goForward(nil) }
}

struct PDFHistoryActions: View {
    let history: PDFHistory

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
