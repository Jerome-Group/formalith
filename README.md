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

1. Choose **Create Workspace** and select an empty folder outside the code checkout.
2. Choose **Add the example to this workspace**. Open **When can we multiply cosets?**
3. Read [Multiplying cosets](Resources/Examples/Cosets.pdf). Open **Independence of representatives** and find the step that moves one factor past another.
4. Open **Review** with ⇧⌘R. The premise changed from normality in the whole group to normality in a subgroup. Compare the old and current claims. Which conjugation still needs checking?

The example includes an exercise, a Sage computation, a [Lean theorem](Resources/Examples/Representatives.lean) and a [manuscript](Resources/Examples/Cosets.tex). Reading, writing notes and inspecting the correction work offline without an account.

## Set up your desk

**Settings → Tools** finds existing tools or installs Python and Jupyter, SageMath, TeX and Lean with Mathlib. Pick individual tools or the complete set. Allow about 16 GB plus download space for the complete set. Run only code and dependencies you trust. Computational projects can use your Mac account's file and network access.

**Settings → Agent** uses your local Codex CLI sign-in. Check the available models there. An optional API key uses separate billing and stays in Keychain. A failed sign-in never switches billing routes. Review the selected material before sending a request to a provider.

**Settings → Layout** controls full screen and panel placement. The workspace adapts to the available width and remembers overrides per goal and window size. **Settings → Editor** adjusts interface, mathematics, chat and code sizes independently.

Keep a complete workspace copy on each Mac, including files in Google Drive for desktop. A workspace contains original material, drafts, conversations and earlier versions. Keep it private. Use clean exports to share selected work.

[Workbench guide](docs/workbench.md) · [iPhone and iPad](Mobile/README.md) · [Contribution guide](CONTRIBUTING.md)

## Verify a build

~~~sh
bin/build release
app="$PWD/dist/Formalith.app/Contents/MacOS/Formalith"
bin/verify "$app" --desktop --evidence "$(mktemp -d)/desktop"
~~~

This opens an isolated workspace, imports the example PDF, finds a passage, edits a note through the running app and checks that retrying or sending an outdated edit preserves the saved text. The driver closes its own instance and checks the note again. No provider account is needed.

The [journeys](Verification/Journeys.md) describe the wider checks. See [engineering](docs/engineering.md) and [repository instructions](AGENTS.md) for development.
