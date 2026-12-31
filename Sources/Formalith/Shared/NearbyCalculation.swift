import Foundation
#if os(macOS)
import Engines
#endif

struct NearbyCalculation: Codable, Sendable {
    enum Step: Codable, Sendable {
        case interpret(CalculationInput)
        case evaluate(String)
    }
    let workspace: UUID
    let calculation: Step

    func validate(for id: UUID) throws {
        guard workspace == id else { throw NearbyFailure.workspace }
        switch calculation {
        case .interpret(let input):
            guard !input.empty, !input.tooLong else { throw NearbyFailure.length }
            if let image = input.image, CalculationImage.preview(image) == nil { throw NearbyFailure.image }
        case .evaluate(let formula):
            guard CalculatorLanguage.symbols(in: formula) != nil else { throw NearbyFailure.expression }
        }
    }
}

enum CalculationResponse: Codable, Sendable {
    case review(CalculationReading)
    case computed(ComputedValue)
}

extension CalculationResponse {
    func checked(for step: NearbyCalculation.Step) throws -> CalculationResponse {
        switch (step, self) {
        case (.interpret, .review): return self
        case (.evaluate(let formula), .computed(let value)) where formula == value.expression: return self
        default: throw NearbyFailure.calculator
        }
    }
}

struct ComputedValue: Codable, Sendable {
    let expression: String
    let value: String
    let latex: String
    var work: String?
    let environment: String
    let started: Date
    let finished: Date

    private static let arithmetic = "Formalith · exact arithmetic"
    var onDevice: Bool { environment == Self.arithmetic }

    static func local(_ formula: String) -> Self? {
        let start = Date()
        guard let result = ExactNumber.evaluate(formula) else { return nil }
        return Self(expression: formula, value: result.text, latex: result.latex,
                    environment: arithmetic, started: start, finished: Date())
    }

    func save(in library: Library, goal: UUID? = nil) throws -> Saved {
        guard CalculatorLanguage.symbols(in: expression) != nil else { throw NearbyFailure.expression }
        var files = ["value.tex": try library.vault.put(latex.utf8Data)]
        if let work { files["work.tex"] = try library.vault.put(work.utf8Data) }
        let receipt = ResultRecord(source: expression, action: "Calculation", started: started, finished: finished,
                                   state: .completed, output: value, environment: environment, files: files)
        let record = Record(title: expression.clipped(66), content: .result(receipt), goals: goal.map { [$0] } ?? [])
        return try library.save(record, author: onDevice ? "Formalith Calculator" : "Calculator on Mac")
    }
}

// Preserve the question frame so readers and Macs on either side of the update can still exchange passages.
enum NearbyMessage: Codable, Sendable {
    case question(NearbyQuestion)
    case calculator(NearbyCalculation)
    private enum Keys: CodingKey { case calculation }

    init(from decoder: Decoder) throws {
        if try decoder.container(keyedBy: Keys.self).contains(.calculation) {
            self = .calculator(try NearbyCalculation(from: decoder))
        } else {
            self = .question(try NearbyQuestion(from: decoder))
        }
    }

    func encode(to encoder: Encoder) throws {
        switch self {
        case .question(let question): try question.encode(to: encoder)
        case .calculator(let request): try request.encode(to: encoder)
        }
    }

    func validate(for workspace: UUID) throws {
        switch self {
        case .question(let question): try question.validate(for: workspace)
        case .calculator(let request): try request.validate(for: workspace)
        }
    }
}
