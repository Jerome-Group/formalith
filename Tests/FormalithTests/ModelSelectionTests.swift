import Foundation
import XCTest
import Providers
@testable import Formalith

final class ModelSelectionTests: XCTestCase {
    func testProfilesSelectOnlyUnpinnedSubscriptionModels() {
        var options = AgentOptions()
        XCTAssertEqual(options.main, ModelPick())
        options.profile = .light
        XCTAssertEqual(options.main, ModelPick(model: "gpt-6-luna", effort: "max"))
        options.profile = .deep
        options.effort = "low"
        XCTAssertEqual(options.main, ModelPick(model: "gpt-6.3-astra", effort: "low"))
        options.route = .openAICompatible(.openAI)
        XCTAssertEqual(options.main, ModelPick(effort: "low"))
        options.route = .codexChatGPT
        options.main = ModelPick(model: "my-model", effort: "high")
        XCTAssertEqual(options.main, ModelPick(model: "my-model", effort: "high"))
    }

    func testDisplayRetainsChoiceDuringRefreshAndMatchesProviderWhenAvailable() throws {
        let initial = ModelPick()
        XCTAssertEqual(initial.effective(in: [], route: .codexChatGPT).label, "gpt-6.2-sol · medium")
        XCTAssertNil(initial.model)
        XCTAssertNil(initial.effective(in: [], route: .openAICompatible(.openAI)).model)
        let explicit = ModelPick(model: "chosen", effort: "high")
        XCTAssertEqual(explicit.effective(in: [], route: .codexChatGPT), explicit)
        let data = #"[{"id":"from-account","displayName":"Account","efforts":["low"],"defaultEffort":"low","isDefault":true}]"#
        let catalog = try JSONDecoder().decode([ProviderModel].self, from: Data(data.utf8))
        let actual = try ProviderChoice.codex(in: catalog, model: nil, effort: nil)
        let visible = initial.effective(in: catalog, route: .codexChatGPT)
        XCTAssertEqual(visible, ModelPick(model: actual.model.id, effort: actual.effort))
        XCTAssertEqual(explicit.effective(in: catalog, route: .codexChatGPT), explicit)
    }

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
        for profile in MathProfile.allCases {
            options.profile = profile
            XCTAssertEqual(options.forWriting(defaults).suggestions, MathProfile.routine)
        }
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
