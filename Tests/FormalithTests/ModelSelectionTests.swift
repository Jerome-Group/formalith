import Foundation
import XCTest
import Providers
@testable import Formalith

final class ModelSelectionTests: XCTestCase {
    func testResolutionIsLocalToChatProjectGoalWorkspaceAndProvider() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = ModelSettings(workspace: UUID(), route: .codexChatGPT, defaults: defaults)
        let goal = UUID(), project = UUID(), chat = UUID()
        let options = AgentOptions(model: "A", effort: "medium")
        func selected(_ settings: ModelSettings) -> ModelPick {
            settings.resolve(options, chat: chat, project: project, goal: goal).pick
        }
        XCTAssertEqual(selected(settings), options.main)
        let b = ModelPick(model: "B", effort: "low")
        try settings.write(b, for: goal)
        XCTAssertEqual(selected(settings), b)
        let c = ModelPick(model: "C")
        try settings.write(c, for: project)
        XCTAssertEqual(selected(settings), c)
        let d = ModelPick(model: "D", effort: "high")
        try settings.write(d, for: chat)
        let reopened = ModelSettings(workspace: settings.workspace, route: settings.route,
                                     defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertEqual(selected(reopened), d)
        XCTAssertEqual(selected(ModelSettings(workspace: UUID(), route: .codexChatGPT, defaults: defaults)), options.main)
        var api = settings
        api.route = .openAICompatible(.openAI)
        XCTAssertEqual(selected(api), options.main)
        try api.write(c, for: chat)
        api.route = .openAICompatible(OpenAIEndpoint(baseURL: URL(string: "https://example.com/v1")!))
        XCTAssertEqual(selected(api), options.main)
        try settings.write(nil, for: chat)
        XCTAssertEqual(selected(reopened), c)
        try settings.write(nil, for: project)
        XCTAssertEqual(selected(reopened), b)
        try settings.write(nil, for: goal)
        XCTAssertEqual(selected(reopened), options.main)
    }

    func testWritingChoicesAreSeparateFromTheComposerAndDoNotOverrideAnAPIAccount() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var options = AgentOptions(suggestionsModel: "gpt-6-luna", suggestionEffort: "low")
        XCTAssertEqual(options.forWriting(defaults).suggestions, ModelPick(model: "gpt-6.2-sol", effort: "low"))
        defaults.set("custom", forKey: "editor.model")
        defaults.set("high", forKey: "editor.effort")
        var editor = options.forWriting(defaults)
        XCTAssertEqual(editor.suggestions, ModelPick(model: "custom", effort: "high"))
        XCTAssertEqual(options.suggestions.model, "gpt-6-luna")
        editor.overrideSuggestions(model: "other", effort: nil)
        XCTAssertEqual(editor.suggestions, ModelPick(model: "other"))
        options.route = .openAICompatible(.openAI)
        options.suggestionsModel = "private"
        options.suggestionEffort = nil
        XCTAssertEqual(options.forWriting(defaults).suggestions, ModelPick(model: "private"))
    }

    func testSingleRequestDoesNotInheritAnIncompatibleEffortOrAlterSuggestionModel() {
        var options = AgentOptions(model: "old", effort: "high", suggestionsModel: "drafts", suggestionEffort: "low")
        options.applyModels(workspace: UUID(), chat: UUID(), project: nil, goal: nil, model: "new")
        XCTAssertEqual(options.main, ModelPick(model: "new"))
        XCTAssertEqual(options.suggestions, ModelPick(model: "drafts", effort: "low"))
    }
}
