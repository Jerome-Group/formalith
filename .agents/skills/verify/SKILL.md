---
name: verify
description: Build, launch and inspect the actual Formalith app, CLI and mobile companion. Select additional journeys by product change.
---

Start with the [feature map](../../../Verification/Journeys.md). Use disposable sources and an empty, local evidence folder. The app and every command use the same workspace.

~~~sh
bin/build release
app="$PWD/dist/Formalith.app/Contents/MacOS/Formalith"
evidence="$(mktemp -d)"
bin/verify "$app" --desktop --evidence "$evidence/desktop"
bin/verify "$app" --evidence "$evidence/headless"
bin/verify "$app" --evidence "$evidence/control" --control
~~~

The first two runs must succeed without a provider. The control must reach the last comparison and fail with “Assume only that H is a subgroup.” versus “Expired proposal”. Earlier failures invalidate the control. Inspect `actions.jsonl` for the actual build, workspace ID, citation and map, local prediction, window instance, stale edit, receipt replay, premise review, revision-specific exclusions and reopened history. The runner removes its private workspace. Repeat with the installed executable after an update.

For the shared store, run `swift test --filter TransferTests` and [guarded-save](../guarded-save/SKILL.md). Compare revision IDs and attachment bytes after the round trip. Confirm a field merge stays available for review after reopening the workspace.

For pairing and reconciliation, run `swift test --filter 'MacHostTests|DeviceMergeTests'`. Compare the restored device list, workspace identity, both parents and reply receipts. Set `FORMALITH_KEYCHAIN_LIVE_TEST=1` to check storage under a disposable account identifier. Test revocation and a second use of the same invitation. Keep invitation codes and Keychain data private.

For interaction checks, use a temporary directory and start the packaged executable with `--workspace "$folder" init`, then `--gui "$folder"`. Poll `doctor` for up to 30 seconds until `owner` is `desktop` and `windowVisible` is true. Ignore temporary reader identities during launch. Use the desktop instance UUID for the rest of the drive. Pass `--instance UUID` before the command. Use `select` for a record or anchor, `observe` for layout, `jobs` and `cancel ID` for running work. Inspect the actual window for rendering and focus. Quit this instance only. Reopen the same folder to inspect saved effects.

On surprises, check doctor, selected tool paths, receipts, missing assets and conflicts first. Separate a missing dependency, stale driver expectation and product defect. Keep trace logs private. For live requests use synthetic inputs, the selected account and its authorized billing route. Record the actual response and trace separately from the preview. Update the map and affected checks when entry points change.

For desktop interactions, run `bin/verify-learning "$app" --evidence "$evidence/learning" --paper "$PWD/Resources/Examples/Orbit.pdf" --full --appearance dark`. Repeat in light appearance with a new destination. Inspect the actual sizes in the log. In the populated windowed run compare `latest-beside`, `latest-narrow` and `latest-wide`. The bottom gap must remain below three points while following. A deliberate jump to a question must stay there. The driver sets a 1728 × 1117 window, a narrow window and native full screen on the current display. A sized window only proves windowed layout. Check both target full-screen resolutions separately. With a matching attached display, run `--full --display 1728x1117` and `--full --display 2560x1440` without `--paper`. The driver compares the screen, the native window and the observed layout. It accepts a long Tab draft, clicks Follow latest and appends the second question without sending. Check the resulting text and the three full questions. The Usage check reads its period picker through AppKit accessibility before capture. Use one fresh destination per mode below.

| Additional mode | Check |
| --- | --- |
| `--empty` and `--audit` separately | Landing actions, collections, editor sheets, review, search, usage and settings |
| `--editor` | Typing, Escape and Tab in each editor and a notebook cell. Dismiss Project files by clicking outside and pressing Escape. Cancel a discard prompt and inspect the retained title. |
| `--compile on` then `--compile off` | With TeX, inspect auto-build, edits, failure, recovery and manual-only behavior |
| `--calculator` | With SymPy, inspect the formula, action, stored answer and narrow layout |

In the desktop captures compare `hover` (the cited lemma), `hover-quoted` (the source and actions) and `hover-original` (the exact text on request). Verify both clicks preserve the conversation and open the same note. The heading and statement come from separate blocks in the same revision. `ReferencePreviewTests` also covers changed notation and repeated labels.

For an authorized metered check, use `bin/verify-routing "$app" --live --desktop --typeset --evidence "$evidence/requests"`. Use `--cases` and `--profiles` for a subset. Compare `--cases lesson statement` to see the same named result applied and quoted. The driver checks the actual model and effort, actions, revision targets and paper links. Read the mathematical answers and hint stopping points separately. Keep all request files private.

For public documentation, run `bin/check-site --webkit` on Mac. It opens local pages at five widths, checks the lesson disclosure, product images, navigation and keyboard search, then closes them. Use `bin/check-site` on other platforms to check the sitemap, links, assets and scripts offline.

Run `node --test Verification/StudyCosts.test.cjs` for the public study estimates and `bin/check-site --webkit` for narrow and wide layouts. Open each study workload. Check the per-profile weekly shares, the separate Plus five-hour example, the context chart and the distinction between measured turns and projected costs.

For a separate synthetic routing check, use `bin/verify-routing "$app" --live --sessions --profiles balanced --evidence "$evidence/study"`. Each named profile spends Codex allowance on two six-turn conversations from `Verification/StudySessions.json`. Inspect the last note and the correctness of the answers separately from the totals. The measured cost is the API equivalent, not a subscription charge.

To exercise a live follow-up prediction and decline then approve a preference change in an isolated settings domain, run `FORMALITH_DIRECTIONS_LIVE_TEST=1 FORMALITH_SETTINGS_LIVE_TEST=1 swift test --filter RoutingTests`. These checks also use the signed-in Codex account.

For page precision, run CitationTests and the Mac learning journey. Check that the unverified section never becomes a proof dependency and the fallback opens the supported page. Remove the other matching key and require an unavailable marker. Verify the separate chooser, preview and page destinations for a paper and a chat with the same title.

For notes and conversations, run the Typeset notes and replies journey. Compare a saved reference with its destination after following it in each reader. Check the chat offset in `observe` at the question and again after following the reply. For the Agent journey, check **Chats** in a tab and the title menu in the side pane while resizing a draft.

Run `swift test --filter ExerciseReadingTests` and the `exercise-preview ID` check in `bin/verify-learning`. Check the image against the original PDF, including the last line, bottom margin and any following problem. On both phone and tablet verify Zoom, Fit, page navigation and a multi-page question. Keep the original available when the question boundary is unclear.

Run `swift test --filter 'CourseDiscussionTests|ExerciseReadingTests'` and check `window practice-hint` in `bin/verify-learning --audit`. Confirm the step chat, the attached question pages and draft recovery after Back.

In the mobile course fixture run `testAHintIsAnEditableQuestionInTheSameCourseChat` and `testCheckReasoningSelectsASavedAttemptWithoutSendingIt`. Check that both the plan and Mac routes restrict practice history to matching hints and send only the chosen attempt.

For **Reading to practice**, check both the goal link and the PDF shortcut. Reveal two hints and a solution, hide it and reopen the exercise. Compare the disclosed help, the accessible text and the saved attempt. On Mac and both simulators, turn a page, zoom in and scroll before opening the exercise. Check the page, zoom and scroll position after both Back and the exercise’s page link. Open a PDF handout and follow the note icon to the exact saved version.

Run `swift test --filter ArithmeticReviewTests` for local checks on exact arithmetic. Open the same exchange and its note at wide and narrow widths. Confirm the original expression, reported value, independent result, citations and three follow-ups. Use `window discussion TURN` from a flagged reply to a later answer citing it, then back again. Check the exact turn ID and the unsent draft. Exercise hints, code, approximations and modular arithmetic as controls. Absence of a notice says nothing about mathematical correctness.

For teaching, keep the same source, question, mode, model and effort across builds. Check the mathematical inference, requested stopping point and exact destination of every link. For a multi-section note inspect both destinations in a pending draft, return to it and verify it still awaits a decision. Reopen the accepted note and check its independent sections. Use `usage` for observed costs and `trace` for the actual source and tool calls.

For handouts, run the Handouts journey and HandoutTests. Inspect the actual PDF for page breaks, repeated labels and correct math. Compare a body supplied by the agent with a complete document in AgentProjectTests. Keep build output and a link back to the source revision.

For notes and replies, run `node --test Verification/StudyMath.test.cjs` against the bundled math libraries after `bin/build`. Include row tags, a boxed result with a misplaced alignment tab and markup that must remain inert. Check formulas and the surrounding table cells with `bin/mobile verify`.

For page images, use `swift test --filter CatalogTests` and a disposable PDF. Check that ordinary text questions remain text-only and every image follows a caption with its own evidence key. Match each key to the exact page and revision, including the first page and any handwriting. Use the metered Page images journey only with authorization.

For text readings, run `swift test --filter CatalogTests` and `bin/mobile verify "$SIMULATOR_UDID"`. Verify a Markdown link on the other side of a sync. A saved text file has one reading location.

For the course outline, use `window audit course-step-2` and the mobile course fixture. Match questions to the original PDF and edition. Check that opening a question leaves attempts empty and the course chat untouched. In `CatalogTests` cover course reopening, end of section and changed edition. In an isolated Mac course with a completed range use `window audit course-step-1`, `window resume-course STEP_ID` and `window next-pages`. Verify the same chat, edition and unsent draft. In `ReadingTests` choose the whole range, stage the next page and check the saved question after relaunch.

For course reading lists, run `bin/verify` and `swift test --filter CourseDiscussionTests`. Assign two non-contiguous ranges of one book, verify the last page in each, then change the source edition and try a stale update. Check that no full reading list is attached to a page question. After expanding step 1, run `window audit reading-list-1`, then `window study-reading 1-1`. Verify the source beside the draft, no send and the same chat ID. On mobile run `testCourseReadingListStagesOnlyTheUndiscussedPageAndProtectsTheDraft`.

For course conversations, run `swift test --filter CourseDiscussionTests`, `bin/verify` and `bin/mobile interact "$SIMULATOR_UDID"`. Check that two steps with the same name retain separate questions after a relaunch. Opening one must not send a message. Retain two guided answers and check that the drafts are separate unless the goal specifies a notebook.

For local suggestions, run `swift test --filter 'ComposerTests|DiscussionHistoryTests|MathLabelTests'`. Check worked equations, quoted methods, feedback and blank readings. Inspect a Mac shortcut label and its inserted prompt separately.

For chat contents, use `bin/verify-learning` and check the second exchange out of 16. Compare the turn ID in `observe` and the visible topic against the selected row. Check an older prediction, an unsent draft and an excluded source in ComposerTests. On iPad and iPhone search for a page in Contents and confirm that the active reply’s headings open.

For a long discussion, run `swift test --filter 'DiscussionHistoryTests|PlanAnswerTests'`. Compare problem numbers and a companion page against old replies. Check that an omitted middle is visible and the correct final result survives. For solution checks, compare just the attached parts. Match two long earlier answers differing in length, confirm their middle steps and inspect the total model rounds. Verify a continued question in the same edition, then try a crop, a gap, another edition and an explicit whole-paper request. Excluded, cancelled and unsent answers must stay out.

Check a sheet with several attempts on the same page. Compare a focused unit, a direct exercise, an extra attachment and the whole page in `GuidanceTests/testFocusedQuestion`. Check both the visible excerpts and the record revisions.

For study context, run `swift test --filter 'GuidanceTests|RoutingTests'`. Compare a late selected page with a whole-plan request. Verify the nearby step, explicitly attached material, study preferences, exclusions and tool choices.

For recovery, run `swift test --filter 'InterruptedAnswerTests|ProviderTests|MacHostTests'` and the complete Mac learning journey. Check the timeout notice, unknown usage, restored pages and an untouched draft. Compare the host and client deadlines with the multi-image provider limit.

For tutor lookups, run `FORMALITH_TEST_SEARCH="$PWD/dist/Formalith.app/Contents/MacOS/formalith-search" swift test --filter 'WorkspaceAgentTests|GuidanceTests'` after building. Check that the invalid query still fails in the search field and recovers through the tutor. Reopen a result by key and check its scope. Compare the page and edition of each batch citation. Skip a permission prompt between two authorized pages and check that the batch returns no text or citations.

For scanned readings, run `swift test --filter CatalogTests` and the Scanned readings journey. Confirm that image-only pages are recognized in a batch and a saved transcript stays labelled separately from the page image.

For changes to PDF reading, follow the Reader row on Mac, phone and tablet. Use a page with text, a diagram and a working internal link. Compare the actual paper in both appearances with the same document in original colors. A correct page number alone cannot establish what is visible.

Run `bin/mobile verify "$SIMULATOR_UDID"` on both device classes. Check the linked PDF, rendered question, three next questions, local keyboard insertions, saved ink, revision conflict and linked folder merge. Run `bin/mobile shared "$IPAD_UDID" "$IPHONE_UDID"` for a Mac sketch edited by two mobile copies. Exercise `bin/mobile paired "$SIMULATOR_UDID"` with SymPy for the two-step calculation. Use `bin/mobile review "$SIMULATOR_UDID" "$evidence/mobile" --all` for the complete surface inventory. Judge Pencil pressure, squeeze and microphone input on hardware. A simulator image alone cannot establish these.

Run `swift test --filter 'Plan(SignIn|Accounts|Answer|Conversation)Tests'` for local ChatGPT plan fixtures. Run `swift test --filter 'CatalogTests.testPlanQuestion|CatalogTests.testAnEditedExcerpt'` for page requests. Check both images still appear after saving and reopening the draft in `bin/mobile interact`. Check signed identity, refresh, revoke, stale input and concurrent responses. Verify the callback and returning account on a physical installation before claiming a real account connection.

Run `swift test --filter MacHostTests.testTwoDesks` to check image delivery to a paired Mac. Compare both rendered pages at the host with the local originals. An unsent crop must remain local.

With installed Python in `FORMALITH_TEST_PYTHON` and authorized Codex usage, run `bin/mobile hosted "$IPAD_UDID" "$IPHONE_UDID"`. Each simulator makes one live host request. Standalone plan replies use a local provider fixture. Verify the question stays visible while disconnected, exact revisions return on reconnect and an approved program is run once. Exercise two active Mac desks with `swift test --filter MacHostTests.testTwoDesks`. Compare a real LAN connection and background recovery separately.

Run `bin/mobile interact "$SIMULATOR_UDID"` on dedicated iPhone and iPad simulators. The native UI tests start at Home, follow the roadmap, reopen the workspace chat, create a goal and subfield, filter usage and switch between notebook cells and source. Check the attached passage and drawing after relaunch, all three follow-ups with the local plan fixture, and the exact offline result and its source in Calculator. Inspect the Xcode test report.

For [mobile pairing](../../../Mobile/README.md#verify), check the installed Mac bundle. Local Network access and permission to accept incoming connections can differ between builds. Keep pairing codes out of evidence. Compare `usage` before pairing, after replacing a stopped code and after an explicit question.

Run `window workspaces` and `window resume` against a selected record. Check the picker in the window and compare the selection before and after. The `--gui` driver keeps any added folders in memory. For launch persistence, run a disposable copy with a separate bundle identifier and preferences domain, without `--gui`.
