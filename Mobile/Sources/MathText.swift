import OSLog
import SwiftUI
import WebKit

struct MathPart: Encodable, Equatable {
    var text: String
    var role = Block.Role.paragraph.rawValue
    var label: String?
    var id: String?
    var links: [Citation] = []
    var outcomes: [Citation] = []
    var question: String?
    var stamp: String?
    var usage: String?
    var status: String?

    struct Citation: Encodable, Equatable {
        let text: String
        let label: String
        let shortLabel: String?
        let status: String
        let target: InlineLink

        enum CodingKeys: String, CodingKey { case text, label, shortLabel, status }
    }

    func linking(_ references: [InlineLink]?, changes: [Turn.Change]? = nil, in state: LibraryState) -> MathPart {
        var part = self
        part.outcomes = (changes ?? []).map { change in
            let destination = change.destination(in: state)
            let label = destination.action + " · " + change.title
            let link = InlineLink(text: label, label: label, targets: [destination.ref])
            let status = link.status(in: state)
            return Citation(text: label, label: label, shortLabel: nil,
                            status: status == .current ? "" : status.rawValue, target: link)
        }
        guard let references, !references.isEmpty else { return part }
        part.text = references.displayText(text)
        let edition = references.namedEdition(in: part.text)
        part.links = references.map { link in
            let status = link.status(in: state)
            let label = link.displayLabel(in: state)
            return Citation(text: link.text, label: label, shortLabel: link.passageLabel(for: edition),
                            status: status == .current ? "" : status.rawValue, target: link)
        }
        return part
    }

    init(_ text: String, role: Block.Role = .paragraph, label: String? = nil, id: UUID? = nil) {
        self.text = text
        self.role = role.rawValue
        self.label = label
        self.id = id?.uuidString
    }

    init(_ block: Block) {
        let unlabelled: [Block.Role] = [.paragraph, .heading, .equation, .code]
        self.init(block.text, role: block.role, label: unlabelled.contains(block.role) ? nil : block.role.rawValue, id: block.id)
    }
}

struct MathSelection: Equatable {
    let block: UUID
    let quote: String
}

struct MathText: View {
    let parts: [MathPart]
    var anchor: UUID?
    var open: ((InlineLink) -> Void)?
    var select: ((MathSelection?) -> Void)?
    var article: StudyArticle?
    var outline: ReadingOutline?
    @AppStorage("readingTextStep") private var step = 0
    @State private var height: CGFloat = 26
    @State private var failed = false
    @ScaledMetric(relativeTo: .body) private var bodySize = 16.0
    private var size: Double { max(14, bodySize + 1.75 * Double(step)) }

    init(_ text: String) { self.parts = [MathPart(text)] }
    init(parts: [MathPart], anchor: UUID? = nil, article: StudyArticle? = nil, outline: ReadingOutline? = nil,
         open: ((InlineLink) -> Void)? = nil,
         select: ((MathSelection?) -> Void)? = nil) {
        self.parts = parts
        self.article = article
        self.outline = outline
        self.anchor = anchor
        self.open = open
        self.select = select
    }

    var body: some View {
        if !failed, Bundle.main.url(forResource: "reader", withExtension: "html", subdirectory: "Math") != nil {
            MathWeb(parts: parts, size: size, anchor: anchor, open: open, select: select,
                    height: $height, failed: $failed, article: article, outline: outline)
                .frame(height: article == nil ? max(height, 20) : nil)
                .frame(maxWidth: .infinity, maxHeight: article == nil ? nil : .infinity)
                .overlay {
                    if article != nil && outline?.items.isEmpty == true {
                        ProgressView("Opening text").padding().allowsHitTesting(false)
                    }
                }
        } else if article != nil {
            ScrollView {
                ForEach(parts.indices, id: \.self) { index in
                    let part = parts[index]
                    if let question = part.question { Text(question).font(.headline) }
                    Text(part.text).textSelection(.enabled)
                }
                .padding()
            }
        } else {
            Text(parts.map(\.text).joined(separator: "\n\n")).textSelection(.enabled)
        }
    }
}

private struct MathWeb: UIViewRepresentable {
    var parts: [MathPart]
    let size: Double
    let anchor: UUID?
    let open: ((InlineLink) -> Void)?
    let select: ((MathSelection?) -> Void)?
    @Binding var height: CGFloat
    @Binding var failed: Bool
    let article: StudyArticle?
    let outline: ReadingOutline?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let coordinator = context.coordinator
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(coordinator, name: article == nil ? "size" : "outline")
        configuration.userContentController.add(coordinator, name: "citation")
        if select != nil { configuration.userContentController.add(coordinator, name: "passage") }
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = coordinator
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.isOpaque = false
        web.scrollView.isScrollEnabled = article != nil
        web.scrollView.contentInsetAdjustmentBehavior = .never
        outline?.web = web
        if let url = Bundle.main.url(forResource: "reader", withExtension: "html", subdirectory: "Math") {
            web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.height = $height
        coordinator.failed = $failed
        coordinator.select = select
        coordinator.open = open
        coordinator.outline = outline
        if coordinator.parts != parts || coordinator.size != size || coordinator.anchor != anchor || coordinator.article != article {
            coordinator.article = article
            coordinator.parts = parts
            coordinator.size = size
            coordinator.anchor = anchor
            coordinator.render(web)
        }
    }

    #if DEBUG
    @MainActor
    static func verifyOfflineMath() async throws -> String {
        let coordinator = Coordinator()
        coordinator.parts = [
            MathPart(#"Use $G_x$ to label the **stabilizer**."#),
            MathPart(#"\frac{|G|}{|G_x|}"#, role: .equation),
            MathPart("<script>window.unexpected = true</script>")
        ]
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 200))
        web.navigationDelegate = coordinator
        guard let url = Bundle.main.url(forResource: "reader", withExtension: "html", subdirectory: "Math") else {
            throw Problem.message("Offline renderer is missing.")
        }
        web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        let javascript = """
        return new Promise((resolve, reject) => {
            const start = performance.now();
            const check = () => {
                if (typeof formalithRender === 'function' && document.querySelector('.katex .mfrac')) {
                    document.fonts.ready.then(() => resolve({
                        formulas: document.querySelectorAll('.katex').length,
                        bold: document.querySelector('strong')?.textContent,
                        safe: window.unexpected === undefined,
                        font: [...document.fonts].some(font => font.status === 'loaded')
                    }), reject);
                } else if (performance.now() - start < 5000) {
                    setTimeout(check, 50);
                } else {
                    reject(new Error('Math renderer produced no fraction.'));
                }
            };
            check();
        })
        """
        for _ in 0..<60 {
            if coordinator.ready { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard coordinator.ready else { throw Problem.message("Local math HTML did not load.") }
        let result = try await web.callAsyncJavaScript(javascript, contentWorld: .page)
        guard let values = result as? [String: Any], values["formulas"] as? Int == 2,
              values["bold"] as? String == "stabilizer", values["safe"] as? Bool == true,
              values["font"] as? Bool == true else {
            throw Problem.message("Local math HTML did not render safe Markdown and bundled KaTeX fonts: \(String(describing: result)).")
        }
        let reader = ReadingOutline()
        reader.web = web
        let excerpt = await reader.excerpt()
        guard excerpt.contains("stabilizer"), excerpt.contains("$G_x$"), excerpt.contains(#"\frac{|G|}{|G_x|}"#) else {
            throw Problem.message("The reading preview lost text or did not preserve TeX.")
        }
        let cost = try await web.callAsyncJavaScript("""
        formalithRender([{question: "Why?", text: "One line", usage: "100 tokens · 75 in · 25 out"}], 18, null);
        return [document.querySelector('.entry .usage')?.textContent ?? '', visibleExcerpt()];
        """, contentWorld: .page)
        guard let values = cost as? [String], values.first == "100 tokens · 75 in · 25 out",
              values.last?.contains("One line") == true, values.last?.contains("tokens") == false else {
            throw Problem.message("Usage must be visible after the reply and omitted from the reading excerpt.")
        }
        let accepted = try await web.callAsyncJavaScript("""
        formalithRender([{question: "Task", text: "Awaiting review", outcomes: [
            {label: "Accepted · <Lines>"}, {label: "Saved · Proof", status: "Earlier version"}
        ]}], 18, null);
        const links = [...document.querySelectorAll('nav.outcomes button')];
        return [...links.map(link => link.textContent), visibleExcerpt()];
        """, contentWorld: .page)
        guard accepted as? [String] == ["Accepted · <Lines>", "Saved · Proof · Earlier version", "Awaiting review"] else {
            throw Problem.message("A saved result lost its link or changed the original reply.")
        }
        let citations = try await web.callAsyncJavaScript("""
        formalithRender([{text: "See [[R1]] and [[R2]]", links: [
            {text: "[[R1]]", label: "Example · p. 2"},
            {text: "[[R2]]", label: "Theorem", status: "Unavailable"}
        ]}], 18, null);
        return [...document.querySelectorAll('button.citation')].map(button => button.textContent);
        """, contentWorld: .page)
        guard citations as? [String] == ["Example · p. 2", "Theorem · Unavailable"] else {
            throw Problem.message("Offline references did not render their destinations and missing state.")
        }
        let quoted = try await web.callAsyncJavaScript("""
        formalithRender([{question: "Read Proposition 3.6", text: "Proposition 3.6, p. 5 [[R1:p5]]",
            links: [{text:"Proposition 3.6", label: "Claim"}, {text:"[[R1:p5]]", label:"Paper · p. 5", shortLabel:"p. 5"}]}], 18, null);
        return [document.querySelector('.question .citation') === null, document.querySelector('.entry > div').textContent.trim()];
        """, contentWorld: .page)
        guard let check = quoted as? [Any], check.count == 2, check[0] as? Bool == true,
              check[1] as? String == "Proposition 3.6, p. 5" else {
            throw Problem.message("Answer citations leaked into the question or repeated the page label: \(String(describing: quoted))")
        }
        let readable = try await web.callAsyncJavaScript(#"""
        formalithRender([
            {text: "Read this."},
            {text: "L_0:\\binom10,\\qquad L_1:\\binom11,\\qquad L_2:\\binom12,\\qquad L_\\infty:\\binom01", role:"Equation"},
            {text: "x+".repeat(80)+"1", role:"Equation"}
        ], 24, null);
        await document.fonts.ready;
        const [short, long] = document.querySelectorAll('.katex-display');
        const px = parseFloat(getComputedStyle(document.querySelector('p')).fontSize);
        long.scrollLeft = long.scrollWidth;
        const metrics = {px, length: long.scrollWidth, visible: long.clientWidth,
                reachable: long.scrollLeft > 0 && !!long.getAttribute('aria-label'),
                contained: document.documentElement.scrollWidth <= window.innerWidth + 1,
                legible: short.scrollWidth <= short.clientWidth + 1 || !!short.getAttribute('aria-label')};
        document.querySelector("main").style.setProperty("--reading-size", "18px");
        fitMath();
        metrics.four = short.scrollWidth <= short.clientWidth + 1;
        return metrics;
        """#, contentWorld: .page)
        guard let layout = readable as? [String: Any], layout["px"] as? Int == 24,
              layout["reachable"] as? Bool == true, layout["contained"] as? Bool == true,
              layout["legible"] as? Bool == true, layout["four"] as? Bool == true else {
            throw Problem.message("Text size or wide formula navigation failed: \(String(describing: readable)).")
        }
        let outline = try await web.callAsyncJavaScript(#"""
        formalithRender([
            {id: "lines", label: "Question 1", question: "Start here", text: "## Lines\nCount them."},
            {id: "flags", label: "Question 2", question: "Next?", text: "## Flags\nCount panels."}
        ], 18, "flags", {reader: true});
        await document.fonts.ready;
        goToSection("part-3", 0);
        return [currentPlace().id, stops.map(node => node.id).join(","), document.querySelector("[aria-current]")?.id,
                document.querySelectorAll("details.question:not([open])").length.toString()];
        """#, contentWorld: .page)
        guard outline as? [String] == ["part-3", "lines,part-1,flags,part-3", "flags", "2"] else {
            throw Problem.message("The conversation outline missed a turn, heading or linked passage.")
        }
        return "Adjustable math, scrollable equations, bundled fonts and citations"
    }
    #endif

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "size")
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "outline")
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "passage")
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "citation")
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        weak var outline: ReadingOutline?
        var article: StudyArticle?
        var height: Binding<CGFloat>?
        var failed: Binding<Bool>?
        var open: ((InlineLink) -> Void)?
        var select: ((MathSelection?) -> Void)?
        var parts: [MathPart] = []
        var size: Double = 16
        var anchor: UUID?
        var ready = false
        private let logger = Logger(subsystem: "org.formalith.Mobile", category: "Math")

        func render(_ web: WKWebView) {
            guard ready, let data = try? JSONEncoder().encode(parts),
                  let source = String(data: data, encoding: .utf8) else { return }
            var layout: [String: Any] = [:]
            if let article {
                layout["heading"] = article.heading
                layout["subtitle"] = article.subtitle
                layout["reader"] = true
                if anchor == nil, let place = UserDefaults.standard.dictionary(forKey: article.placeKey),
                   place["revision"] as? String == article.revision {
                    layout["place"] = place
                }
            }
            web.callAsyncJavaScript("""
            formalithRender(JSON.parse(parts), size, anchor, layout);
            return Math.ceil(document.getElementById('document').getBoundingClientRect().height);
            """, arguments: [
                "parts": source, "size": size, "layout": layout, "anchor": anchor.map { $0.uuidString as Any } ?? NSNull()
            ], in: nil, in: .page) { [weak self] result in
                switch result {
                case .success(let value):
                    if self?.article == nil, let measured = value as? NSNumber { self?.measure(measured) }
                case .failure(let error):
                    self?.logger.error("Offline renderer failed: \(error.localizedDescription, privacy: .public)")
                    self?.failed?.wrappedValue = true
                }
            }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            ready = false
            webView.reload()
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            render(webView)
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let url = navigationAction.request.url
            let reader = Bundle.main.url(forResource: "reader", withExtension: "html", subdirectory: "Math")
            if navigationAction.navigationType == .linkActivated, let url, ["https", "http"].contains(url.scheme ?? "") {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(url?.standardizedFileURL.path == reader?.standardizedFileURL.path ? .allow : .cancel)
        }

        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame else { return }
            if message.name == "outline", let article {
                outline?.receive(message.body, article: article)
                return
            }
            if message.name == "citation" {
                guard let body = message.body as? [String: Any], let index = body["index"] as? Int,
                      parts.indices.contains(index) else { return }
                let part = parts[index]
                if let offset = body["outcome"] as? Int, part.outcomes.indices.contains(offset) {
                    open?(part.outcomes[offset].target)
                } else if let text = body["text"] as? String, let link = part.links.first(where: { $0.text == text }) {
                    open?(link.target)
                }
                return
            }
            if message.name == "passage", let body = message.body as? [String: String] {
                let selected: MathSelection? = if let raw = body["block"], let block = UUID(uuidString: raw),
                                                   let quote = body["quote"]?.nonempty { MathSelection(block: block, quote: quote) }
                                               else { nil }
                Task { @MainActor [weak self] in self?.select?(selected) }
                return
            }
            guard let value = message.body as? NSNumber else { return }
            Task { @MainActor [weak self] in self?.measure(value) }
        }

        private func measure(_ value: NSNumber) {
            guard value.doubleValue.isFinite, value.doubleValue >= 0 else { return }
            let measured = CGFloat(truncating: value)
            if height?.wrappedValue != measured { height?.wrappedValue = measured }
        }
    }
}

#if DEBUG
extension MathText {
    @MainActor
    static func verifyOfflineMath() async throws -> String { try await MathWeb.verifyOfflineMath() }
}
#endif
