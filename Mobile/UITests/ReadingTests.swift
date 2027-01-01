import XCTest

@MainActor
final class ReadingTests: XCTestCase {
    private let run = UUID().uuidString

    private func open(_ view: String, audit: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["FORMALITH_TEST_RUN"] = run
        app.launchArguments = ["--formalith-demo"]
        if audit { app.launchArguments.append("--formalith-audit") }
        if view == "settings" { app.launchArguments.append("--formalith-with-usage") }
        app.launchArguments.append("--formalith-" + view)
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

    func testGoalCreatedInSubjectStaysInThatSubject() {
        let app = open("open-subject", audit: true)
        tap("New goal", in: app)
        XCTAssertTrue(app.buttons["Subjects · Group actions"].waitForExistence(timeout: 6))
        let field = app.descendants(matching: .any)["record-title"].firstMatch
        field.tap()
        let title = "Count fixed vertices"
        field.typeText(title)
        tap("Save", in: app)
        let match = NSPredicate(format: "label CONTAINS %@", title)
        XCTAssertTrue(app.buttons.matching(match).firstMatch.waitForExistence(timeout: 8))
        app.terminate()

        let reopened = open("open-subject", audit: true)
        XCTAssertTrue(reopened.buttons.matching(match).firstMatch.waitForExistence(timeout: 8))
        tap("Add subfield", in: reopened)
        let subfield = reopened.descendants(matching: .any)["record-title"].firstMatch
        XCTAssertTrue(subfield.waitForExistence(timeout: 6))
        subfield.tap()
        subfield.typeText("Permutation groups")
        tap("Save", in: reopened)
        XCTAssertTrue(reopened.staticTexts["Subfields"].waitForExistence(timeout: 8))
        let nested = NSPredicate(format: "label CONTAINS %@", "Permutation groups")
        XCTAssertTrue(reopened.buttons.matching(nested).firstMatch.waitForExistence(timeout: 6))
    }

    func testWorkspaceUsageFiltersSavedRequests() {
        let app = open("settings")
        tap("Workspace usage details", in: app)
        XCTAssertTrue(app.staticTexts["92,500 tokens"].waitForExistence(timeout: 8))
        tap("Cost", in: app)
        XCTAssertTrue(app.staticTexts["≈ US$0.15"].waitForExistence(timeout: 5))
        tap("Day", in: app)
        XCTAssertTrue(app.buttons["All 7 rows"].waitForExistence(timeout: 6))
        tap("usage-period", in: app)
        tap("Past 24h", in: app)
        XCTAssertTrue(app.staticTexts["Hourly usage"].waitForExistence(timeout: 6))
        tap("Tokens", in: app)
        XCTAssertTrue(app.staticTexts["18,750 tokens"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["All 7 rows"].exists)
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
        let app = open("plan-ask", audit: true)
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

    func testRoadmapOpensTheAssignedPage() {
        let app = open("home")
        tap("Roadmap", in: app)
        tap("All links", in: app)
        XCTAssertTrue(app.buttons["Map options"].waitForExistence(timeout: 6))
        tap("Roadmap", in: app)
        tap("step-reading-1", in: app)
        if app.frame.width >= 820 {
            XCTAssertTrue(app.staticTexts["Page 2 of 2"].waitForExistence(timeout: 8))
            tap("Close reference", in: app)
            XCTAssertTrue(app.buttons["step-reading-1"].exists)
        } else {
            XCTAssertTrue(app.buttons["Page 2 of 2"].waitForExistence(timeout: 8))
        }
    }

    func testBlankPaperHasEditableLaTeXAfterRelaunch() {
        let app = open("create-manuscript", audit: true)
        let picker = app.descendants(matching: .any)["project-template"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        XCTAssertTrue(app.navigationBars["New paper"].exists)
        picker.tap()
        let blank = app.descendants(matching: .any)["Blank"].firstMatch
        XCTAssertTrue(blank.waitForExistence(timeout: 6))
        blank.tap()
        let title = app.descendants(matching: .any)["record-title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 6))
        title.tap()
        title.typeText("Counting fixed points")
        tap("Save", in: app)
        XCTAssertTrue(title.waitForNonExistence(timeout: 8))
        app.terminate()

        let reopened = open("open-manuscript", audit: true)
        let source = reopened.staticTexts.matching(NSPredicate(format: "label CONTAINS %@",
            #"\documentclass[11pt]{article}"#)).firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 10))
        for part in [#"\title{Counting fixed points}"#, #"\author{}"#, #"\maketitle"#, #"\section{Introduction}"#] {
            XCTAssertTrue(source.label.contains(part))
        }
    }

    func testNotebookSourceAndCells() {
        let app = open("open-notebook", audit: true)
        XCTAssertTrue(app.buttons["Cells"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["Copy source"].exists)
        tap("Source", in: app)
        XCTAssertTrue(app.buttons["Copy source"].waitForExistence(timeout: 4))
        tap("Cells", in: app)
        XCTAssertFalse(app.buttons["Copy source"].exists)
    }

    func testCitedPageAndBackPreserveTheConversation() {
        let app = open("beside")
        if app.frame.width >= 820 {
            XCTAssertTrue(app.buttons["Reply in chat"].waitForExistence(timeout: 12))
            XCTAssertTrue(app.buttons["Close reference"].waitForExistence(timeout: 8))
            tap("Previous page", in: app)
            tap("Cited page", in: app)
            XCTAssertTrue(app.staticTexts["Page 2 of 2"].waitForExistence(timeout: 5))
            tap("Open in full", in: app)
        }
        XCTAssertTrue(app.buttons["Page 2 of 2"].waitForExistence(timeout: 12))
        let navigation = app.navigationBars.buttons
        let back = navigation["Chat"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 4), navigation.debugDescription)
        back.tap()
        XCTAssertTrue(app.buttons["Reply in chat"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Close reference"].exists)
    }

    func testOfflineCountSavesTheExactAnswer() {
        let app = open("shelf-calculator", audit: true)
        tap("example-count", in: app)
        XCTAssertFalse(app.buttons["Pair with Mac"].exists)
        tap("Calculate", in: app)
        XCTAssertTrue(app.staticTexts["Computed here"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.descendants(matching: .any)["2598960"].waitForExistence(timeout: 5))
        tap("Save in Results", in: app)
        tap("View in Results", in: app)
        XCTAssertTrue(app.staticTexts["binomial(52, 5)"].waitForExistence(timeout: 8))
        tap("Source used", in: app)
        XCTAssertTrue(app.buttons["Copy source"].waitForExistence(timeout: 4))
        tap("Source used", in: app)
        XCTAssertFalse(app.buttons["Copy source"].exists)
    }

    func testExerciseOriginalZoomAndFitKeepTheAttemptAvailable() {
        let app = open("open-exercise", audit: true)
        tap("Zoom", in: app)
        tap("Fit", in: app)
        tap("Write attempt", in: app)
        XCTAssertTrue(app.buttons["Save attempt"].waitForExistence(timeout: 5))
    }

    func testCourseReadingListStagesOnlyTheUndiscussedPageAndProtectsTheDraft() {
        let app = open("course-assigned")
        tap("course-outline", in: app)
        tap("course-step-2", in: app)
        tap("reading-list-2", in: app)
        let study = app.buttons["study-reading-2-1"].firstMatch
        XCTAssertTrue(study.waitForExistence(timeout: 6))
        XCTAssertTrue(study.label.contains("Study p. 2"))
        study.tap()
        XCTAssertTrue(app.buttons["PDF page 2"].waitForExistence(timeout: 8))
        let prompt = app.descendants(matching: .any)["chat-prompt"].firstMatch
        XCTAssertTrue((prompt.value as? String)?.contains("stop before the heading “Exercises”") == true)
        tap("Save question", in: app)
        XCTAssertTrue(app.buttons["Open saved question"].waitForExistence(timeout: 8))
        app.terminate()
        let home = open("course-assigned")
        tap("course-outline", in: home)
        tap("course-step-2", in: home)
        tap("reading-list-2", in: home)
        tap("study-reading-2-2", in: home)
        XCTAssertTrue(home.buttons["PDF page 2"].waitForExistence(timeout: 8))
        XCTAssertTrue(home.staticTexts["This chat has an unsent question. Finish it before starting another."].exists)
    }

    private func openPractice() -> XCUIApplication {
        let app = open("course")
        tap("course-outline", in: app)
        tap("course-step-2", in: app)
        let question = app.buttons["Find the stabilizer of a vertex"].firstMatch
        if !question.waitForExistence(timeout: 2) || !question.isHittable { app.swipeUp() }
        tap("Find the stabilizer of a vertex", in: app)
        return app
    }

    func testAHintIsAnEditableQuestionInTheSameCourseChat() {
        let app = openPractice()
        tap("Ask for a hint", in: app)
        let question = app.descendants(matching: .any)["chat-prompt"].firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 8))
        XCTAssertTrue((question.value as? String)?.contains("Give me one hint") == true)
        XCTAssertTrue(app.staticTexts["Construct the coset map"].exists)
        tap("Save question", in: app)
        XCTAssertTrue(app.buttons["Open saved question"].waitForExistence(timeout: 8))
        app.terminate()
        let home = open("course")
        tap("Resume chat", in: home)
        tap("Open saved question", in: home)
        let restored = home.descendants(matching: .any)["chat-prompt"].firstMatch
        XCTAssertTrue(restored.waitForExistence(timeout: 6))
        XCTAssertTrue((restored.value as? String)?.contains("Give me one hint") == true)
    }

    func testCheckReasoningSelectsASavedAttemptWithoutSendingIt() {
        let app = openPractice()
        tap("Write attempt", in: app)
        let editor = app.textViews["Your argument"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        editor.tap()
        editor.typeText("Reflect in a diagonal.")
        tap("Save attempt", in: app)
        let check = app.buttons["Check my reasoning"].firstMatch
        XCTAssertTrue(check.waitForExistence(timeout: 8))
        if !check.isHittable { app.swipeUp() }
        check.tap()
        let question = app.descendants(matching: .any)["chat-prompt"].firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 8))
        XCTAssertTrue((question.value as? String)?.contains("Check my argument") == true)
        let reading = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Attached passage'")).firstMatch
        XCTAssertTrue(reading.waitForExistence(timeout: 6))
        reading.tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["Send"].exists)
        app.terminate()
        let home = open("course")
        XCTAssertTrue(home.buttons["Start chat"].waitForExistence(timeout: 8))
    }

    func testCourseOutlineReachesTheStepExerciseWithoutStartingAChat() {
        let app = openPractice()
        XCTAssertTrue(app.buttons["Write attempt"].waitForExistence(timeout: 8))
        app.terminate()
        let home = open("course")
        XCTAssertTrue(home.buttons["Start chat"].waitForExistence(timeout: 8))
        XCTAssertFalse(home.buttons["Resume chat"].exists)
    }

    func testOfflineSuggestedDirectionStaysInTheSameChat() {
        let app = open("chat")
        let text = "Show where a right coset gives the wrong destination."
        let suggestion = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(suggestion.waitForExistence(timeout: 12))
        for _ in 0..<5 where !suggestion.isHittable { app.webViews.firstMatch.swipeUp() }
        suggestion.tap()
        let prompt = app.descendants(matching: .any)["chat-prompt"].firstMatch
        XCTAssertTrue(prompt.waitForExistence(timeout: 8))
        XCTAssertEqual(prompt.value as? String, text)
        tap("Save question", in: app)
        tap("Open saved question", in: app)
        XCTAssertTrue(prompt.waitForExistence(timeout: 8))
        XCTAssertEqual(prompt.value as? String, text)
        XCTAssertTrue(app.staticTexts["Why the coset matters"].exists)
    }

    func testChooseAWholeRangeForANewLectureAndReopenIt() {
        let app = open("course-start")
        tap("Start chat", in: app)
        tap("Use page images", in: app)
        tap("PDF pages 1–2", in: app)
        XCTAssertTrue(app.buttons["PDF pages 1–2"].waitForExistence(timeout: 8))
        tap("Save question", in: app)
        tap("Open saved question", in: app)
        XCTAssertTrue(app.buttons["PDF pages 1–2"].waitForExistence(timeout: 8))
        let prompt = app.descendants(matching: .any)["chat-prompt"].firstMatch
        XCTAssertTrue((prompt.value as? String)?.contains("stop after PDF page 2") == true)
        XCTAssertFalse(app.buttons["Use page images"].exists)
    }

    func testContinueAReadingKeepsTheLectureAndStagesOnlyTheNextPage() {
        let app = open("course-next")
        tap("Resume chat", in: app)
        tap("Reply in chat", in: app)
        XCTAssertTrue(app.buttons["PDF page 1"].waitForExistence(timeout: 8))
        tap("Continue with PDF page 2", in: app)
        XCTAssertTrue(app.buttons["PDF page 2"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Continue with PDF page 2"].exists)
        tap("Save question", in: app)
        XCTAssertTrue(app.buttons["Open saved question"].waitForExistence(timeout: 8))
        app.terminate()
        let reopened = open("course-next")
        tap("Resume chat", in: reopened)
        tap("Open saved question", in: reopened)
        XCTAssertTrue(reopened.buttons["PDF page 2"].waitForExistence(timeout: 8))
        let prompt = reopened.descendants(matching: .any)["chat-prompt"].firstMatch
        XCTAssertTrue((prompt.value as? String)?.contains("Teach me PDF page 2") == true)
    }

    func testReopenedQuestionRetainsBothPageImages() {
        for _ in 0...1 {
            let app = open("course-pages")
            tap("Resume chat", in: app)
            tap("Open saved question", in: app)
            let range = app.buttons["PDF pages 1–2"]
            XCTAssertTrue(range.waitForExistence(timeout: 8))
            let prompt = app.descendants(matching: .any)["chat-prompt"].firstMatch
            XCTAssertEqual(prompt.value as? String, "Compare the two pages.")
            range.tap()
            XCTAssertTrue(app.buttons["Remove reading"].waitForExistence(timeout: 8))
            range.tap()
            tap("Save question", in: app)
            XCTAssertTrue(app.buttons["Open saved question"].waitForExistence(timeout: 8))
            app.terminate()
        }
    }

    func testCourseChatReopensSameOfflineQuestionFromHome() {
        let app = open("course")
        tap("Start chat", in: app)
        let draft = app.descendants(matching: .any)["chat-prompt"].firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 8))
        XCTAssertTrue((draft.value as? String)?.contains("Construct the coset map") == true)
        let attached = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Attached passage'")).firstMatch
        XCTAssertTrue(attached.waitForExistence(timeout: 8))
        tap("Save question", in: app)
        XCTAssertTrue(app.buttons["Open saved question"].waitForExistence(timeout: 8))
        app.terminate()

        let reopened = open("course")
        tap("Resume chat", in: reopened)
        tap("Open saved question", in: reopened)
        let question = reopened.descendants(matching: .any)["chat-prompt"].firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 6))
        XCTAssertTrue((question.value as? String)?.contains("Construct the coset map") == true)
        XCTAssertFalse(reopened.buttons["Send"].exists)
    }

    func testHomeReturnsToTheExistingWorkspaceChat() {
        let app = open("home")
        tap("home-workspace-chat", in: app)
        XCTAssertTrue(app.staticTexts["What needs doing in Algebra notebook?"].waitForExistence(timeout: 8))
        let draft = app.descendants(matching: .any)["chat-prompt"].firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 6))
        draft.tap()
        draft.typeText("Find my notes about stabilizers")
        tap("Save question", in: app)
        XCTAssertTrue(app.buttons["Open saved question"].waitForExistence(timeout: 8))
        app.terminate()

        let reopened = open("home")
        tap("home-workspace-chat", in: reopened)
        tap("Open saved question", in: reopened)
        let question = reopened.descendants(matching: .any)["chat-prompt"].firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 6))
        XCTAssertTrue((question.value as? String)?.contains("Find my notes about stabilizers") == true)
        XCTAssertFalse(reopened.buttons["Send"].exists)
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
