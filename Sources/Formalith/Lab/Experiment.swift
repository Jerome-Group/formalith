import Foundation

struct Experiment: Codable, Sendable {
    static let filename = "formalith-input.json"
    var question = ""
    var assumptions = ""
    var parameters: [String: String] = [:]
    var precision = ""
    var seed = ""
    var expected = ""
    var tolerance = ""

    static func read(_ project: Project) throws -> Experiment? {
        guard let file = project.files[filename] else { return nil }
        guard let data = file.text?.utf8Data, let value = try? Codec.decode(Experiment.self, data),
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(object.keys) == Set(["question", "assumptions", "parameters", "precision", "seed", "expected", "tolerance"]) else {
            throw Problem.message("Check the fields in \(filename) before using experiment settings.")
        }
        try value.validate()
        return value
    }

    func validate() throws {
        if let tolerance = tolerance.nonempty {
            guard let value = Double(tolerance), value.isFinite, value >= 0,
                  let target = Double(expected.trimmed), target.isFinite else {
                throw Problem.message("A tolerance requires a finite expected number and a nonnegative finite bound.")
            }
        }
    }

    func compare(_ output: String) -> ResultRecord.Comparison? {
        guard let expected = expected.nonempty else { return nil }
        let line = output.split(whereSeparator: \.isNewline).last.map(String.init)?.trimmed ?? ""
        if let token = tolerance.nonempty, let bound = Double(token), let target = Double(expected) {
            let matches = Double(line).map { $0.isFinite && abs($0 - target) <= bound } ?? false
            return .init(condition: "\(expected) ± \(token)", observed: line.clipped(256), matched: matches)
        }
        return .init(condition: "Exact text · \(expected)", observed: line.clipped(256), matched: line == expected)
    }
}
