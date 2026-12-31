import XCTest

@MainActor
final class ReadingTests: XCTestCase {
    private let run = UUID().uuidString

    private func open(_ view: String, plan: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["FORMALITH_TEST_RUN"] = run
        app.launchArguments = ["--formalith-demo"] + (plan ? ["--formalith-audit"] : []) + ["--formalith-" + view]
        app.launch()
        return app
    }

    private func tap(_ name: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let control = app.buttons[name].firstMatch
        XCTAssertTrue(control.waitForExistence(timeout: 12), "Missing \(name)", file: file, line: line)
        control.tap()
    }

    private let example = "Show this in a small example, keeping the notation of the passage."

    private func chooseExample(in app: XCUIApplication) {
        tap("Show a worked example", in: app)
        let draft = app.descendants(matching: .any)["passage-question"].firstMatch
        XCTAssertEqual(draft.value as? String, example)
    }

    func testPassageAndDrawingReopenInTheSameQuestion() {
        let app = open("ink-question")
        tap("Attach", in: app)
        chooseExample(in: app)
        tap("Save question in Chats", in: app)
        XCTAssertTrue(app.staticTexts["Question saved in Chats"].waitForExistence(timeout: 8))
        app.terminate()

        let reopened = open("chat")
        tap("Open saved question", in: reopened)
        XCTAssertTrue(reopened.buttons["Attached passage"].waitForExistence(timeout: 8))
        XCTAssertTrue(reopened.buttons["Remove drawing"].exists)
        XCTAssertEqual(reopened.descendants(matching: .any)["chat-prompt"].firstMatch.value as? String, example)
        XCTAssertTrue(reopened.buttons["Save question"].exists)
        XCTAssertFalse(reopened.buttons["Send"].exists)
    }

    func testStandaloneReplyOffersFollowUps() {
        let app = open("plan-ask", plan: true)
        chooseExample(in: app)
        tap("Send question", in: app)
        XCTAssertTrue(app.staticTexts["Where next?"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["Saved in Chats"].exists)
        for index in 0...2 { XCTAssertTrue(app.buttons["next-question-\(index)"].exists) }
        XCTAssertFalse(app.buttons["next-question-3"].exists)
        tap("next-question-1", in: app)
        XCTAssertTrue(app.buttons["Send question"].isEnabled)
        tap("Close", in: app)
        tap("Save question in Chats", in: app)
        XCTAssertTrue(app.staticTexts["Question saved in Chats"].waitForExistence(timeout: 8))
    }

    func testOfflineWorkspaceChatNeverSendsWhileSaving() {
        let app = open("new-chat")
        tap("Workspace chat", in: app)
        let input = app.descendants(matching: .any)["chat-prompt"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 8))
        input.tap()
        input.typeText("Organize these notes by subject.")
        tap("Save question", in: app)
        tap("Open saved question", in: app)
        XCTAssertTrue(input.waitForExistence(timeout: 8))
        XCTAssertTrue((input.value as? String)?.contains("Organize these notes") == true)
        XCTAssertFalse(app.buttons["Send"].exists)
    }
}
