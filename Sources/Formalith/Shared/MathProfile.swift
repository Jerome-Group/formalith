enum MathProfile: String, CaseIterable, Sendable {
    case light = "Light", balanced = "Balanced", deep = "Deep"

    var model: String {
        switch self {
        case .light: "gpt-6-luna"
        case .balanced: "gpt-6.2-sol"
        case .deep: "gpt-6.3-astra"
        }
    }

    static let routineModel = MathProfile.light.model
    static let routineEffort = "low"

    var effort: String { self == .light ? "max" : "medium" }
}
