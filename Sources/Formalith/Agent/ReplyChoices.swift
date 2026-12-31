import Foundation

extension Desk {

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
