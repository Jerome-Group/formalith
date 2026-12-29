<img src="Resources/Mark.svg" width="86" alt="">

# Formalith

Formalith is a native mathematics workbench for Mac. Keep a paper open beside your argument, ask about the exact line you are reading, test an example in SageMath, and turn the result into a manuscript or a Lean proof. Return to a step months later and see the source, assumptions and conversation behind it.

## Try it

Build on macOS with Xcode and Swift 6, Git, Python 3, Node with npm, and a current stable Rust toolchain with Cargo. The app targets macOS 14 or later. Development and release checks use Apple silicon.

~~~sh
git clone https://github.com/Jerome-Group/formalith.git
cd formalith
bin/install
open "$HOME/Applications/Formalith.app"
~~~

The installer builds a locally signed app in `~/Applications` and links the `formalith` command in `~/.local/bin`. Set `FORMALITH_APPS` or `FORMALITH_BIN` to choose the destination directories. To build without installing, run `bin/build release` and open `dist/Formalith.app`.

Choose **Create Workspace** and select an empty folder outside the code checkout. Then try either route.

**Start with a question.** With Codex connected, choose **Ask** and try “Teach me to count lines through the origin over the field with three elements. Save a short plan and one exercise. Leave the solution to me.” Open the saved work under the reply or explore its **Attention map**. Choose **Scoped** before sending if you want the agent to ask before exploring beyond the current material.

Ask for a first hint, a particular inference or a worked example. You can also ask for one note with a definition, theorem, proof and counterexample. Each section can carry its own inline links. Choose **Settings → Agent** to set notation and teaching preferences for workspace chats on this Mac.

**Start offline.** Choose **Add the example to this workspace**. Open **When can we multiply cosets?** Read [Multiplying cosets](Resources/Examples/Cosets.pdf), then find the step that moves one factor past another in **Independence of representatives**. Open **Review** with ⇧⌘R. The premise changed from normality in the whole group to normality in a subgroup. Which conjugation still needs checking?

The example includes an exercise, a Sage computation, a [Lean theorem](Resources/Examples/Representatives.lean) and a [manuscript](Resources/Examples/Cosets.tex). Reading, writing notes and inspecting the correction work offline without an account.

## Try a related problem

Open a goal and select a reading on its path. If the same goal includes an exercise linked to that page, the exercise appears beside the reading. In the PDF, choose **Practice this page** to see problems for that page and edition. Use **Back** or the exercise’s matching page link to return at the same zoom. A link to a quoted passage takes you straight to the text. Taking a hint records the help you used. Hiding a solution keeps that record.

## Make a handout

On Mac, open a note and choose **Note actions → Build PDF handout**. The preview opens after TeX builds the document. Switch to **Source** for the link back to the exact note. Edit the mathematics in `sections/introduction.tex` and the layout in `preamble.tex`. The original note stays intact. New manuscripts use your title and the same A4 layout.

Choose **Export** on the manuscript for a PDF or an Overleaf ZIP. Choose Markdown on the note for a reading copy with short references, or structured JSON for the complete record. On iPhone and iPad, a current build opens as a PDF. Use the code icon to see its source.

## Set up your desk

Open **Workspaces** in the toolbar or press **⌘2**. Search by name or folder path, then press Return to open a study. Use **Open Folder** to open one existing workspace or select several to add them together. **Remove from List** leaves the files in place. With multiple workspaces the list appears at launch. Turn off **Show workspaces at launch** to resume the last one instead.

Open a paper to read the original PDF. The pages follow the system appearance. Click the zoom percentage and choose **Original colors** to inspect a diagram. Use **Back in PDF** to return from a link inside the paper.

Follow an underlined theorem or a numbered reference from a note or answer. Hover to see the exact destination. Expand **Sources and premises** for supporting material. A saved chat opens at the latest question. Choose **Chats → Jump to question** in a chat tab, or open the title menu in the side pane. **Follow latest** takes you to the end. Open **Saved work** for the items created together in a reply.

**Settings → Tools** finds existing tools or installs Python and Jupyter, SageMath, TeX and Lean with Mathlib. Pick individual tools or the complete set. Allow about 16 GB plus download space for the complete set. Run only code and dependencies you trust. Computational projects can use your Mac account's file and network access.

**Settings → Agent** uses your local Codex CLI sign-in. Full access covers the open workspace by default. Review exclusions, edit preferences and the material in **Context** before sending. Running code requires separate permission. An optional API key uses separate billing and stays in Keychain. A failed sign-in never switches billing routes.

Click a token count to see input, output, cache use and estimated US dollars for the work. The API equivalent estimates what the tokens would cost at standard API rates. Check the account for remaining subscription quota or actual charges.

**Settings → Layout** controls full screen and panel placement. The workspace adapts to the available width and remembers overrides per goal and window size. **Settings → Editor** adjusts interface, mathematics, chat and code sizes independently.

Keep a complete workspace copy on each Mac, including files in Google Drive for desktop. A workspace contains original material, drafts, conversations and earlier versions. Keep it private. Use clean exports to share selected work.

On [iPhone or iPad](Mobile/README.md), open a copy from Files. Follow references through an argument and back to the page you were reading. For a short answer from your signed-in Mac, use **File → Connect iPhone or iPad** on the Mac and **Ask on Mac** in the reader.

[Workbench guide](docs/workbench.md) · [iPhone and iPad](Mobile/README.md) · [Contribution guide](CONTRIBUTING.md)

## Verify a build

~~~sh
bin/build release
app="$PWD/dist/Formalith.app/Contents/MacOS/Formalith"
bin/verify "$app" --desktop --evidence "$(mktemp -d)/desktop"
~~~

This exercises an isolated workspace, an exact PDF citation, its map, a local prediction and a changed premise. The driver checks stale edits, retry receipts and the saved text after the app exits. No provider account is needed.

The [journeys](Verification/Journeys.md) describe the wider checks. See [engineering](docs/engineering.md) and [repository instructions](AGENTS.md) for development.
