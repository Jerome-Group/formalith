import SwiftUI
import WebKit

struct PaperSection: Equatable {
    var key: UUID?
    var source: String
}

struct MathPaper: View {
    var sections: [PaperSection]
    var size: CGFloat
    var reading: Bool
    var current: UUID?
    var onPick: ((UUID, Bool) -> Void)?
    var onQuote: ((UUID?, String) -> Void)?
    @State private var height: CGFloat = 36
    @State private var unavailable = false

    init(_ text: String, size: CGFloat = 14, reading: Bool = false, onQuote: ((UUID?, String) -> Void)? = nil) {
        sections = [PaperSection(source: text)]
        self.size = size
        self.reading = reading
        self.onQuote = onQuote
    }

    init(sections: [PaperSection], size: CGFloat, current: UUID? = nil,
         onPick: ((UUID, Bool) -> Void)? = nil, onQuote: ((UUID?, String) -> Void)? = nil) {
        self.sections = sections
        self.size = size
        self.current = current
        self.reading = true
        self.onPick = onPick
        self.onQuote = onQuote
    }

    var body: some View {
        if unavailable {
            VStack(alignment: .leading) {
                Text("Equation renderer unavailable").font(.caption).foregroundStyle(.secondary)
                Text(sections.map(\.source).joined(separator: "\n\n")).textSelection(.enabled)
            }
        } else {
            PaperFrame(paper: self, height: $height, failed: $unavailable)
                .frame(maxWidth: .infinity).frame(height: max(18, height))
                .accessibilityLabel("Typeset mathematics")
        }
    }
}

private struct PaperFrame: NSViewRepresentable {
    let paper: MathPaper
    @Binding var height: CGFloat
    @Binding var failed: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor private static let storage = WKWebsiteDataStore.nonPersistent()

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = Self.storage
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.userContentController.add(context.coordinator, name: "paper")
        let view = WKWebView(frame: .zero, configuration: config)
        view.setValue(false, forKey: "drawsBackground")
        view.navigationDelegate = context.coordinator
        let directory = Device.assets.appendingPathComponent("Math", isDirectory: true)
        let document = directory.appendingPathComponent("index.html")
        if FileManager.default.fileExists(atPath: document.path) {
            view.loadFileURL(document, allowingReadAccessTo: directory)
        } else { DispatchQueue.main.async { failed = true } }
        return view
    }

    static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        nsView.configuration.userContentController.removeScriptMessageHandler(forName: "paper")
        nsView.navigationDelegate = nil
        nsView.stopLoading()
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        let delegate = context.coordinator
        let old = delegate.frame.paper
        delegate.frame = self
        if old.sections != paper.sections || old.size != paper.size || old.reading != paper.reading || old.current != paper.current {
            delegate.render(view)
        }
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var frame: PaperFrame
        var ready = false
        init(_ frame: PaperFrame) { self.frame = frame }

        func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            render(view)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { frame.failed = true }

        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let url = action.request.url
            decisionHandler(url?.isFileURL == true && url?.lastPathComponent == "index.html" ? .allow : .cancel)
        }

        func render(_ view: WKWebView) {
            guard ready else { return }
            let paper = frame.paper
            let values: [[String: String]] = paper.sections.map { ["key": $0.key?.uuidString ?? "", "source": $0.source] }
            view.callAsyncJavaScript("render(sections, size, reading, current)", arguments: [
                "sections": values, "size": Double(paper.size), "reading": paper.reading, "current": paper.current?.uuidString ?? ""
            ], in: nil, in: .page) { [weak self] result in
                if case .failure = result { self?.frame.failed = true }
            }
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any], let name = body["name"] as? String else { return }
            switch name {
            case "height":
                if let value = body["value"] as? NSNumber, value.doubleValue.isFinite, value.doubleValue > 0 {
                    let height = min(CGFloat(value.doubleValue), 500_000)
                    if frame.height != height { frame.height = height }
                }
            case "reveal":
                if let box = body["value"] as? [String: Double], let y = box["y"], let height = box["height"],
                   y.isFinite, height.isFinite, let web = message.webView {
                    DispatchQueue.main.async { [weak web] in
                        guard let web else { return }
                        _ = web.scrollToVisible(NSRect(x: 0, y: max(0, y - 15), width: 1, height: min(120, height + 30)))
                    }
                }
            case "formula":
                if let expression = body["value"] as? String { copyString(expression) }
            case "link":
                if let link = body["value"] as? String, let url = URL(string: link),
                   ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil { NSWorkspace.shared.open(url) }
            case "select", "edit":
                if let value = body["value"] as? String, let id = UUID(uuidString: value) { frame.paper.onPick?(id, name == "edit") }
            case "quote":
                if let value = body["value"] as? [String: String], let quote = value["quote"] {
                    frame.paper.onQuote?(UUID(uuidString: value["id"] ?? ""), quote)
                }
            default: break
            }
        }
    }
}
