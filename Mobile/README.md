# Formalith for iPhone and iPad

Read and annotate PDFs, write structured mathematical notes, review goals and conversations, edit project source files, and inspect saved experiment and proof-check results. Formalith stores your workspace and renders mathematics on the device. Run TeX, computation engines and agents in the desktop workbench, then merge the results into your mobile copy.

## Build and run

Use Xcode with the iOS SDK and an iOS 17 or newer simulator. From the repository root:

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
- **Merge changes from a copy** pulls changes from another folder with the same workspace ID. Independent changes merge automatically. Open **Workspace → Conflicting changes** when changes overlap. Compare the saved versions and resolve from either version. The earlier revisions remain available.
- **Export or update a workspace copy** asks for a destination parent folder. Formalith writes a child folder named `Formalith-<workspace UUID>`. Selecting the same parent again pulls in changes from the existing copy and publishes the merged workspace there. Open or merge that child folder on desktop.
- Choose **Export clean files** inside a LaTeX, Lean, or computation project to write its file tree. Remarks stay in Formalith’s workspace history.

If a Files provider is still downloading the workspace, wait for its files to become available and retry. Updates move through explicit transfers.

## Verify

With a dedicated booted simulator, run `bin/mobile verify "$SIMULATOR_UDID"`. The shipped Debug app uses a separate sample store and disposable verification folders. The receipt checks bundled KaTeX fonts and formulas, imported PDF bytes, an exact passage and saved region image, preservation of independent replica edits, explicit resolution of overlapping edits, history retention, and clean LaTeX export. Overlapping title edits form the negative control. It uses app-owned folders to replay the transfer service. To exercise the Files picker and the Google Drive provider, repeat the transfer with a sample workspace through Files on the device.

For a presentation check, open the sample note **Counting a symmetry orbit** and the PDF **Symmetry and group actions**. Compare the sidebar and reading area on phone and tablet, test selection and region annotation, and inspect **Rotate the square → Saved results** for the saved Python transcript.
