# Formalith for iPhone and iPad

Follow a proof, read a conversation and work through an exercise offline. Formalith keeps a local workspace and renders the mathematics on your device. You can annotate a PDF, write notes, edit project files and inspect results here. Run TeX, computations and proof checks on the Mac.

[Build and run](#build-and-run) · [Pair with Mac](#connect-to-your-mac) · [Use ChatGPT independently](#ask-without-your-mac)

## Find your place

- Start on **Home**. Resume a goal, inspect its **Roadmap**, or expand a subject to see its contents. A subject can contain subfields. A goal can belong to several subjects. On iPad, recent work and usage move beside the current goal when space allows.
- Choose **New chat** to save a question offline. **Workspace chat** on Home returns to one conversation for organizing the workspace. Choose Send when connected, or return to your saved question later.
- In a question, use the microphone menu for on-device dictation or an audio file. Compare the original and cleaned text before insertion. Use **Draw** to write with a pen or highlighter. On a compatible Apple Pencil, hold a squeeze to erase and release to restore the previous tool. **Save & attach** keeps an editable sketch in Notes.
- Tap **Go to** on iPhone or the workspace name on iPad. Search by title, return to recent work or switch workspaces. Tap a citation, proof step or item saved under a reply. Back takes you through the same trail. Choose **Show map** in the record menu to explore nearby work.
- Tap a linked theorem or numbered reference to open the passage. On a wide iPad the reference opens alongside your work. On iPhone, use Back to return. Expand **Saved work** for groups of notes and links under a reply. Items awaiting review stay visible.
- Open a pending note to inspect the math and follow citations before deciding on the Mac. Numbers distinguish the destinations across sections. Repeated examples in **Contents** show the start of each example.
- Use **Contents** to jump between questions and proof steps. On a wide iPad, tap it again to hide the outline. Use the reading size controls near the top of the page or in the phone's record menu. Swipe sideways inside an oversized formula.
- In **Sources**, tap **Import source** for a PDF, Markdown, text, TeX, Typst or reStructuredText file. Select a passage to ask a question or attach a note. The original file stays available below the text.
- Read the original PDF one page wide. Pinch to zoom, tap its links or use the page number to jump to a section. **Back in PDF** returns from a jump within the paper. Use the half-filled circle to switch between **Match system**, **Original colors** and **Dark paper**. Choose **Fit text width** to zoom past wide margins or **Fit page width** to reset. Return to a paper to resume your zoom and place. The original PDF stays unchanged.
- Tap the magnifying glass to search inside a PDF. In landscape on a large iPad, switch between **Contents** and **Pages** in the sidebar. Hide it with the sidebar button beside **Ask on Mac**. On the phone, tap the page number for **Page previews**.
- A manuscript with a current, successful build opens directly in the PDF reader. Tap the code icon for LaTeX or the list icon for build details. Tap **Read PDF** to return. A link to a source line still opens that line. When there is room, the width button switches between text and page width.
- On a learning path, tap a reading or the exercise beside it. The checklist in the PDF opens **Practice this page**. Back returns to your place. The note icon on a PDF handout opens the saved note it came from.
- Take one hint at a time. Formalith saves what you saw with your draft. A link to an older version lets you read the original before opening the current exercise.
- Choose **Usage → Details** on Home or in Workspace. Switch between tokens and estimated cost, compare models or days, and tap a row for counts. Your Mac can have additional device-local records.
- Open **Projects** to choose a starter for LaTeX, Lean, Python, SageMath or a notebook. Type a partial command or identifier and tap a suggestion above the keyboard. Tab accepts it on a hardware keyboard. Suggestions run locally. Open the synced project on Mac to build, run or check your work.
- In **Workspace**, adjust dictation cleanup, the sketch grid, next questions and local completions. The default ink switches between black and white with appearance. On a compatible English device, Apple’s local model can suggest sentence breaks in a transcript. Review **Original** before inserting names or mathematical notation.

## Connect to your Mac

1. On the Mac, open your workspace and choose **File → Connect Devices → Host on this Mac**. Share this workspace and pair a device. The code is private and works once for up to five minutes.
2. Use the same local network. Allow Local Network when asked. On the phone or tablet, choose **Connect to Mac** on Home and scan the QR code or paste it. Leave Formalith open on the host.
3. Choose a workspace. Tap **Create workspace** to make another one on the Mac. If a copy already exists on this device, **Combine** sends its history and attachments to the host and brings back the latest edits.

Open workspaces stay available offline. Changes sync after you save and when you reconnect. The Mac can pause hosting, stop sharing a workspace or remove a device. Removing access leaves downloaded work intact. See [conflict handling](../docs/workbench.md#when-the-host-sleeps).

With the Mac’s tools enabled, send a lesson, use workspace chat, compile a manuscript or request a code run. The host controls permissions and approves code execution. A checked result links to the exact revision that ran. If a connection drops, the same request retrieves its saved result. Check Results before starting a new run. A saved draft stays unsent until you send it.

For a quick question, choose **Ask about this** on a PDF, note or chat. Check the passage, sketch and question before sending. The Mac checks the saved version and uses its Codex subscription. Choose **Save in Chats** to keep the exchange. To allow just questions and calculations on a matching workspace copy, use **Guest access** in the host panel and **Pair to send** on the other device.

## Study consecutive pages

Open a course step linked to a full PDF page. Choose **Use page images**, select up to four pages and expand the attachment to inspect them. After a teaching reply, **Reply in chat → Continue with** prepares the next pages in the same edition and section. Edit the question or save it for later. A quotation or a crop stays attached as selected.

## Ask without your Mac

From the welcome screen or **Workspace → ChatGPT plan**, choose **Continue with ChatGPT**. This optional [OpenAI preview](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations) requires internet and an eligible account. The self-built app uses [local registration](https://developers.openai.com/siwc/token-sharing-open-source/sign-in) and this device’s Keychain. Manage connected accounts, the model and usage from the same screen. A distributed build would need its own [mobile sign-in setup](https://developers.openai.com/siwc/native-mobile).

Choose **ChatGPT plan** in a regular chat or passage question. Check the model and account before sending. When available, Balanced uses Sol with medium effort, Light uses Luna with maximum effort and Deep uses Astra with medium effort. Formalith prefers Balanced for new accounts and keeps each account’s selection. The request includes your question, up to four attached page images, any excerpt or drawing, and up to six earlier exchanges. Expand the attachment to check the images. An edited text excerpt replaces the screenshot of that passage. Formalith asks for a streamed response with storage disabled. It saves the completed answer, source revision, model and reported usage in the local workspace. Direct answers sync to the Mac like other saved work. No second request is needed.

This route can explain mathematics and draft text. Workspace-wide agent edits, code execution, Lean checks, paper builds and symbolic calculations require the host. If you reach a limit, choose **Manage usage** or leave your question saved for later.

## Calculate on your device or Mac

Choose **Calculator**. Try “52 choose 5” or “one divided by three” with the Mac offline. Check the expression and tap **Calculate** to get an exact result.

For algebra and calculus, type or dictate “Integrate x squared from 0 to 1.” Formalith interprets common expressions on your device. Check the proposed formula and choose the variable if prompted. Pair as above, then choose **Calculate**. Only the expression goes to SymPy on the Mac. Choose **Save in Results** to keep the answer on your device.

For a photo, sketch or a question the local parser can’t read, **Interpret** sends your input through the paired Mac to Codex. This step uses the Mac’s account. Check the proposed expression before calculating. Interpreting and calculating leave the original unchanged. Saved results and attached drawings sync with the linked workspace.

## Build and run

Use Xcode 26 or later with the iOS SDK, Node.js with npm and an iOS 17 or newer simulator. Run these commands from the repository root.

```sh
npm ci
bin/mobile build simulator
xcrun simctl list devices available
xcrun simctl boot "$SIMULATOR_UDID"
bin/mobile install "$SIMULATOR_UDID"
bin/mobile launch "$SIMULATOR_UDID"
```

Set `SIMULATOR_UDID` to the UUID of the simulator you want to use. The build bundles KaTeX, fonts, and markdown-it from the locked root dependencies. After the build, reading and rendering require no network access.

Open [Formalith.xcodeproj](Formalith.xcodeproj) and select **FormalithMobile** to run from Xcode. Choose **Explore the sample workspace** on the welcome screen to try the reader and notebook.

### Physical device

`bin/mobile build device` compiles the release app for iPhone and iPad without signing. To install on your device, add your Apple Account in Xcode, then choose **FormalithMobile → Signing & Capabilities**, enable automatic signing, pick your team, and give the app a unique bundle identifier. Pair the device, enable Developer Mode when requested, choose that device in Xcode, and press Run. [Apple's setup and signing instructions](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices) · [Developer Mode instructions](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device/)

## Move work between devices

- **Open a workspace copy** in the mobile app, then select the Files folder containing `workspace.json`. Formalith copies it into its app storage for offline use.
- For ongoing sync, choose **Workspace → Link a sync folder** and select another copy of the same workspace. Formalith merges both ways after a save and when you return to the app. Check the status before changing devices. Disconnecting keeps both copies.
- **Merge changes from a copy** pulls changes from another folder with the same workspace ID. Independent changes merge automatically. Open **Workspace → Conflicting changes** when changes overlap. Compare the saved versions and resolve from either version. The earlier revisions remain available.
- **Export or update a workspace copy** asks for a destination parent folder. Formalith writes a child folder named `Formalith-<workspace UUID>`. Selecting the same parent again pulls in changes from the existing copy and publishes the merged workspace there. Open or merge that child folder on desktop.
- Choose **Export clean files** inside a LaTeX, Lean, or computation project to write its file tree. Remarks stay in Formalith’s workspace history.

If a Files provider is still downloading the workspace, wait for its files to become available and retry. With neither a linked folder nor a paired host, transfer changes manually.

## Verify

Run `bin/mobile interact "$SIMULATOR_UDID"` on a booted iPhone or iPad simulator. Xcode checks saved questions, drawing attachments, follow-ups, a cited page, roadmap links, notebook source, a Blank paper after relaunch, offline calculation, usage filters and filing a goal in a subject. Each test uses its own example workspace. The sample plan works without signing in or spending tokens.

With a dedicated booted simulator, run `bin/mobile verify "$SIMULATOR_UDID"`. The Debug app uses a separate sample store and disposable folders. Its receipt checks the bundled paper byte for byte, then covers fonts and formulas, citation and accepted-work labels, token counts, reading excerpts, native PDF jumps, text selections and regions, map links, a hint and exercise history, independent edits, conflicting titles and clean LaTeX export. It checks an incomplete transfer before restoring the missing bytes. These transfers use app-owned folders. Keep separate evidence for Files picker transfers, staged Drive copies and direct Drive provider access.

Run `bin/mobile review "$SIMULATOR_UDID" "$evidence/mobile"` with a new destination after verification. Add `--all` for the remaining shelves, editors, document types and sheets. With an iPad and iPhone simulator booted, `bin/mobile shared "$IPAD_UDID" "$IPHONE_UDID"` edits a Mac drawing in each simulator and checks all three revisions back on Mac. Run `bin/mobile paired "$SIMULATOR_UDID"` with the Mac Python and SymPy tools installed to check a reviewed and edited integral through a temporary Mac connection. Inspect the screens with sample usage in both appearances. The companion link should open on the right on a wide iPad. The phone should show the target page with Back available. Check the rendered orbit map in the question sheet.

Run `FORMALITH_TEST_PYTHON="/path/to/python" bin/mobile hosted "$IPAD_UDID" "$IPHONE_UDID"` with a working Codex subscription and the managed Python interpreter. Each simulator pairs once, opens a hosted workspace, exercises the local OAuth callback, saves a simulated direct reply, reconnects, sends one short live lesson request, runs an approved Python starter and creates a workspace on the Mac. This does not test an actual ChatGPT plan login.

For a presentation check, open the sample note **Counting a symmetry orbit** and the PDF **Orbits, stabilizers and the symmetries of a square**. Compare the sidebar and reading area on phone and tablet, verify the heading stays visible when opening previews, test selection and region annotation, and inspect **Rotate the square → Saved results** for the saved Python transcript.

Check mathematical titles, questions, proofs and aligned equations. Confirm that numbered citations reach their saved passages, a repeated reference keeps its number within the section and a distinct edition still shows a warning. Expand saved work, open a link and return. Check the input and output counts below the answer.

On a large phone in portrait and a 13-inch iPad in landscape, import a multi-turn study and a proof. Follow a citation, open a different record through search and return twice. Check the page and paragraph, rotate, close and reopen. Try a saved exercise and a plan link under a reply. When testing pairing, send a synthetic passage, check the Mac usage entry, revoke access and retry. Check that the phone and iPad show both permission checks and offer a retry. Replace the code and confirm that the passage and question remain intact and no new request was sent. A disconnected reader should still work.
