import Foundation
import PDFKit
import PencilKit
import UIKit

extension MobileDisk {
    #if DEBUG
    static var sampleUsage: [UsageEntry] {
        [15, 9, 20, 10, 2, 11, 7].enumerated().map { offset, value in
            let model = offset.isMultiple(of: 3) ? "gpt-6-luna" : "gpt-6.2-sol"
            let tokens = Int64(value) * 1000
            let day = Calendar.current.date(byAdding: .day, value: -offset, to: Date()) ?? Date()
            let sample = TokenUsage(model: model, input: tokens, cached: tokens / 2, writes: 0, output: tokens / 4)
            return UsageEntry(id: UUID(), date: day, purpose: .answer, route: .subscription,
                              model: model, samples: [sample], status: "finished")
        }
    }
    #endif

    func makeDemo() async throws -> WorkspaceSession {
        let pdf = try DemoPaper.data()
        let opened = try create("Algebra notebook")
        let store = try Library(libraryURL(for: opened.folder.id))
        let sourceAsset = try store.vault.put(pdf)
        let algebra = try store.save(Record(title: "Algebra", content: .subject(Subject())))
        let groups = try store.save(Record(title: "Group actions", content: .subject(Subject(parent: algebra.id))))
        let units = [SourceUnit(title: "Motions of a square", first: 1, last: 1),
                     SourceUnit(title: "Orbits and stabilizers", first: 2, last: 2)]
        let paper = try store.save(Record(title: "Orbits, stabilizers and the symmetries of a square", content: .source(Source(
            type: .notes, filename: "Orbits, stabilizers and the symmetries of a square.pdf", original: sourceAsset, authors: "Formalith",
            abstract: "Two short pages on group actions, orbits, and stabilizers.", provenance: "Built-in sample", pages: 2, units: units
        )), subjects: [groups.id]))
        let reference = paper.reference(page: 2, unit: units[1].id, quote: "An orbit has one point for each left coset of the stabilizer.")
        var reading = reference
        var kind = Goal.Kind.study
        var assignments: [CourseReading]?
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--formalith-course-assigned") {
            let supplement = try store.save(Record(title: "More on cosets", content: .source(Source(
                filename: "Example.md", original: try store.vault.put("A coset is a translate of a subgroup.".utf8Data)))))
            kind = .course
            reading = paper.reference(page: 1)
            assignments = [CourseReading(title: "Group actions", start: reading, through: 2, stopBefore: "Exercises"),
                           CourseReading(title: "More on cosets", start: supplement.ref, through: nil)]
        }
        if arguments.contains("--formalith-course") || arguments.contains("--formalith-course-pages") ||
            arguments.contains("--formalith-course-start") || arguments.contains("--formalith-course-next") {
            kind = .course
            if !arguments.contains("--formalith-course") { reading = paper.reference(page: 1) }
        }
        #endif
        let goal = try store.save(Record(title: "Understand orbit–stabilizer", content: .goal(Goal(
            kind: kind, objective: "Explain why the orbit of $x$ has one point for each coset of its stabilizer.",
            notation: "$G_x$ denotes the subgroup of elements fixing $x$.",
            questions: "How does the counting argument change when the group is infinite?",
            progress: "Identified the fibers of the orbit map.",
            path: [
                Milestone(title: "Define an action and identify an orbit", stage: .done),
                Milestone(title: "Construct the coset map", reason: "The fibers identify precisely which group elements move x to the same point.", source: reading, assignments: assignments, stage: .reading),
                Milestone(title: "Read Burnside’s lemma after the counting proof")
            ], primarySource: paper.id
        )), subjects: [groups.id]))
        try store.save(Record(title: "Find the stabilizer of a vertex", content: .exercise(Exercise(
            prompt: "Which symmetries of a square fix the upper left vertex?", source: reference)), goals: [goal.id]))
        try store.save(Record(title: "Counting a symmetry orbit", content: .note(Note(type: .argument, originGoal: goal.id, blocks: [
            Block(role: .heading, text: "The orbit map"),
            Block(role: .definition, text: #"Let $G$ act on a set $X$. The **stabilizer** of $x$ is $G_x=\{g\in G:g\cdot x=x\}$."#),
            Block(role: .equation, text: #"G/G_x \longrightarrow G\cdot x,\qquad gG_x\longmapsto g\cdot x"#),
            Block(role: .proof, text: #"The equality $g\cdot x=h\cdot x$ holds exactly when $h^{-1}g\in G_x$. Hence this map is well-defined and injective. Surjectivity follows from the definition of the orbit."#),
            Block(role: .example, text: #"The rotation group $C_4$ acts on the vertices of a square. The orbit of one vertex has size $4$, and the stabilizer has size $1$."#),
            Block(role: .question, text: "What changes if we include reflections?")
        ], sources: [reference])), goals: [goal.id], tags: ["group theory"]))
        var project = Project.starter(.script)
        project.files[project.root] = .text("""
        rotations = range(4)
        orbit = {(g + 0) % 4 for g in rotations}
        stabilizer = {g for g in rotations if (g + 0) % 4 == 0}
        print(f"Orbit: {sorted(orbit)}")
        print(f"Stabilizer: {sorted(stabilizer)}")
        """)
        let experiment = try store.save(Record(title: "Rotate the square", content: .project(project), goals: [goal.id]))
        try store.save(Record(title: "Rotation orbit example", content: .result(ResultRecord(
            input: experiment.reference(file: project.root), source: "Built-in sample", action: "Python example",
            state: .completed, output: "Orbit: [0, 1, 2, 3]\nStabilizer: [0]", environment: "Example transcript"
        )), goals: [goal.id]))
        let lemma = paper.reference(page: 1, unit: units[0].id, quote: "Lemma 2.1.")
        let next = ReplySuggestions(directions: [
            "Which two symmetries fix the top left vertex?",
            "Show where a right coset gives the wrong destination.",
            "Let me count the possible positions of an edge midpoint."
        ], draft: "Can we see the two moves on the square?", title: "Left cosets")
        try store.save(Record(title: "Why the coset matters", content: .conversation(Dialogue(turns: [
            Turn(mode: .teach, question: "Why do we use left cosets here?",
                 answer: #"""
                 Mark one corner of a square. Two different motions can carry the mark to **the same place**. Which motions have that effect?

                 ## 1. Undo the last move

                 Fix a motion $g$. We want every $k$ with $kx=gx$. Apply $g^{-1}$ to both sides.

                 $$kx=gx \iff g^{-1}kx=x.$$

                 So $g^{-1}k$ belongs to the stabilizer $H=G_x$, the group of motions fixing $x$.

                 ## 2. Read the product in order

                 Write $h=g^{-1}k$. Then $k=gh$, and

                 $$(gh)x=g(hx)=gx.$$

                 The rightmost motion $h$ acts first. It leaves the mark alone, so $g$ has the same starting point every time.

                 **Lemma 2.1** identifies the full set of matches as $gH$. We call it a left coset because $g$ sits on the left.

                 **What if we reverse the order?** In $hg$, the motion $h$ would need to fix the new corner $gx$. We only know it fixes $x$.
                 """#,
                 passage: reference, status: .finished, provider: "Built-in sample",
                 inlineLinks: [InlineLink(text: "Lemma 2.1", label: "Lemma 2.1", targets: [lemma])], suggestions: next)
        ])), goals: [goal.id]))
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--formalith-audit") {
            try store.save(Record(title: "Counting 3^4-1 nonzero vectors", content: .conversation(Dialogue(turns: [
                Turn(mode: .teach, question: "Why start with 3^4-1?",
                     answer: #"Each of four coordinates has three choices. Omit the one zero vector to get $3^4-1 = 80$."#,
                     status: .finished, provider: "Built-in sample")
            ])), goals: [goal.id]))
            for kind in [Kind.lean, .sage, .notebook, .manuscript] {
                try store.save(Record.make(kind: kind, title: "Counting orbits", goal: goal.id))
            }
            try store.save(Record(title: "Count the fibers", content: .annotation(Annotation(passage: reference,
                idea: "Fibers of the orbit map", question: "Which elements fix this point?")), goals: [goal.id]))
            try store.save(Record(title: "The orbit map", content: .relation(Relation(from: goal.ref, to: reference,
                kind: .cites, reason: "The proof uses the orbit map.")), goals: [goal.id]))
            try store.save(Record(title: "An example to check", content: .proposal(Proposal(target: goal.ref,
                title: "An example to check", change: "Try the symmetries of a triangle.", explanation: "Compare stabilizers.")), goals: [goal.id]))
        }
        if arguments.contains("--formalith-course-next") || assignments != nil, let step = goal.record.content.goal?.path[1] {
            var chat = try CourseDiscussion(goal: goal.id, step: step.id, in: store.read()).record
            let first = try store.pageImages(paper.reference(page: 1)).first
            chat.content.conversation?.turns = [
                Turn(mode: .teach, question: "Explain the motions.", answer: "A reflection reverses orientation.",
                     passage: first, status: .finished, provider: "Built-in sample", chatID: chat.id)
            ]
            try store.save(chat)
        }
        if arguments.contains("--formalith-course-pages"), let step = goal.record.content.goal?.path[1] {
            var draft = try CourseDiscussion(goal: goal.id, step: step.id, in: store.read()).record
            let pages = try store.pageImages(paper.reference(page: 1), through: 2)
            let attachment = ChatReading(passage: pages.first, companions: pages.rest)
            draft.content.conversation?.turns = [
                attachment.draft("Compare the two pages.", mode: .teach, chat: draft.id, sketch: nil, previous: nil)
            ]
            try store.save(draft)
        }
        #endif
        return try refresh()
    }
}

private enum DemoPaper {
    static func data() throws -> Data {
        guard let url = Bundle.main.url(forResource: "Orbit", withExtension: "pdf") else {
            throw Problem.message("The sample paper is missing from the app.")
        }
        return try Data(contentsOf: url)
    }
}

#if DEBUG
extension MobileDisk {
    static func verifyTransfer(_ id: UUID) async {
        let folder = URL.cachesDirectory.appendingPathComponent("Formalith-transfer-" + id.uuidString)
        let external = folder.appendingPathComponent("Shared")
        let local = MobileDisk(directory: folder.appendingPathComponent("Local"))
        let receipt: [String: String]
        do {
            let session = try await local.transfer(.open, url: external)
            guard session.folder.id == id, let item = session.state.records(.note).first,
                  let sketch = item.record.content.note?.sketch,
                  let origin = item.record.content.note?.sources.first,
                  try await local.exact(origin).kind == .exercise,
                  try await readableInk(local.preview(sketch, dark: false), dark: false),
                  try await readableInk(local.preview(sketch, dark: true), dark: true) else {
                throw Problem.message("The imported page, its origin or its ink was lost.")
            }
            _ = try await local.transfer(.link, url: external)
            var draft = try await local.drawing(for: item)
            let count = draft.drawing.strokes.count
            draft.drawing.append(inkSample(y: CGFloat(180 + count * 210)))
            let (_, saved) = try await local.saveDrawing(draft)
            let result = try await local.sync(id)
            guard result.state.pending.isEmpty, result.state.conflicts.isEmpty,
                  try await local.drawing(for: local.exact(item.ref)).drawing.strokes.count == count else {
                throw Problem.message("The linked copy lost the original version or contains unresolved changes.")
            }
            receipt = ["base": item.revision, "revision": saved.revision]
        } catch {
            receipt = ["error": error.localizedDescription]
        }
        try? Codec.encode(receipt).write(to: folder.appendingPathComponent("receipt.json"), options: .atomic)
    }

    func verifyJourney() async throws -> [String: String] {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Formalith-verification-" + UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let local = MobileDisk(directory: root.appendingPathComponent("Local"))
        let remote = MobileDisk(directory: root.appendingPathComponent("Remote"))
        let exchange = root.appendingPathComponent("Exchange")
        let clean = root.appendingPathComponent("Clean")
        try fm.createDirectory(at: exchange, withIntermediateDirectories: true)
        try fm.createDirectory(at: clean, withIntermediateDirectories: true)

        let workspace = try await local.create("Verification")
        var calculator = CalculationDraft()
        calculator.input.text = "Integrate x² from 0 to 1"
        guard let formula = calculator.formula, formula == "integrate(x^2, (x, 0, 1))" else {
            throw Problem.message("Editing a calculation lost its local reading.")
        }
        calculator.input.text = "Differentiate x*y"
        guard calculator.formula == nil, calculator.reading?.variables == ["x", "y"] else {
            throw Problem.message("An ambiguous derivative reused a stale expression.")
        }
        let result = ComputedValue(expression: formula, value: "1/3", latex: #"\frac{1}{3}"#,
                                   environment: "Fixture", started: Date(), finished: Date())
        let (_, receipt) = try await local.saveCalculation(result, in: workspace.folder.id)
        let data = try DemoPaper.data()
        let pdf = root.appendingPathComponent("Chapter 1 notes.pdf")
        try data.write(to: pdf)
        let imported = try await local.transfer(.source, url: pdf)
        guard let paper = imported.state.records(.source).first, case .source(let source) = paper.record.content,
              let original = source.original, source.pages == 2 else { throw Problem.message("Imported PDF was not admitted.") }
        guard source.type == .lecture, source.units.first?.first == 1, source.units.last?.last == 2,
              source.catalogEvidence?.contains(where: { $0.fields.contains("units") }) == true else {
            throw Problem.message("Files lost the lecture type or reading units.")
        }
        let admittedBytes = try await local.data(original)
        guard admittedBytes == data else { throw Problem.message("Offline PDF bytes changed.") }

        let textFile = root.appendingPathComponent("Statement.md")
        let statement = #"Lemma 1. For every $x$, $x+0=x$."#
        try statement.utf8Data.write(to: textFile)
        let readings = try await local.transfer(.source, url: textFile)
        guard let reading = readings.state.records(.source).first(where: { $0.id != paper.id && $0.record.content.source?.filename == textFile.lastPathComponent }),
              reading.contains(reading.reference(page: 1)), !reading.contains(reading.reference(page: 2)) else {
            throw Problem.message("The imported text lost its reading location.")
        }
        let textLink = reading.reference(page: 1, quote: "Lemma 1")
        let captured = try await Self.captureRegion(data, paper: paper)
        let passage = captured.passage
        let annotation = try await local.annotate(passage, title: "Cosets", idea: "Inspect the fibers", question: "",
                                                  snapshot: captured.snapshot)
        let exact = try await local.exact(passage)
        guard let stored = annotation.state.records(.annotation).first,
              case .annotation(let mark) = stored.record.content, let image = mark.passage.region?.snapshot,
              exact.id == paper.id else {
            throw Problem.message("Passage annotation or its exact reference was not saved.")
        }
        let snapshot = try await local.data(image)
        guard snapshot == captured.snapshot else { throw Problem.message("The saved region image changed.") }

        let note = Record(title: "Proof", content: .note(Note(blocks: [
            Block(role: .equation, text: #"G/G_x \to G\cdot x"#), Block(role: .proof, text: "Initial step")
        ])))
        let initial = try await local.save(note, base: nil)
        guard let base = initial.state.current[note.id] else { throw Problem.message("Saved note is unavailable.") }

        let map = MapGraph(state: initial.state, root: base.id)
        let steps = map.displayed(.inside)
        let focus = MapGraph(state: initial.state, root: paper.id)
        guard steps.count == 2, steps.last?.ref.block == secondBlock(note),
              focus.nodes.contains(where: { $0.item.id == stored.id && $0.connections.contains { $0.end == mark.passage } }) else {
            throw Problem.message("The map lost the proof step or the annotated passage.")
        }

        try await Self.checkPractice(in: local)
        try await Self.checkSourceInput()
        var project = try Record.make(kind: .manuscript, title: "Draft")
        if case .project(var value) = project.content {
            value.remarks.append(Project.Remark(file: value.root, line: 1, text: "private review comment"))
            project.content = .project(value)
        }
        let writing = try await local.save(project, base: nil)
        guard let manuscript = writing.state.current[project.id] else { throw Problem.message("Saved project is unavailable.") }
        let exported = try await local.exportProject(manuscript, to: clean)
        let cleanSource = try String(contentsOf: exported.appendingPathComponent("main.tex"), encoding: .utf8)
        guard cleanSource.contains("\\documentclass"), !cleanSource.contains("private review comment") else {
            throw Problem.message("Clean export contains review remarks or lacks project files.")
        }

        var page = SketchDraft(workspace: workspace.folder.id, title: "My orbit", grid: true, goal: nil, origin: paper.reference(page: 2))
        page.drawing = Self.inkSample(y: 190)
        let (_, sketch) = try await local.saveDrawing(page)
        let context = "One point for each coset of the stabilizer."
        guard let preview = sketch.record.content.note?.sketch?.preview else { throw Problem.message("Missing drawing.") }
        let request = NearbyQuestion(workspace: workspace.folder.id, record: paper.id, revision: paper.revision,
                                     passage: context, question: "Which side?", sketchPNG: try await local.data(preview))
        let response = NearbyReply(answer: "Use a left coset.", model: "fixture", effort: nil, receivedSketch: true)
        let chat = UUID()
        let turn = try request.exchange(response, in: chat, origin: passage, sketch: sketch.ref)
        let record = Record(id: chat, title: "A question about cosets", content: .conversation(Dialogue(turns: [turn])))
        _ = try await local.save(record, base: nil)
        _ = try await local.transfer(.send, url: exchange)
        let clone = exchange.appendingPathComponent("Formalith-" + workspace.folder.id.uuidString)
        let object = clone.appendingPathComponent("objects/\(original.prefix(2))/\(original)")
        try Data("partial transfer".utf8).write(to: object, options: .atomic)
        let interrupted = try await local.transfer(.send, url: exchange)
        guard !interrupted.state.pending.isEmpty else {
            throw Problem.message("An incomplete destination was reported as up to date.")
        }
        try data.write(to: object, options: .atomic)
        let recovered = try await local.transfer(.send, url: exchange)
        guard recovered.state.pending.isEmpty else { throw Problem.message("The restored copy still reported a missing file.") }
        _ = try await remote.transfer(.open, url: clone)
        guard let answer = try await remote.refresh().state.current[chat]?.record.content.conversation?.turns.first,
              answer.submittedExcerpt == context, answer.passage == passage, answer.sketch == sketch.ref,
              answer.nextQuestions?.directions.count == 3 else {
            throw Problem.message("A mobile exchange lost its edited text, original passage, sketch or next questions.")
        }
        let openedSketch = try await remote.exact(sketch.ref)
        guard let persisted = openedSketch.record.content.note?.sketch,
              try await Self.readableInk(remote.preview(persisted, dark: false), dark: false),
              try await Self.readableInk(remote.preview(persisted, dark: true), dark: true) else {
            throw Problem.message("The automatic pen lost contrast when the synced note reopened.")
        }
        var editedPage = try await remote.drawing(for: openedSketch)
        editedPage.drawing.append(Self.inkSample(y: 390))
        let (_, revisedSketch) = try await remote.saveDrawing(editedPage)
        var staleBlocked = false
        do { _ = try await remote.saveDrawing(editedPage) }
        catch { staleBlocked = true }

        var localEdit = note
        try localEdit.edit(text: "Revised proof", block: secondBlock(note))
        _ = try await local.save(localEdit, base: base.revision)
        var remoteEdit = note
        remoteEdit.tags = ["orbit"]
        _ = try await remote.save(remoteEdit, base: base.revision)
        _ = try await remote.transfer(.send, url: exchange)
        let combined = try await local.transfer(.receive, url: clone)
        let originalSketch = try await local.drawing(for: local.exact(sketch.ref))
        let returnedSketch = try await local.drawing(for: local.exact(revisedSketch.ref))
        guard staleBlocked, originalSketch.drawing.strokes.count == 1, returnedSketch.drawing.strokes.count == 2,
              combined.state.current[sketch.id]?.revision == revisedSketch.revision,
              let digest = revisedSketch.record.content.note?.sketch?.preview,
              try await Sketch.isPreview(local.data(digest)) else {
            throw Problem.message("A sketch lost strokes, its opening revision, or its preview after sync.")
        }
        guard let merged = combined.state.current[note.id], merged.record.tags == ["orbit"],
              merged.record.text.contains("Revised proof"), combined.state.conflicts.isEmpty else {
            throw Problem.message("Workspace round trip lost a disjoint change.")
        }

        _ = try await local.transfer(.send, url: exchange)
        _ = try await remote.transfer(.receive, url: clone)
        var firstEdit = merged.record
        var secondEdit = merged.record
        firstEdit.title = "First title"
        secondEdit.title = "Second title"
        _ = try await local.save(firstEdit, base: merged.revision)
        _ = try await remote.save(secondEdit, base: merged.revision)
        _ = try await remote.transfer(.send, url: exchange)
        let collision = try await local.transfer(.receive, url: clone)
        guard let choices = collision.state.conflicts[note.id], choices.count == 2 else {
            throw Problem.message("Overlapping title edits failed to surface a conflict.")
        }
        let resolved = try await local.save(choices[0].record, base: nil, resolving: choices.map(\.revision))
        let history = try await local.history(note.id)
        guard resolved.state.conflicts.isEmpty, history.contains(where: { $0.title == "First title" }),
              history.contains(where: { $0.title == "Second title" }) else {
            throw Problem.message("Resolving the conflict erased an original revision.")
        }

        let syncSource = try await local.transfer(.link, url: clone)
        guard syncSource.linked else { throw Problem.message("No connection saved for the selected copy.") }
        let reopened = MobileDisk(directory: root.appendingPathComponent("Local"))
        let opened = try await reopened.open(workspace.folder.id)
        let synchronized = try await reopened.sync(workspace.folder.id)
        guard opened.linked, synchronized.state.current[note.id]?.revision == resolved.state.current[note.id]?.revision,
              synchronized.state.pending.isEmpty, synchronized.state.conflicts.isEmpty else {
            throw Problem.message("Reopening a linked folder did not preserve resolved work.")
        }
        _ = try await remote.transfer(.receive, url: clone)
        let textReading = try await remote.exact(textLink)
        guard textReading.contains(textLink), let textID = textReading.record.content.source?.original,
              try await remote.data(textID) == statement.utf8Data else {
            throw Problem.message("The linked text reading changed in transfer.")
        }
        let syncedResult = try await remote.exact(receipt.ref)
        guard case .result(let computation) = syncedResult.record.content, computation.source == formula,
              let typeset = computation.files["value.tex"], try await remote.data(typeset) == result.latex.utf8Data else {
            throw Problem.message("A saved calculation lost its exact expression or formatted output.")
        }
        let syncedSketch = try await remote.exact(revisedSketch.ref)
        guard try await remote.refresh().state.conflicts.isEmpty, syncedSketch.record.content.note?.sketch?.preview == digest else {
            throw Problem.message("The other device did not see the resolved revision and sketch.")
        }
        let wrong = try await MobileDisk(directory: root.appendingPathComponent("Other")).create("Unrelated")
        let other = root.appendingPathComponent("Other").appendingPathComponent(wrong.folder.id.uuidString)
        var refused = false
        do { _ = try await reopened.transfer(.link, url: other) } catch { refused = true }
        guard refused, try await reopened.sync(workspace.folder.id).linked,
              try await !reopened.disconnect(workspace.folder.id).linked else {
            throw Problem.message("A different workspace replaced the sync link, or disconnect failed.")
        }
        return [
            "calculator": "Local interpretation, variable choice, expression and typeset result synced",
            "comparison": "Exact citation beside original or push and return",
            "mobileTurn": "Edited text, original passage, sketch and three directions reopened",
            "folderSync": "Reopened and merged, unrelated folder refused, disconnected",
            "ink": "One stroke reopened, two synced, stale edit blocked",
            "contrast": "Black on white export, white on dark preview",
            "sourceType": source.type.rawValue, "asset": original, "assetBytes": String(admittedBytes.count), "sourcePages": String(source.pages),
            "textSource": "Imported Markdown still resolves to its original text after sync",
            "nativePDFPage": String(passage.page ?? 0),
            "annotationQuote": passage.quote, "disjointNote": merged.record.text, "disjointTag": merged.record.tags.first ?? "",
            "annotationImageBytes": String(snapshot.count),
            "resolvedTitle": resolved.state.current[note.id]?.record.title ?? "", "historyCount": String(history.count),
            "completion": "Seven local insertions, stale selection refused, notebook cell edited",
            "cleanEntry": cleanSource.components(separatedBy: .newlines)[0],
            "practiceLink": "Current exercise and earlier version after a hint",
            "negativeControl": "Overlapping title edits surfaced two heads"
        ]
    }

    @MainActor private static func checkSourceInput() throws {
        let editor = SourceInput()
        editor.installKeys()
        for (language, source, expected) in [
            ("py", "import numpy as ", "np"), ("sage", "G = SymmetricGro", "up"), ("lean", "theo", "rem"),
            ("tex", "\\begin{theor", "em}"), ("bib", "  autho", "r"), ("md", "$\\sqr", "t"),
            (Block.Role.code.editorLanguage, "sp.sym", "bols")
        ] {
            editor.language = language
            editor.text = source
            editor.selectedRange = NSRange(location: source.utf16.count, length: 0)
            editor.refresh()
            guard editor.suffix == expected, editor.accept(), editor.text == source + expected else {
                throw Problem.message("Keyboard completion failed for \(language).")
            }
        }
        editor.text = "$\\sqr"
        editor.selectedRange = NSRange(location: 5, length: 0)
        editor.refresh()
        editor.selectedRange = NSRange(location: 3, length: 1)
        guard !editor.accept(), editor.text == "$\\sqr" else { throw Problem.message("The keyboard inserted a stale completion.") }
        let project = try ProjectTemplate.sequence.make(.notebook, title: "Sums")
        var notebook = try NotebookDocument(project.files[project.root]?.text ?? "")
        guard notebook.language(at: 1) == "py", notebook.language(at: 0) == "md" else {
            throw Problem.message("The notebook chose the wrong cell language.")
        }
        notebook.update(1, source: "print(1)", type: .code)
        let opened = try NotebookDocument(String(decoding: notebook.data(), as: UTF8.self))
        guard NotebookDocument.lines(opened.cells[1]["source"]) == "print(1)" else {
            throw Problem.message("A notebook cell edit was lost.")
        }
    }

    private static func readableInk(_ image: CGImage, dark: Bool) -> Bool {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let canvas = CGContext(data: nil, width: image.width, height: image.height,
                                     bitsPerComponent: 8, bytesPerRow: image.width,
                                     space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let bytes = canvas.data else { return false }
        canvas.setFillColor(gray: dark ? 0 : 1, alpha: 1)
        canvas.fill(bounds)
        canvas.draw(image, in: bounds)
        let pixels = UnsafeRawBufferPointer(start: bytes, count: image.width * image.height)
        return dark ? pixels[0] < 20 && pixels.contains { $0 > 230 } : pixels[0] > 230 && pixels.contains { $0 < 20 }
    }

    static var paletteSample: PKDrawing {
        var drawing = PKDrawing()
        for (index, tint) in InkTools.Tint.allCases.enumerated() {
            drawing.append(inkSample(y: CGFloat(110 + 150 * index), color: UIColor(tint.color)))
        }
        return drawing
    }

    static func inkSample(y: CGFloat, color: UIColor = .black) -> PKDrawing {
        let points = (0..<120).map { index -> PKStrokePoint in
            let x = CGFloat(index) * 5 + 140
            let point = CGPoint(x: x, y: y + sin(Double(index) / 12) * 68)
            return PKStrokePoint(location: point, timeOffset: Double(index) / 90, size: CGSize(width: 4, height: 4),
                                 opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        let stroke = PKStroke(ink: PKInk(.pen, color: color), path: PKStrokePath(controlPoints: points, creationDate: Date()))
        return PKDrawing(strokes: [stroke])
    }

    @MainActor
    private static func checkPractice(in disk: MobileDisk) async throws {
        let path = ReadingPath()
        var exercise = Exercise(prompt: "Count the lines", hints: ["Count nonzero vectors first."])
        var record = Record(title: "Lines", content: .exercise(exercise))
        let start = try await disk.save(record, base: nil)
        guard let saved = start.state.current[record.id], let hint = exercise.nextHint else {
            throw Problem.message("Missing exercise or first hint.")
        }
        let link = InlineLink(text: "Lines", label: "Exercise", targets: [saved.ref])
        path.follow(link, in: start.state)
        exercise.working.showHint(hint)
        record.content = .exercise(exercise)
        let updated = try await disk.save(record, base: saved.revision)
        path.follow(link, in: updated.state)
        guard path.pages == [.record(saved.id), .record(saved.id, saved.ref)],
              updated.state.current[saved.id]?.record.content.exercise?.working.hints == [hint] else {
            throw Problem.message("Opening a previous exercise lost the distinction between work and history.")
        }
        let page = Reference(record: UUID(), revision: "one", page: 2)
        let previous = path.pages
        path.setComparisonWidth(true)
        path.follow(InlineLink(text: "See p. 2", label: "Page", targets: [page]), in: start.state)
        guard path.pages == previous, path.comparison == page else {
            throw Problem.message("The comparison displaced the original reading.")
        }
        path.setComparisonWidth(false)
        guard path.comparison == nil, path.pages.popLast() == .record(page.record, page), path.pages == previous else {
            throw Problem.message("A narrow reading did not preserve the version and return path.")
        }
        var other = page
        other.revision = "two"
        path.pages = [.record(page.record)]
        path.practice(saved.id, from: page)
        var section = page
        section.unit = UUID()
        var quote = section
        quote.quote = "Go to this exact line."
        guard path.canReturn(from: saved.id, to: page), path.canReturn(from: saved.id, to: section),
              !path.canReturn(from: saved.id, to: quote), !path.canReturn(from: saved.id, to: other) else {
            throw Problem.message("Return to the same page for a linked section, but preserve exact quotes and editions.")
        }
        path.pages = [.record(saved.id), .record(page.record, page)]
        path.practice(saved.id, from: page)
        guard path.pages == [.record(saved.id)] else {
            throw Problem.message("An exercise and its reading opened duplicate copies of each other.")
        }
    }

    @MainActor
    private static func captureRegion(_ data: Data, paper: Saved) throws -> PassageDraft {
        let quote = "An orbit has one point for each left coset of the stabilizer."
        guard let document = PDFDocument(data: data),
              let selected = document.findString(quote).first, let page = selected.pages.first else {
            throw Problem.message("PDFKit could not find the sample passage.")
        }
        try checkPhoneHistory(document)
        let control = ReaderControl()
        let view = ReadingPDFView(frame: CGRect(x: 0, y: 0, width: 612, height: 792))
        view.document = document
        view.displayMode = .singlePage
        view.layoutIfNeeded()
        control.view = view
        control.jump(2)
        view.layoutIfNeeded()
        guard view.currentPage === page, control.page == 2 else {
            throw Problem.message("A link did not open the saved PDF page.")
        }
        view.setCurrentSelection(selected, animate: false)
        guard control.passage(from: paper)?.passage.quote == quote else {
            throw Problem.message("The PDFKit text selection did not retain the exact quote.")
        }
        let rect = view.convert(selected.bounds(for: page).insetBy(dx: -3, dy: -3), from: page)
        guard let captured = control.region(from: paper, location: rect),
              captured.passage.quote.trimmed == quote, captured.passage.page == 2,
              captured.snapshot.flatMap(UIImage.init(data:)) != nil else {
            throw Problem.message("The PDFKit region did not retain the exact page, quote and image.")
        }
        page.rotation = 90
        view.layoutDocumentView()
        let turned = view.convert(selected.bounds(for: page).insetBy(dx: -3, dy: -3), from: page)
        guard let rotated = control.region(from: paper, location: turned),
              rotated.passage.quote.trimmed == quote,
              let image = rotated.snapshot.flatMap(UIImage.init(data:)), image.size.height > image.size.width else {
            throw Problem.message("The selected line on a rotated page lost its image or orientation.")
        }
        return captured
    }

    @MainActor
    private static func checkPhoneHistory(_ document: PDFDocument) throws {
        let view = ReadingPDFView(frame: CGRect(x: 0, y: 0, width: 440, height: 760))
        view.displayMode = .singlePageContinuous
        view.autoScales = true
        view.document = document
        view.layoutIfNeeded()
        let control = ReaderControl()
        control.view = view
        guard let first = document.page(at: 0), view.currentDestination?.page === first,
              let second = document.page(at: 1),
              let position = control.headingOffset(on: second, heading: "Orbits and stabilizers") else {
            throw Problem.message("The phone lost the first page or the target heading.")
        }
        view.reader = control
        let originalSection = UUID()
        let nextSection = UUID()
        control.unit = originalSection
        control.jump(2, to: position, unit: nextSection)
        view.layoutIfNeeded()
        guard view.readingPage == 2, control.canGoBack else { throw Problem.message("The PDF jump lost its return destination.") }
        guard control.fitWidth(ofText: true) else { throw Problem.message("Text zoom did not find the page.") }
        control.back()
        view.layoutIfNeeded()
        guard view.readingPage == 1, control.unit == originalSection,
              !control.canGoBack, control.canGoForward else {
            throw Problem.message("PDF history returned to the wrong page on a tall phone.")
        }
        control.forward()
        view.layoutIfNeeded()
        guard view.readingPage == 2, control.unit == nextSection else {
            throw Problem.message("Forward did not restore the last page on a tall phone.")
        }
        view.go(to: PDFDestination(page: first, at: first.pageRect(fromTopLeft: .zero).origin))
        view.layoutIfNeeded()
        guard control.unit == nil, view.readingPage == 1 else {
            throw Problem.message("A native link kept the previous section.")
        }
        control.back()
        view.layoutIfNeeded()
        guard view.readingPage == 2, control.unit == nextSection else {
            throw Problem.message("Back from a native link lost the section.")
        }
    }

    private func secondBlock(_ note: Record) -> UUID? {
        guard case .note(let value) = note.content else { return nil }
        return value.blocks.dropFirst().first?.id
    }
}
#endif
