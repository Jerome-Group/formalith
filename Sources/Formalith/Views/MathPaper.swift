import SwiftUI
import WebKit

struct PaperSection: Equatable {
    var key: UUID?
    var source: String
    var links: [InlineLink]? = nil
    var role: Block.Role? = nil
}

extension PaperSection {
    init(_ block: Block) {
        self.init(key: block.id, source: block.text.isEmpty ? "_Empty section_" : block.reviewedText, links: block.inlineLinks,
                  role: block.text.isEmpty ? nil : block.role)
    }
}

struct MathPaper: View {
    @EnvironmentObject private var desk: Desk
    @Environment(\.inInspector) private var inInspector
    var sections: [PaperSection]
    var size: CGFloat
    var reading: Bool
    var lesson = false
    var current: UUID?
    var onPick: ((UUID, Bool) -> Void)?
    var onQuote: ((UUID?, String, PassageAction?) -> Void)?
    @State private var height: CGFloat = 36
    @State private var unavailable = false

    init(_ text: String, size: CGFloat = 14, reading: Bool = false, lesson: Bool = false, links: [InlineLink]? = nil, onQuote: ((UUID?, String, PassageAction?) -> Void)? = nil) {
        sections = [PaperSection(source: text, links: links)]
        self.size = size
        self.reading = reading
        self.lesson = lesson
        self.onQuote = onQuote
    }

    init(sections: [PaperSection], size: CGFloat, current: UUID? = nil,
         onPick: ((UUID, Bool) -> Void)? = nil, onQuote: ((UUID?, String, PassageAction?) -> Void)? = nil) {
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
            var markers = CitationMarkers()
            let citations = sections.map { markers.assign($0.links?.readingCitations(in: desk.state) ?? []) }
            PaperFrame(paper: self, citations: citations, desk: desk, library: desk.library, open: { desk.openCitation($0, fromInspector: inInspector) }, height: $height, failed: $unavailable)
                .frame(maxWidth: .infinity).frame(height: max(18, height))
                .accessibilityLabel("Typeset mathematics")
        }
    }
}

private final class FlowingPaper: WKWebView {
    var study: ((PassageAction) -> Void)?

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        if let study { PassageAction.prepend(to: menu, apply: study) }
    }

    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX),
           let parent = superview?.enclosingScrollView {
            parent.scrollWheel(with: event)
        } else { super.scrollWheel(with: event) }
    }
}

private struct PaperFrame: NSViewRepresentable {
    let paper: MathPaper
    let citations: [[ReadingCitation]]
    let desk: Desk
    let library: Library?
    let open: (InlineLink) -> Void
    @Binding var height: CGFloat
    @Binding var failed: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor private static let storage = WKWebsiteDataStore.nonPersistent()

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = Self.storage
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.userContentController.add(context.coordinator, name: "paper")
        let view = FlowingPaper(frame: .zero, configuration: config)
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
        coordinator.dismissPreview()
        nsView.configuration.userContentController.removeScriptMessageHandler(forName: "paper")
        nsView.navigationDelegate = nil
        nsView.stopLoading()
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        let delegate = context.coordinator
        let old = delegate.frame.paper
        let changed = delegate.frame.citations != citations
        delegate.frame = self
        if old.sections != paper.sections || changed {
            (view as? FlowingPaper)?.study = nil
            delegate.dismissPreview()
        }
        if changed || old.sections != paper.sections || old.size != paper.size || old.reading != paper.reading || old.lesson != paper.lesson || old.current != paper.current {
            delegate.render(view)
        }
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var frame: PaperFrame
        var ready = false
        init(_ frame: PaperFrame) { self.frame = frame }

        let hover = ReferenceHover()

        func dismissPreview() { hover.close() }

        private func citation(in id: String, text: String) -> (PaperSection, ReadingCitation)? {
            guard let index = frame.paper.sections.firstIndex(where: { ($0.key?.uuidString ?? "") == id }),
                  let citation = frame.citations[index].first(where: { $0.text == text }) else { return nil }
            return (frame.paper.sections[index], citation)
        }

        private func show(_ value: [String: Any], in view: WKWebView) {
            hover.close()
            guard let x = value["x"] as? Double, let y = value["y"] as? Double,
                  let width = value["width"] as? Double, let height = value["height"] as? Double,
                  [x, y, width, height].allSatisfy({ $0.isFinite }) else { return }
            let rect = CGRect(x: x, y: view.isFlipped ? y : view.bounds.height - y - height, width: width, height: height)
            if let symbol = value["symbol"] as? String, let name = value["name"] as? String {
                hover.show(at: rect, in: view) {
                    HStack(spacing: 10) {
                        Text(symbol).serif(18)
                        Text(name).font(.body.weight(.medium))
                    }.padding(.horizontal, 12).padding(.vertical, 7)
                }
                return
            }
            guard let id = value["id"] as? String, let text = value["text"] as? String,
                  let (row, displayed) = citation(in: id, text: text), let ref = displayed.target.resolved,
                  let library = frame.library else { return }
            let citation = displayed.target
            let earlier = displayed.status == InlineLink.Status.earlier.rawValue
            let desk = frame.desk
            let paragraph = value["paragraph"] as? String ?? ""
            hover.show(at: rect, in: view) { [weak self] in
                ReferenceCard(ref: ref, library: library, label: citation.label, earlier: earlier,
                              paragraph: paragraph, open: { [weak self] in self?.follow(citation, in: row) })
                    .environmentObject(desk)
            }
        }

        private func follow(_ citation: InlineLink, in row: PaperSection) {
            dismissPreview()
            if let id = row.key { frame.paper.onPick?(id, false) }
            frame.open(citation)
        }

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
            let values: [[String: Any]] = paper.sections.enumerated().map { index, row in
                let links = frame.citations[index].map { citation -> [String: Any] in
                    ["text": citation.text, "label": citation.label, "status": citation.status,
                     "page": citation.page ?? "", "coveredBy": citation.coveredBy, "marker": citation.marker ?? 0]
                }
                return ["key": row.key?.uuidString ?? "", "source": row.source, "links": links, "role": row.role?.rawValue ?? ""]
            }
            view.callAsyncJavaScript("window.canSelectPassage = interactive; render(sections, size, reading, current, lesson)", arguments: [
                "sections": values, "interactive": paper.onQuote != nil, "size": Double(paper.size), "reading": paper.reading, "lesson": paper.lesson, "current": paper.current?.uuidString ?? ""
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
            case "preview":
                if let value = body["value"] as? [String: Any], let web = message.webView { show(value, in: web) }
            case "hidePreview": hover.leave()
            case "citation":
                if let value = body["value"] as? [String: String], let key = value["id"], let text = value["text"],
                   let (row, link) = citation(in: key, text: text) {
                    follow(link.target, in: row)
                }
            case "link":
                if let link = body["value"] as? String, let url = URL(string: link),
                   ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil { NSWorkspace.shared.open(url) }
            case "select", "edit":
                if let value = body["value"] as? String, let id = UUID(uuidString: value) { frame.paper.onPick?(id, name == "edit") }
            case "quote":
                guard let value = body["value"] as? [String: String], let quote = value["quote"],
                      let callback = frame.paper.onQuote, let view = message.webView as? FlowingPaper else { return }
                let key = UUID(uuidString: value["id"] ?? "")
                view.study = quote.isEmpty ? nil : { callback(key, quote, $0) }
                callback(key, quote, nil)
            default: break
            }
        }
    }
}
