import Foundation
import Providers

enum MathProfile: String, CaseIterable, Sendable {
    case light = "Light", balanced = "Balanced", deep = "Deep"

    static let key = "agent.profile"
    static let routine = ModelPick(model: "gpt-6-luna", effort: "low")

    var choice: ModelPick {
        switch self {
        case .light: ModelPick(model: "gpt-6-luna", effort: "max")
        case .balanced: ModelPick()
        case .deep: ModelPick(model: "gpt-6.3-astra", effort: "medium")
        }
    }

    var detail: String {
        switch self {
        case .light: "Luna max for economical practice. Allow more time and check delicate proof steps."
        case .balanced: "Sol medium for everyday lessons, or your account default if unavailable."
        case .deep: "Astra medium for difficult arguments and open-ended research."
        }
    }

    static func read(_ defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .balanced
    }
}
