import Foundation

extension Desk {
    func addExample() {
        perform("Add worked example") { [self] library in
            let folder = Device.assets.appendingPathComponent("Examples")
            let example = try await Task.detached(priority: .userInitiated) {
                try Example.create(library: library, directory: folder)
            }.value
            adopt(try library.read())
            visit(.item(example.id))
            inspector = .details
        }
    }
}

enum Example {
    static func create(library: Library, directory: URL) throws -> Saved {
        let original = try Data(contentsOf: directory.appendingPathComponent("Cosets.pdf"))
        let tex = try String(contentsOf: directory.appendingPathComponent("Cosets.tex"), encoding: .utf8)
        let lean = try String(contentsOf: directory.appendingPathComponent("Representatives.lean"), encoding: .utf8)
        let goalID = UUID()
        let subject = try library.save(Record(title: "Group theory", content: .subject(Subject(code: "20-XX"))), author: "Example")
        let home = [subject.id]
        func store(_ title: String, _ content: Content, priority: Int = 3) throws -> Saved {
            try library.save(Record(title: title, content: content, goals: [goalID], subjects: home, tags: ["Worked example"],
                                    importance: [goalID.uuidString: priority]), author: "Example")
        }
        let units = [SourceUnit(title: "Changing representatives", first: 1, last: 1),
                     SourceUnit(title: "Normality and the converse", first: 2, last: 2)]
        let source = try store("Multiplying cosets", .source(Source(type: .notes, filename: "Cosets.pdf",
                original: library.vault.put(original), authors: "Formalith", provenance: "Built-in reading", pages: 2, units: units)), priority: 5)
        let opening = source.reference(page: 1, unit: units[0].id, quote: "Which representative did we pick?")
        let conclusion = source.reference(page: 2, unit: units[1].id, quote: "Normality is exactly what we need")
        let premise = Block(role: .observation, text: #"For the moment, assume $H\trianglelefteq G$."#, author: "Example")
        let concept = try store("Which group normalizes H?", .note(Note(type: .concept, originGoal: goalID, blocks: [
            Block(role: .definition, text: #"The normalizer is $N_G(H)=\{x\in G:xHx^{-1}=H\}$. The condition $H\trianglelefteq G$ says $N_G(H)=G$."#, author: "Example"),
            premise
        ], sources: [conclusion], draft: true)), priority: 5)
        let assumption = concept.reference(block: premise.id, quote: premise.text)
        let dependency = Premise(reference: assumption, reason: "Moving h past an arbitrary b requires conjugation by b to preserve H.")
        let proof = try store("Independence of representatives", .note(Note(type: .argument, originGoal: goalID, blocks: [
            Block(role: .heading, text: "What has to stay the same?", author: "Example"),
            Block(text: #"We want the output coset to be independent of both choices. Replace $a,b$ by $ah,bk$ with $h,k\in H$."#, citations: [opening], author: "Example"),
            Block(role: .equation, text: #"ahbk=ab\,(b^{-1}hb)\,k"#, author: "Example"),
            Block(role: .proof, text: #"For every $b\in G$ the conjugate $b^{-1}hb$ lies in $H$. Thus $(ahbk)H=(ab)H$."#, citations: [conclusion], premises: [dependency], author: "Example"),
            Block(role: .question, text: #"What do we know about conjugation by $t$?"#, author: "Example")
        ], sources: [opening, conclusion], draft: true)), priority: 5)
        var corrected = concept.record
        try corrected.edit(text: #"We have established $H\trianglelefteq K$ using $r$ and $s$. Normality in $G$ remains open."#,
                           block: premise.id, author: "Example")
        try library.save(corrected, base: concept.revision, author: "Example correction")
        let exercise = Exercise(prompt: #"In $S_3$, take $H=\{e,(12)\}$ and $b=(23)$. Show that $H\cdot bH$ depends on the chosen representative of $H$."#,
                                hints: [#"Use $e$ and $(12)$ as the two representatives."#, #"When is $hbH=bH$?"#],
                                solution: #"Equality would imply $b^{-1}(12)b=(13)\in H$, which fails."#, source: conclusion)
        _ = try store("A nonnormal subgroup", .exercise(exercise))
        let code = """
        G = SymmetricGroup(3)
        h, b = G("(1,2)"), G("(2,3)")
        H = G.subgroup([h])
        left = {b * x for x in H}
        other = {h * b * x for x in H}
        print("Conjugate:", b^(-1) * h * b)
        print("Equal cosets?", left == other)
        """
        let test = try store("Compare representatives in S₃", .project(Project(language: .sage, root: "compare.sage", files: ["compare.sage": .text(code)])))
        _ = try store("A Lean proof under normality", .project(Project(language: .lean, root: "Representatives.lean",
                files: ["Representatives.lean": .text(lean)], declaration: "independent_of_representatives")))
        _ = try store("Cosets · manuscript", .project(Project(language: .manuscript, root: "main.tex", files: ["main.tex": .text(tex)])))
        _ = try store("An obstruction in S₃", .relation(Relation(from: test.ref, to: proof.ref, kind: .illustrates,
                       reason: "The example tests the use of normality. A failed instance outside the hypotheses does not refute the theorem.")))
        let goal = Goal(objective: "When does coset multiplication descend to a well-defined operation?",
                        notation: #"$G=\langle r,s,t\rangle$, $K=\langle r,s\rangle$, $H=\langle r\rangle$ and $srs^{-1}=r^{-1}$."#,
                        questions: #"Is $tHt^{-1}=H$? Which conclusion survives without this check?"#,
                        path: [
                            Milestone(title: "Track the two choices of representatives", reason: "Locate the conjugate in the product.", source: opening, author: "Example"),
                            Milestone(title: "Prove both directions", reason: "Use the same criterion to establish necessity.", source: conclusion, author: "Example"),
                            Milestone(title: "Audit the changed assumption", reason: "The draft still uses normality in G.", source: proof.ref, stage: .revisit, author: "Example")
                        ], primarySource: source.id)
        return try library.save(Record(id: goalID, title: "When can we multiply cosets?", content: .goal(goal), subjects: home), author: "Example")
    }
}
