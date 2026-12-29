import Foundation
import CryptoKit

extension UUID {
    func derived(_ name: String) -> UUID {
        let bytes = SHA256.hash(data: Data("\(name)/\(self)".utf8))
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }
}

enum NoteOutline: String, CaseIterable {
    case blank, reading, concept, lemma, paper, counterexample, experiment, journal, reuse

    var title: String {
        switch self {
        case .blank: "Blank"
        case .reading: "Guided reading"
        case .concept: "Concept and examples"
        case .lemma: "Lemma and proof"
        case .paper: "Paper analysis"
        case .counterexample: "Counterexample"
        case .experiment: "Computational experiment"
        case .journal: "Research log"
        case .reuse: "Reuse a note’s outline"
        }
    }

    var kind: Note.Kind {
        switch self {
        case .blank, .reading, .paper, .reuse: .study
        case .lemma, .counterexample: .argument
        case .concept: .concept
        case .experiment, .journal: .journal
        }
    }

    var fields: [(String, Block.Role)] {
        switch self {
        case .reading:
            [("Goal", .paragraph), ("Definitions and notation", .definition), ("Main argument", .observation),
             ("Worked example", .example), ("Still unclear", .question), ("Where to resume", .paragraph)]
        case .concept:
            [("Purpose", .paragraph), ("Definition", .definition), ("First example", .example),
             ("Boundary case", .example), ("Equivalent descriptions", .observation)]
        case .lemma:
            [("Hypotheses", .paragraph), ("Statement", .theorem), ("Proof", .proof), ("Where the assumptions enter", .observation)]
        case .paper:
            [("Question", .question), ("Setting and notation", .paragraph), ("Main result", .theorem),
             ("Argument", .proof), ("Dependence on previous work", .observation), ("Relevance to this goal", .paragraph)]
        case .counterexample:
            [("Proposed claim", .paragraph), ("Construction", .example), ("Hypotheses satisfied", .proof),
             ("Where the conclusion fails", .proof), ("Possible repair", .question)]
        case .experiment:
            [("Question", .question), ("Inputs and conventions", .paragraph), ("Method", .code),
             ("Observed output", .observation), ("Independent check", .observation), ("Limits of this evidence", .paragraph)]
        case .journal:
            [("Target", .paragraph), ("Approach", .paragraph), ("Progress", .observation),
             ("Obstruction", .question), ("Next argument to try", .paragraph)]
        case .blank, .reuse: []
        }
    }

    func make(id: UUID, goal: UUID?, type: Note.Kind? = nil, model: Saved? = nil) throws -> Note {
        var blocks: [Block]
        if self == .reuse {
            guard let prior = model?.record.content.note else { throw Problem.message("Choose an existing note to reuse.") }
            blocks = prior.blocks.map { Block(role: $0.role, text: $0.role == .heading ? $0.text : "") }
        } else if self == .blank {
            blocks = [Block()]
        } else {
            blocks = fields.flatMap { [Block(role: .heading, text: $0.0), Block(role: $0.1)] }
        }
        for i in blocks.indices { blocks[i].id = i == 0 ? id : id.derived("section/\(i)") }
        return Note(type: type ?? model?.record.content.note?.type ?? kind, originGoal: goal, blocks: blocks)
    }
}

extension Note {
    mutating func retain(_ turn: Turn, in chat: Saved) {
        guard !blocks.contains(where: { $0.id == turn.id }) else { return }
        for ref in turn.readings where !sources.contains(ref) { sources.append(ref) }
        blocks += [
            Block(id: turn.id.derived("question"), role: .question, text: turn.question, author: "You"),
            turn.answerBlock(in: chat)
        ]
    }
}

extension Turn {
    var readings: [Reference] { [passage].compactMap { $0 } + (companions ?? []) }

    func answerBlock(in chat: Saved?) -> Block {
        var refs = readings
        if let chat { refs.append(chat.reference(block: id, quote: question)) }
        return Block(id: id, role: mode == .example ? .example : .paragraph, text: answer, citations: refs,
                     inlineLinks: inlineLinks, author: "Agent")
    }
}
