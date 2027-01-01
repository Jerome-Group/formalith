import Foundation
import PDFKit

struct PlanLesson: Sendable {
    let workspace: UUID
    let chat: Saved
    let draft: Turn
    let prompt: PlanPrompt
    let attempt = UUID()
}

extension Library {
    func planLesson(_ draft: Turn, in chat: Saved) throws -> PlanLesson {
        let current = try get(chat.id)
        guard current.revision == chat.revision, !current.record.archived,
              let dialogue = current.record.content.conversation, dialogue.workspace != true,
              let position = dialogue.turns.firstIndex(where: { $0.matchesDraft(draft) }),
              draft.chatID == current.id else { throw HostFailure.stale }
        var prompt = PlanPrompt(question: draft.question, mode: draft.mode, passage: draft.submittedExcerpt,
                                history: Array(dialogue.turns.prefix(position)))
        if let ref = draft.passage {
            guard try dereference(ref).contains(ref), draft.submittedExcerpt?.nonempty != nil else {
                throw Problem.message("Open the source and select the passage again before sending.")
            }
        }
        if let ref = draft.sketch {
            let saved = try dereference(ref)
            guard saved.contains(ref), let sketch = saved.record.content.note?.sketch else { throw NearbyFailure.sketch }
            prompt.drawing = try vault.data(sketch.preview)
        }
        return PlanLesson(workspace: id, chat: current, draft: dialogue.turns[position], prompt: prompt)
    }

    func courseExcerpt(_ ref: Reference) throws -> String? {
        let item = try dereference(ref)
        guard item.contains(ref) else { throw Problem.message("The original reading has not arrived on this device.") }
        if let quote = ref.quote.nonempty { return quote.clipped(8_000) }
        guard ref.region == nil else { return nil }
        return readingText(for: ref, item: item)?.clipped(8_000)
    }

    private func readingText(for ref: Reference, item: Saved) -> String? {
        guard let source = item.record.content.source, let digest = source.original else { return nil }
        if let page = ref.page, let transcript = source.transcription(page) { return transcript.passage }
        guard let data = try? vault.data(digest) else { return nil }
        if source.isReadingText { return Catalog.decodeText(data) }
        guard let page = ref.page, let pdf = PDFDocument(data: data), page >= 1, page <= pdf.pageCount else { return nil }
        return pdf.page(at: page - 1)?.string?.pdfReadingText
    }

    // Bind to the saved source, never to a user's correction in the editable excerpt.
    private func planCitations(_ ref: Reference) -> CitationIndex {
        var index = CitationIndex()
        guard let item = try? dereference(ref), item.contains(ref) else { return index }
        index.add(item, at: ref, passage: readingText(for: ref, item: item))
        return index
    }

    func savePlanAnswer(_ answer: PlanAnswer, for lesson: PlanLesson, seconds: Double) throws -> Saved {
        guard id == lesson.workspace, answer.text.nonempty != nil, answer.model.nonempty != nil else {
            throw PlanError.interrupted
        }
        let original = lesson.chat
        let current = try? get(original.id)
        if let current, current.record.content.conversation?.turns.contains(where: { $0.usage?.id == lesson.attempt }) == true {
            return current
        }
        if let recovery = try? get(lesson.attempt),
           recovery.record.content.conversation?.turns.first?.usage?.id == lesson.attempt { return recovery }
        var turn = lesson.draft
        turn.answer = answer.text
        turn.provider = "ChatGPT · " + answer.model
        turn.reportedTokens = answer.usage?.total
        turn.usage = UsageEntry(id: lesson.attempt, purpose: .answer, route: .subscription, chat: original.id,
                                goal: original.record.goals.first, model: answer.model, effort: answer.effort,
                                samples: answer.usage.map { [$0] } ?? [],
                                status: "finished", seconds: max(0, seconds))
        if let ref = turn.passage {
            var index = planCitations(ref)
            turn.inlineLinks = index.bind(&turn.answer)
            turn.context.append(ref)
        }
        if let sketch = turn.sketch { turn.context.append(sketch) }
        turn.context += lesson.prompt.recent.map { original.reference(block: $0.id) }
        if let current, !current.record.archived, var dialogue = current.record.content.conversation,
           let i = dialogue.turns.firstIndex(where: { $0.matchesDraft(lesson.draft) }) {
            dialogue.turns[i] = turn
            var updated = current.record
            updated.content = .conversation(dialogue)
            return try save(updated, base: current.revision, author: "ChatGPT")
        }
        // An answer from another device may arrive while this request is running. Keep both.
        return try save(original.alternateAnswer(turn, id: lesson.attempt), author: "ChatGPT")
    }
}
