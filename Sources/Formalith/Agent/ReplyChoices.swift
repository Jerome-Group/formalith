import Foundation

extension Desk {
    func prepareQuestion(_ turn: Turn) {
        guard let chat, turn.chatID == nil || turn.chatID == chat.id,
              chat.record.content.conversation?.turns.contains(where: { $0.matchesDraft(turn) }) == true,
              !turn.intersects(excludedContext) else {
            tell("This question changed or includes excluded material.")
            return
        }
        guard composer.nonempty == nil, drawing == nil, sketch == nil || sketch == turn.sketch,
              attachment == nil || attachment == turn.passage, replyingTo == nil,
              readAlong.isEmpty || readAlong == turn.companions else {
            tell("Finish the current draft or clear it before loading a saved question.")
            return
        }
        retryOf = nil
        mode = turn.mode
        attachment = turn.passage
        readAlong = turn.companions ?? []
        sketch = turn.sketch
        composer = turn.question
        preparedQuestion = turn
        focusAgent()
    }

    func prepareDirection(_ prompt: String, from turn: Turn) {
        guard let chat, let turns = chat.record.content.conversation?.turns,
              turns.contains(where: { $0 == turn }), !turn.intersects(excludedContext),
              turn.nextQuestions?.directions.contains(prompt) == true else {
            tell("This reply changed or its context is excluded.")
            return
        }
        let topic = turns.last?.id == turn.id ? "" : "About my earlier question “\(turn.question.clipped(120))”\n"
        composer += (composer.isEmpty ? "" : "\n") + topic + prompt
        focusAgent()
    }
}

extension Question {
    func resuming(_ saved: Turn?, in conversation: Saved) throws -> Self {
        guard let saved, saved.passage == selection else { return self }
        guard conversation.id == chat, saved.chatID == nil || saved.chatID == chat,
              conversation.record.content.conversation?.turns.contains(where: { $0.matchesDraft(saved) }) == true,
              !saved.intersects(excluded) else {
            throw Problem.message("The saved question changed or includes excluded material. Reopen the question.")
        }
        var result = self
        result.draft = conversation.reference(block: saved.id)
        if saved.question == text, saved.mode == mode, saved.sketch == sketch, !annotate, replyingTo == nil,
           (saved.companions ?? []) == companions, retryOf == nil {
            result.id = saved.id
        }
        return result
    }
}
