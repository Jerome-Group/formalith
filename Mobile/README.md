# Formalith for iPhone and iPad

Follow a proof, read a conversation and work through an exercise offline. Formalith keeps a local workspace and renders the mathematics on your device. You can annotate a PDF, write notes, edit project files and inspect results here. Run TeX, computations and proof checks on the Mac.

## Find your place

- Tap **Go to** on iPhone or the workspace name on iPad. Search by title, return to recent work or switch workspaces. Tap a citation, proof step or item saved under a reply. Back takes you through the same trail. Choose **Show map** in the record menu to explore nearby work.
- Tap a linked theorem or numbered reference to open the passage. Expand **Saved work** for groups of notes and links under a reply. Items awaiting review stay visible.
- Open a pending note to inspect the math and follow citations before deciding on the Mac. Numbers distinguish the destinations across sections. Repeated examples in **Contents** show the start of each example.
- Use **Contents** to jump between questions and proof steps. On a wide iPad, tap it again to hide the outline. Use the reading size controls near the top of the page or in the phone's record menu. Swipe sideways inside an oversized formula.
- Read the original PDF. Pinch to zoom, tap its links or use the page number to jump to a section. **Back in PDF** returns from a jump within the paper. Use the half-filled circle to switch between **Match system**, **Original colors** and **Dark paper**. Choose **Fit text width** to zoom past wide margins or **Fit page width** to reset. Return to a paper to resume your zoom and place. The original PDF stays unchanged.
- Tap the magnifying glass to search inside a PDF. In landscape on a large iPad, switch between **Contents** and **Pages** in the sidebar. Hide it with the sidebar button beside **Ask on Mac**. On the phone, tap the page number for **Page previews**.
- A manuscript with a current, successful build opens directly in the PDF reader. Tap the code icon for LaTeX or the list icon for build details. Tap **Read PDF** to return. A link to a source line still opens that line. When there is room, the width button switches between text and page width.
- On a learning path, tap a reading or the exercise beside it. The checklist in the PDF opens **Practice this page**. Back returns to your place. The note icon on a PDF handout opens the saved note it came from.
- Take one hint at a time. Formalith saves what you saw with your draft. A link to an older version lets you read the original before opening the current exercise.
- Read the token count, input and output split and estimated API equivalent below a reply. Open the goal or project to inspect totals. Your Mac can have additional local usage records.

## Ask on Mac

Open matching copies on the same local network. On a Mac signed in to Codex with ChatGPT, choose **File → Connect iPhone or iPad → Start pairing**. In a PDF, note or conversation, choose **Ask on Mac**. On a phone, check the record menu. Scan the code or paste it and tap **Use code**. Keep this code private. Anyone with it and a matching copy can make requests during the session.

Check the passage and formulas before tapping **Ask**. On first use, allow Local Network for Formalith on both devices. If the Mac firewall asks, allow incoming connections for Formalith. Leave the firewall on. If the request times out while you respond to a prompt, tap **Try again**. If the session ended, tap **Use another code** to pair again with the draft intact. Only send the question again when you are ready.

The Mac checks the workspace and saved version. It sends the excerpt and question to Codex with tools and editing disabled. This uses the Mac's subscription. There is no API fallback or account sign-in on the device. The answer closes with the sheet. The Mac records usage. **Stop access**, closing the workspace window, switching workspaces or two hours ends access. Reading works without a connection.

## Build and run

Use Xcode with the iOS SDK and an iOS 17 or newer simulator. Run these commands from the repository root.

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

If a Files provider is still downloading the workspace, wait for its files to become available and retry. Updates move through explicit transfers.

## Verify

Run `bin/mobile interact "$SIMULATOR_UDID"` to exercise the chat controls on a booted iPhone or iPad simulator. Xcode taps through saving, relaunching, reopening a drawing and choosing a follow-up. Each test uses its own example workspace. The sample plan works without signing in or spending tokens.

With a dedicated booted simulator, run `bin/mobile verify "$SIMULATOR_UDID"`. The Debug app uses a separate sample store and disposable folders. Its receipt covers bundled fonts and formulas, citation and accepted-work labels, token counts, reading excerpts, native PDF jumps, text selections and regions, map links, a hint and exercise history, independent edits, conflicting titles and clean LaTeX export. It checks an incomplete transfer before restoring the missing bytes. These transfers use app-owned folders. Keep separate evidence for Files picker transfers, staged Drive copies and direct Drive provider access.

For a presentation check, open the sample note **Counting a symmetry orbit** and the PDF **Symmetry and group actions**. Compare the sidebar and reading area on phone and tablet, verify the heading stays visible when opening previews, test selection and region annotation, and inspect **Rotate the square → Saved results** for the saved Python transcript.

Check mathematical titles, questions, proofs and aligned equations. Confirm that numbered citations reach their saved passages, a repeated reference keeps its number within the section and a distinct edition still shows a warning. Expand saved work, open a link and return. Check the input and output counts below the answer.

On a large phone in portrait and a 13-inch iPad in landscape, import a multi-turn study and a proof. Follow a citation, open a different record through search and return twice. Check the page and paragraph, rotate, close and reopen. Try a saved exercise and a plan link under a reply. When testing pairing, send a synthetic passage, check the Mac usage entry, revoke access and retry. Check that the phone and iPad show both permission checks and offer a retry. Replace the code and confirm that the passage and question remain intact and no new request was sent. A disconnected reader should still work.

Run `bin/mobile shared "$IPAD_UDID" "$IPHONE_UDID"` to edit a disposable drawing on both simulators and check every saved revision on the Mac.
