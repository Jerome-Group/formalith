import Foundation

enum StudyPreference: String, CaseIterable, Sendable {
    case interface = "interface.font"
    case conversation = "agent.font"
    case note = "note.font"
    case editor = "editor.font"
    case wrap = "editor.wrap"
    case localCode = "editor.local"
    case autoBuild = "tex.auto"
    case fit = "reader.fit"
    case fullScreen = "window.fullScreen"
    case directions = "learning.directions"
    case hover = "reference.hover"
    case predictions = "composer.local"
    case cleanup = "dictation.cleanup"
    case grid = "ink.grid"
    case profile = "agent.profile"
    case refine = "learning.refine"

    enum Format {
        case points(ClosedRange<Int>, Double)
        case toggle
        case layout
        case math

        var choices: String {
            switch self {
            case .points(let limits, _): "\(limits.lowerBound)…\(limits.upperBound) pt"
            case .toggle: "true or false"
            case .math: MathProfile.allCases.map(\.rawValue).joined(separator: ", ")
            case .layout: ReadingFit.allCases.map(\.rawValue).joined(separator: ", ")
            }
        }
    }

    var format: Format {
        switch self {
        case .interface: .points(11...16, TextSize.interface)
        case .conversation: .points(11...22, TextSize.conversation)
        case .note: .points(12...28, TextSize.note)
        case .editor: .points(10...24, TextSize.editor)
        case .profile: .math
        case .fit: .layout
        default: .toggle
        }
    }

    var label: String {
        switch self {
        case .interface: "Interface text"
        case .conversation: "Chat text"
        case .note: "Note text"
        case .editor: "Source text"
        case .wrap: "Wrap source lines"
        case .localCode: "Local code completions"
        case .autoBuild: "Auto-compile LaTeX"
        case .fit: "PDF layout"
        case .fullScreen: "Open in full screen"
        case .directions: "Three next questions"
        case .hover: "Reference previews"
        case .predictions: "Tab completions"
        case .cleanup: "Clean up dictation"
        case .grid: "Sketch grid"
        case .profile: "Math profile"
        case .refine: "Send question and reply excerpts to Luna for next questions"
        }
    }

    func check(_ value: String) throws {
        switch format {
        case .points(let limits, _):
            if let points = Int(value), String(points) == value, limits.contains(points) { return }
        case .math:
            if MathProfile(rawValue: value) != nil { return }
        case .layout:
            if ReadingFit(rawValue: value) != nil { return }
        case .toggle:
            if Bool(value) != nil { return }
        }
        throw Problem.message("Choose \(format.choices) for \(label).")
    }
}

@MainActor
final class StudyPreferences {
    static let shared = StudyPreferences(defaults: .standard)
    private let defaults: UserDefaults

    init(defaults: UserDefaults) { self.defaults = defaults }

    func value(_ key: StudyPreference) -> String {
        let stored = defaults.object(forKey: key.rawValue)
        switch key.format {
        case .points(_, let fallback): return String((stored as? NSNumber)?.intValue ?? Int(fallback))
        case .toggle: return String(stored as? Bool ?? (key != .refine))
        case .math: return MathProfile.read(defaults).rawValue
        case .layout: return ((stored as? String).flatMap(ReadingFit.init(rawValue:)) ?? .automatic).rawValue
        }
    }

    var catalog: String {
        StudyPreference.allCases.map { key in
            "\(key.rawValue) · \(key.label) = \(value(key)) · \(key.format.choices)"
        }.joined(separator: "\n")
    }

    func apply(_ key: StudyPreference, from old: String, to new: String) throws {
        try key.check(new)
        guard value(key) == old else { throw Problem.message("This preference changed. Review the current value before trying again.") }
        switch key.format {
        case .points: defaults.set(Double(new), forKey: key.rawValue)
        case .toggle: defaults.set(Bool(new), forKey: key.rawValue)
        case .layout, .math: defaults.set(new, forKey: key.rawValue)
        }
        guard value(key) == new else { throw Problem.message("The requested setting did not take effect.") }
    }
}
