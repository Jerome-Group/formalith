import OSLog
import SwiftUI
import WebKit

struct MathPart: Encodable, Equatable {
    var text: String
    var role = Block.Role.paragraph.rawValue
    var label: String?
    var id: String?
    var links: [ReadingCitation] = []
    var outcomes: [ReadingCitation] = []
    struct Discussion: Encodable, Equatable {
        let id: UUID
        let label: String
    }
    var discussions: [Discussion]?
    var grouped = 0
    var question: String?
    var lesson: Bool?
    var submittedExcerpt: String?
    var directions: [String]?
    var stamp: String?
    var usage: String?
    var total: String?
    var status: String?

    func linking(_ references: [InlineLink]?, changes: [Turn.Change]? = nil, in state: LibraryState) -> MathPart {
        var part = self
        let groups = (changes ?? []).readingGroups(in: state)
        part.grouped = groups.more.count
        part.outcomes = (groups.visible + groups.more).map { change in
            let destination = change.destination(in: state)
            let label = destination.action + " · " + change.title
            let link = InlineLink(text: label, label: label, targets: [destination.ref])
            return ReadingCitation(link, in: state)
        }
        part.links = references?.readingCitations(in: state) ?? []
        return part
    }

    mutating func appendReadings(_ references: [Reference], in state: LibraryState) {
        for reference in references.reversed() where !(links + outcomes).contains(where: { $0.target.resolved == reference }) {
            let source = state.current[reference.record]
            let name = source?.revision == reference.revision ? source?.caption(for: reference) : nil
            let label = name ?? reference.locator.nonempty ?? "Cited version"
            let link = InlineLink(text: label, label: label, targets: [reference])
            outcomes.insert(ReadingCitation(link, in: state), at: 0)
        }
    }

    init(_ text: String, role: Block.Role = .paragraph, label: String? = nil, id: UUID? = nil) {
        self.text = text
        self.role = role.rawValue
        self.label = label
        self.id = id?.uuidString
    }

    init(lesson: String) {
        self.init(lesson)
        self.lesson = true
    }

    init(_ block: Block) {
        let unlabelled: [Block.Role] = [.paragraph, .heading, .equation, .code]
        self.init(block.reviewedText, role: block.role, label: unlabelled.contains(block.role) ? nil : block.role.rawValue, id: block.id)
    }
}

struct MathSelection: Equatable {
    let block: UUID
    let quote: String
}

private struct SymbolNote: Identifiable {
    let id = UUID()
    let symbol: String
    let name: String
    let point: UnitPoint
}

struct MathText: View {
    @State private var notation: SymbolNote?
    let parts: [MathPart]
    var anchor: UUID?
    var open: ((InlineLink) -> Void)?
    var select: ((MathSelection?) -> Void)?
    var followUp: ((UUID, String) -> Void)?
    var article: StudyArticle?
    var outline: ReadingOutline?
    @AppStorage("readingTextStep") private var step = 0
    @State private var height: CGFloat = 0
    @State private var failed = false
    @ScaledMetric(relativeTo: .body) private var bodySize = 16.0
    private var size: Double { max(14, bodySize + 1.75 * Double(step)) }

    init(_ text: String) { self.parts = [MathPart(text)] }
    init(parts: [MathPart], anchor: UUID? = nil, article: StudyArticle? = nil, outline: ReadingOutline? = nil,
         open: ((InlineLink) -> Void)? = nil,
         select: ((MathSelection?) -> Void)? = nil, followUp: ((UUID, String) -> Void)? = nil) {
        var markers = CitationMarkers()
        self.parts = parts.map { part in
            var copy = part
            copy.links = markers.assign(part.links)
            return copy
        }
        self.article = article
        self.outline = outline
        self.anchor = anchor
        self.open = open
        self.select = select
        self.followUp = followUp
    }

    var body: some View {
        if !failed, Bundle.main.url(forResource: "reader", withExtension: "html", subdirectory: "Math") != nil {
            MathWeb(parts: parts, size: size, anchor: anchor, open: open, select: select,
                    followUp: followUp, height: $height, failed: $failed, notation: $notation, article: article, outline: outline)
                .frame(height: article == nil ? max(height, 26) : nil)
                .frame(maxWidth: .infinity, maxHeight: article == nil ? nil : .infinity)
                .popover(item: $notation, attachmentAnchor: .point(notation?.point ?? .center)) { note in
                    HStack(spacing: 13) {
                        Text(verbatim: note.symbol).font(.title)
                        Text(verbatim: note.name).font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding().presentationCompactAdaptation(.popover)
                }
                .overlay {
                    if article != nil && outline?.items.isEmpty == true {
                        ProgressView("Opening text").padding().allowsHitTesting(false)
                    } else if article == nil && height == 0 && parts.contains(where: { $0.text.nonempty != nil }) {
                        ProgressView().controlSize(.small).accessibilityLabel("Opening text").allowsHitTesting(false)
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
    let followUp: ((UUID, String) -> Void)?
    @Binding var height: CGFloat
    @Binding var failed: Bool
    @Binding var notation: SymbolNote?
    let article: StudyArticle?
    let outline: ReadingOutline?

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor private static let storage = WKWebsiteDataStore.nonPersistent()

    func makeUIView(context: Context) -> WKWebView {
        let coordinator = context.coordinator
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = Self.storage
        configuration.userContentController.add(coordinator, name: article == nil ? "size" : "outline")
        configuration.userContentController.add(coordinator, name: "citation")
        configuration.userContentController.add(coordinator, name: "notation")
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
        coordinator.notation = $notation
        coordinator.select = select
        coordinator.followUp = followUp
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
        let sample = try NotebookDocument(#"""
        {"nbformat":4,"cells":[{"cell_type":"code","source":"3/4","outputs":[{"data":{"text/plain":"plain fallback","text/latex":"$\\frac{3}{4}$"}}]}]}
        """#)
        var symbolsShown = [String]()
        coordinator.notation = Binding(get: { nil }, set: { if let value = $0 { symbolsShown.append(value.name) } })
        let config = WKWebViewConfiguration()
        config.userContentController.add(coordinator, name: "notation")
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 200), configuration: config)
        defer { config.userContentController.removeScriptMessageHandler(forName: "notation") }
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
        let turn = Turn(mode: .teach, question: "Keep reading.", answer: "## Orbits and stabilizers\nUse the orbit map.",
                        passage: Reference(record: UUID(), revision: "one", page: 18), status: .finished)
        let second = Turn(mode: .teach, question: "Keep reading.", answer: "## Fixed points\nLet the set be finite.", status: .finished)
        let entries = [turn.id.uuidString: DiscussionEntry(turn, at: 0), second.id.uuidString: DiscussionEntry(second, at: 1)]
        reader.items = [.init(id: turn.id.uuidString, title: turn.question, caption: "Question 1", nested: false)]
        reader.items += (1...20).map { .init(id: "step-\($0)", title: "Step \($0)", caption: nil, nested: true) }
        reader.items.append(.init(id: second.id.uuidString, title: second.question, caption: "Question 2", nested: false))
        reader.active = second.id.uuidString
        guard reader.rows(entries, matching: "").count == 2,
              reader.rows(entries, matching: "page 18").first?.title == "Orbits and stabilizers",
              reader.rows(entries, matching: "orbit map").first?.id == turn.id.uuidString,
              reader.rows(entries, matching: "fixed").first?.id == second.id.uuidString else {
            throw Problem.message("A long chat must distinguish repeated prompts and find topics and pages.")
        }
        reader.active = "step-2"
        guard reader.rows(entries, matching: "").count == 22 else {
            throw Problem.message("The current explanation lost its headings.")
        }
        reader.web = web
        let excerpt = await reader.excerpt()
        guard excerpt.contains("stabilizer"), excerpt.contains("$G_x$"), excerpt.contains(#"\frac{|G|}{|G_x|}"#) else {
            throw Problem.message("The reading preview lost text or did not preserve TeX.")
        }
        let preview = try await web.callAsyncJavaScript("""
        formalithRender([{text: text}], 16, null);
        return [document.querySelectorAll(".katex").length, document.querySelectorAll(".katex-display .mfrac").length,
                document.querySelectorAll(".katex-error").length];
        """, arguments: ["text": excerpt], in: nil, contentWorld: .page)
        guard preview as? [Int] == [2, 1, 0] else {
            throw Problem.message("Passage questions must show both the inline formula and the complete display equation.")
        }
        let alignment = try await web.callAsyncJavaScript(#"""
        const expression = "\\begin{aligned}u&=2t \\tag{1}\\\\\\boxed{u^2&=4t^2}\\tag{2}\\end{aligned}";
        formalithRender([{text: "$$\n" + expression + "\n$$"}], 16, null);
        const root = document.querySelector(".katex");
        return !document.querySelector(".katex-error") && !!root?.querySelector("menclose") &&
            root.querySelector("annotation")?.textContent.trim() === expression &&
            root.querySelector(".katex-html").textContent.includes("(2)") &&
            passageText(root.parentElement.cloneNode(true), true).includes(expression);
        """#, contentWorld: .page)
        guard alignment as? Bool == true else {
            throw Problem.message("The equation tags, boxed result or the original TeX disappeared.")
        }
        let cells = try JSONSerialization.jsonObject(with: Codec.encode(sample.readingParts))
        let output = try await web.callAsyncJavaScript("""
        formalithRender(cells, 16, null);
        return document.querySelectorAll(".katex-display .mfrac").length === 1 &&
            !document.body.innerText.includes("plain fallback") && !document.querySelector(".katex-error");
        """, arguments: ["cells": cells], in: nil, contentWorld: .page)
        guard output as? Bool == true else { throw Problem.message("Notebook output did not typeset the saved fraction.") }
        let symbols = try await web.callAsyncJavaScript(#"""
        formalithRender([{text: "$x \\in G$, $\\epsilon \\to 0$."}], 16, null);
        const symbols = [...document.querySelectorAll(".katex-html [data-notation]")];
        const token = symbols.find(node => node.dataset.notation === "epsilon");
        const range = document.createRange();
        range.selectNodeContents(token);
        getSelection().removeAllRanges();
        getSelection().addRange(range);
        token.click();
        getSelection().removeAllRanges();
        const link = document.createElement("button");
        link.append(token.cloneNode(true));
        document.getElementById("document").append(link);
        link.firstChild.click();
        token.click();
        return symbols.map(node => symbolDetails(node)?.name);
        """#, arguments: [:], in: nil, contentWorld: .page)
        guard let names = symbols as? [String], names.contains("is an element of"), names.contains("epsilon"),
              names.contains("right arrow"), symbolsShown == ["epsilon"] else {
            throw Problem.message("Show one symbol name when tapped, and leave selections and links alone.")
        }
        let cost = try await web.callAsyncJavaScript("""
        formalithRender([{question: "Why?", text: "One line", usage: "100 tokens · 75 in · 25 out",
            total: "Chat · 150 tokens · 100 in · 50 out"}], 18, null);
        return [...document.querySelectorAll('.entry .usage')].map(item => item.textContent).concat(visibleExcerpt());
        """, contentWorld: .page)
        guard let values = cost as? [String], values.prefix(2) == ["100 tokens · 75 in · 25 out", "Chat · 150 tokens · 100 in · 50 out"],
              values.last?.contains("One line") == true, values.last?.contains("tokens") == false else {
            throw Problem.message("Usage must be visible after the reply and omitted from the reading excerpt.")
        }
        let accepted = try await web.callAsyncJavaScript("""
        formalithRender([{question: "Task", text: "Awaiting review", grouped: 2, outcomes: [
            {label: "Review · <Lines>"}, {label: "Saved · Proof", status: "Earlier version"},
            {label: "Saved · Claim"}, {label: "Saved · Example"}
        ]}], 18, null);
        const links = [...document.querySelectorAll('nav.outcomes > button')];
        const group = document.querySelector('nav.outcomes > details:not([open])');
        return [...links.map(link => link.textContent), group?.querySelector("summary").textContent, visibleExcerpt()];
        """, contentWorld: .page)
        guard accepted as? [String] == ["Review · <Lines>", "Saved · Proof · Earlier version", "Saved work (2)", "Awaiting review"] else {
            throw Problem.message("A saved result lost its link or changed the original reply.")
        }
        let citations = try await web.callAsyncJavaScript("""
        formalithRender([{text: "See [[R1]] then [[R2]], again [[R1]]. `[[R1]]`", links: [
            {text: "[[R1]]", label: "Example · p. 2"},
            {text: "[[R2]]", label: "Theorem", status: "Unavailable"}
        ]}], 18, null);
        return [...document.querySelectorAll('button.citation')].map(button =>
            [button.textContent, button.getAttribute('aria-label')]);
        """, contentWorld: .page)
        guard citations as? [[String]] == [["[1]", "Example · p. 2"], ["[2] · Unavailable", "Theorem · Unavailable"],
                                          ["[1]", "Example · p. 2"]] else {
            throw Problem.message("Citations need compact repeated links, full accessible destinations and visible warnings.")
        }
        let pageMarker = try await web.callAsyncJavaScript("""
        formalithRender([{text: "Check the bounds. [[R3:p11:s4]]", links: [
            {text:"[[R3:p11:s4]]", label:"Examples · p. 11", status:"Page only", marker:1}
        ]}], 18, null);
        const button = document.querySelector('button.citation');
        return [button.textContent, button.getAttribute('aria-label')];
        """, contentWorld: .page)
        guard pageMarker as? [String] == ["[1] · Page only", "Examples · p. 11 · Page only"] else {
            throw Problem.message("The reader must distinguish a verified page from an unsupported section.")
        }
        let numbering = try await web.callAsyncJavaScript("""
        formalithRender([
            {text: "[[R1]]", links: [{text:"[[R1]]", label:"Page 2", marker:12}]},
            {text: "[[R1]] and [[T2]]", links: [{text:"[[R1]]", label:"Page 3", marker:18},
                                                  {text:"[[T2]]", label:"Page 2", marker:12}]}
        ], 18, null);
        return [...document.querySelectorAll('button.marker')].map(button => button.textContent);
        """, contentWorld: .page)
        guard numbering as? [String] == ["[1]", "[2]", "[1]"] else {
            throw Problem.message("Number visible citations by destination across the whole note.")
        }
        let declaration = try await web.callAsyncJavaScript(#"""
        formalithRender([{text:"Use `exampleOne` next to `[[R1]]`.\n\n```\nexampleOne\n```",
            links:[{text:"exampleOne", label:"Lemma.lean · line 2"}, {text:"[[R1]]", label:"Source"}]}], 16, null);
        return [...document.querySelectorAll("code .citation")].map(button => button.textContent);
        """#, contentWorld: .page)
        guard declaration as? [String] == ["exampleOne"] else {
            throw Problem.message("An inline declaration must open its Lean file. Raw keys and code blocks stay literal.")
        }
        let quoted = try await web.callAsyncJavaScript("""
        const title = {text:"Proposition 3.6", label:"Claim"};
        const key = {text:"[[R1:p5]]", label:"Paper · p. 5", page:"5", coveredBy:[title.text], marker:19};
        const body = "Proposition 3.6, p. 5 [[R1:p5]]";
        formalithRender([{question: "Read Proposition 3.6", text: body, links: [title, key]},
            {text:body, links:[title, {...key, status:"Earlier version", marker:20}]},
            {text:body, links:[title, {...key, coveredBy:[]}]},
            {text:body.replace("p. 5", "p. 6"), links:[title, key]},
            {text:"**Proposition 3.6** on printed p. 5. [[R1:p5]]", links:[title, key]},
            {text:"Proposition 3.6, p. 5, §7 [[R1:p5]]", links:[title, key]}], 18, null);
        const rows = [...document.querySelectorAll('.entry > div')].map(row => row.textContent.trim());
        return [document.querySelector('.question .citation') === null, rows];
        """, contentWorld: .page)
        guard let check = quoted as? [Any], check.count == 2, check[0] as? Bool == true,
              let rows = check[1] as? [String], rows.count == 6, rows[0] == "Proposition 3.6",
              rows[1] == "Proposition 3.6, p. 5 [1] · Earlier version",
              rows[2] == "Proposition 3.6 [2]", rows[3] == "Proposition 3.6, p. 6 [2]",
              rows[4] == "Proposition 3.6.", rows[5] == "Proposition 3.6, p. 5, §7 [2]" else {
            throw Problem.message("Answer citations hid distinct destinations or repeated a linked page: \(String(describing: quoted))")
        }
        let typeset = try await web.callAsyncJavaScript(#"""
        formalithRender([
            {role:"Heading", text:"Coordinates in $\\R^2$"},
            {role:"Theorem", label:"Theorem", text:"Two columns span $\\R^2$."},
            {role:"Proof", label:"Proof", text:"Proof of the claim.\n\n\\[\n\\begin{aligned} a&=b \\\\ c&=d \\end{aligned}\n\\]"},
            {label:"Question", question:"Why $\\F_3$?", text:"**Definition.** A scalar in $\\F_3$."},
            {role:"Code", text:"$x$ <script>window.unexpected=true</script>"}
        ], 16, null, {reader:true, heading:"A basis for $\\R^2$"});
        await document.fonts.ready;
        return [document.querySelectorAll("h1 .katex,h2 .katex,.prompt .katex").length,
                document.querySelectorAll(".katex-error,pre .katex,script:not([src])").length,
                document.querySelectorAll(".katex-display .mtable").length,
                document.querySelectorAll(".statement.Theorem,.statement.Proof,.statement.Definition").length,
                document.querySelector(".statement.Proof")?.textContent];
        """#, contentWorld: .page)
        guard let values = typeset as? [Any], values.count == 5,
              Array(values.prefix(4)) as? [Int] == [3, 0, 1, 3], values[4] as? String == "Proof of the claim." else {
            throw Problem.message("A mathematical heading, question, statement or aligned proof was lost: \(String(describing: typeset))")
        }
        let mixed = try await web.callAsyncJavaScript(#"""
        formalithRender([{text:"$$\nx^2\n\\]\nThen $y=0$.\n\n$$\ny^2\n$$\n\n| Vector | Size | Test |\n|---|---|---|\n| $v$ | $|v|$ | positive |"}],
                        16, null, {reader:true});
        return [document.querySelectorAll(".katex-error").length,
                document.querySelectorAll(".katex-display").length,
                document.querySelectorAll("td").length,
                document.querySelectorAll("td:nth-child(2) .katex").length,
                Number(document.querySelector("td:last-child")?.textContent === "positive")];
        """#, contentWorld: .page)
        guard mixed as? [Int] == [0, 2, 3, 1, 1] else {
            throw Problem.message("A display delimiter or norm displaced the surrounding lesson.")
        }
        let prompt = try await web.callAsyncJavaScript(#"""
        formalithRender([{label:"Question 1",question:"Why start with $3^4-1$?",text:"Count the nonzero vectors."}],
                        16, null, {reader:true});
        await document.fonts.ready;
        const header = document.querySelector(".question:not([open]) .prompt");
        const formula = header.querySelector(".katex-html");
        const box = header.getBoundingClientRect(), ink = formula.getBoundingClientRect();
        return box.height >= 17 && ink.height > 0 && ink.top >= box.top - 2 && ink.bottom <= box.bottom + 2;
        """#, contentWorld: .page)
        guard prompt as? Bool == true else { throw Problem.message("The collapsed question clipped a typeset exponent.") }
        let navigation = try await web.callAsyncJavaScript(#"""
        const content = ["## 1. The map", "## 2. The fiber", "## 3. Count"].map(
            name => name + "\n\n" + "Partition into cosets. ".repeat(20)).join("\n\n");
        formalithRender([{question:"How?", text:content, directions:["First choice", "Second choice", "Third choice"],
            submittedExcerpt: "Study $H$."}], 16, null, {reader:true});
        await document.fonts.ready;
        const nav = document.querySelector(".lesson-outline");
        nav.open = true;
        const rows = nav.querySelectorAll("button");
        rows[2].click();
        return [rows.length, document.querySelectorAll(".directions button").length, scrollY > 0,
                document.querySelectorAll(".question .katex").length,
                passageText(document.querySelector(".entry").cloneNode(true)).includes("Third choice")];
        """#, contentWorld: .page)
        guard let result = navigation as? [Any], result.count == 5, result[0] as? Int == 3,
              result[1] as? Int == 3, result[2] as? Bool == true, result[3] as? Int == 1,
              result[4] as? Bool == false else {
            throw Problem.message("The answer outline, sent excerpt or three follow-ups failed to render or leaked into the quotation.")
        }
        let punctuation = try await web.callAsyncJavaScript(#"""
        const sentence = "The whole coset ($gN$), including $g$.";
        const body = mathBlock(sentence, "Paragraph");
        const formulas = body.querySelectorAll(".math-inline");
        return [formulas[0].firstChild.textContent, formulas[0].lastChild.textContent,
                formulas[1].lastChild.textContent, passageText(body.cloneNode(true))];
        """#, contentWorld: .page)
        guard punctuation as? [String] == ["(", "),", ".", "The whole coset ($gN$), including $g$."] else {
            throw Problem.message("Punctuation left its inline equation or changed a selected passage.")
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
        let labels = try await web.callAsyncJavaScript(#"""
        const examples = [
            {id: "ok", role: "Example", label: "Example", text: "**First case.** A map."},
            {id: "no", role: "Example", label: "Example", text: "**Second case.** A conflict."}
        ];
        formalithRender(examples, 16, null, {reader: true});
        return indexArticle([...document.querySelectorAll(".entry")], examples)
            .map(item => [item.id, item.caption, item.title]);
        """#, contentWorld: .page)
        guard labels as? [[String]] == [["ok", "Example", "First case."], ["no", "Example", "Second case."]] else {
            throw Problem.message("Readers must be able to distinguish the two examples in Contents.")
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
        let linked = try await web.callAsyncJavaScript(#"""
        formalithRender([
            {id: "before", label: "Question 1", question: "How many?", text: "$12/3=3$",
             discussions: [{label: "Later discussion · Reply 3", id: "after"}]},
            {id: "between", label: "Question 2", question: "Why?", text: "Another idea.\n\n".repeat(20)},
            {id: "after", label: "Question 3", question: "Check that.", text: "$12/3=4$",
             discussions: [{label: "Earlier calculation · Reply 1", id: "before"}]}
        ], 16, "before", {reader: true});
        await document.fonts.ready;
        document.querySelector("#before nav button").click();
        const jumped = currentPlace().id === "after" && scrollY > 0;
        document.querySelector("#after nav button").click();
        return jumped && currentPlace().id === "before" && scrollY === 0;
        """#, contentWorld: .page)
        guard linked as? Bool == true else {
            throw Problem.message("Related calculations must open the right reply and allow the reverse trip.")
        }
        return "Adjustable math, scrollable equations, bundled fonts and citations"
    }
    #endif

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "size")
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "outline")
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "passage")
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "citation")
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "notation")
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        weak var outline: ReadingOutline?
        var article: StudyArticle?
        var height: Binding<CGFloat>?
        var failed: Binding<Bool>?
        var notation: Binding<SymbolNote?>?
        var open: ((InlineLink) -> Void)?
        var select: ((MathSelection?) -> Void)?
        var followUp: ((UUID, String) -> Void)?
        var parts: [MathPart] = []
        var size: Double = 16
        var anchor: UUID?
        var ready = false
        private let logger = Logger(subsystem: "org.formalith.Mobile", category: "Math")

        #if DEBUG && targetEnvironment(simulator)
        private var reviewingSymbol = false

        private func reviewSymbol(in web: WKWebView) {
            let args = ProcessInfo.processInfo.arguments
            guard !reviewingSymbol, args.contains("--formalith-demo"), args.contains("--formalith-symbol") else { return }
            reviewingSymbol = true
            Task { @MainActor [weak web] in
                guard let web else { return }
                _ = try? await web.callAsyncJavaScript("""
                await document.fonts.ready;
                await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
                const symbol = document.querySelector('[data-notation="is an element of"]');
                if (symbol) symbol.click();
                """, contentWorld: .page)
            }
        }
        #endif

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
                } else if anchor == nil, let question = article.lastQuestion {
                    layout["place"] = ["id": question.uuidString, "fraction": 0]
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
                    #if DEBUG && targetEnvironment(simulator)
                    self?.reviewSymbol(in: web)
                    #endif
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
            if message.name == "notation", let data = message.body as? [String: Any],
               let symbol = data["symbol"] as? String, let name = data["name"] as? String,
               let x = data["x"] as? Double, let y = data["y"] as? Double,
               (0...1).contains(x), (0...1).contains(y) {
                notation?.wrappedValue = SymbolNote(symbol: symbol, name: name, point: UnitPoint(x: x, y: y))
                return
            }
            if message.name == "outline", let article {
                outline?.receive(message.body, article: article)
                return
            }
            if message.name == "citation" {
                guard let body = message.body as? [String: Any], let index = body["index"] as? Int,
                      parts.indices.contains(index) else { return }
                let part = parts[index]
                if let offset = body["direction"] as? Int, let choices = part.directions, choices.indices.contains(offset),
                   let raw = part.id, let id = UUID(uuidString: raw) {
                    followUp?(id, choices[offset])
                } else if let offset = body["outcome"] as? Int, part.outcomes.indices.contains(offset) {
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
