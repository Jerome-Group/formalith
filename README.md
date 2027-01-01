<h1 align="center"><img src="docs/assets/formalith.webp" alt="Formalith" width="100%"></h1>

**Formalith is a local-first mathematics workspace for Mac, iPad and iPhone.**

Ask *“Where did the proof use normality?”* Hover over the definition to read the original wording. Click to open the exact page beside the explanation.

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/assets/mac.webp">
  <img src="docs/assets/reference.gif" alt="A tutor explains a coset product. Definition 2 opens first as a page excerpt, then in the PDF beside the proof." width="100%">
</picture>

- **Study** with a Codex tutor. Keep one chat, reading list and study draft per lecture, tutorial or past paper. Ask for a hint, sketch your attempt or dictate a follow-up. Keep your work and the help you used distinct.
- **Test** an idea with the photo calculator, Python, SageMath or a notebook. Check a formal proof in Lean 4 with Mathlib.
- **Write** a linked [LaTeX paper](Resources/Examples/Orbit.pdf). Return to the notes, sources and calculations behind it.

[Product tour](https://jerome-group.github.io/formalith/) · [User guide](https://jerome-group.github.io/formalith/guide.html) · [Study costs](https://jerome-group.github.io/formalith/usage.html)

**Five modules, about 243 study turns a week.** Projected weekly API equivalent across all five · **$0.92 Light · $9.21 Balanced · $64.01 Deep**. One full module on Balanced comes to **$27.63**.

Estimated Balanced share of a weekly allowance · **Plus 19.7% · Pro 100 2% · Pro 200 0.98% · Pro 500 0.39%**. A 65-turn study block could use **37.8%** of a Plus five-hour window. [Course sample and unofficial allowance assumptions](docs/usage.md#plan-a-term)

## Install on Mac

Build with Xcode 26 or later, Git, Python 3, Node.js with npm and stable Rust with Cargo. The app runs on macOS 14 or later. Tested on Apple silicon.

```sh
git clone https://github.com/Jerome-Group/formalith.git
cd formalith
bin/install
open "$HOME/Applications/Formalith.app"
```

1. Choose **Create Workspace** and select an empty folder outside the checkout. Choose **Try a worked example** to start offline.
2. For tutoring, [install Codex](https://developers.openai.com/codex/cli/), run `codex` and sign in with ChatGPT. Check **Settings → Chat & models** and review **Context** before sending.
3. In **Settings → Local tools**, install only the engines you need. Run trusted code only. Projects can access files and the network as your Mac user.

**More devices** · [Pair another Mac](docs/workbench.md#work-from-another-device) or [build for iPad and iPhone](Mobile/README.md#build-and-run). Keep working offline. Edits sync when the host returns.

[Build and verify](docs/engineering.md) · [Test journeys](Verification/Journeys.md) · [Contributing](CONTRIBUTING.md)
