<h1 align="center"><img src="docs/assets/formalith.webp" alt="Formalith" width="100%"></h1>

**Formalith is a local-first mathematics workspace for Mac, iPad and iPhone.**

Ask *“Where did the proof use normality?”* Hover over the definition to read the original wording. Click to open the exact page beside the explanation.

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/assets/mac.webp">
  <img src="docs/assets/reference.gif" alt="A tutor explains a coset product. Definition 2 opens first as a page excerpt, then in the PDF beside the proof." width="100%">
</picture>

- **Study** with a Codex tutor. Keep a chat and study draft for each lecture, tutorial or past paper. Ask for a hint, sketch your attempt or dictate a follow-up. Keep your work and the help you used distinct.
- **Test** an idea with the photo calculator, Python, SageMath or a notebook. Check a formal proof in Lean 4 with Mathlib.
- **Write** a linked [LaTeX paper](Resources/Examples/Orbit.pdf). Return to the notes, sources and calculations behind it.

[Product tour](https://jerome-group.github.io/formalith/) · [User guide](https://jerome-group.github.io/formalith/guide.html) · [Study planner](https://jerome-group.github.io/formalith/usage.html)

**Five modules, 60 questions a week.** With two study sessions per module, the weekly API equivalent for all five is about **$0.05 Light · $0.57 Balanced · $3.03 Deep**. On Balanced, one module over 13 weeks comes to **$1.48**.

Estimated weekly plan usage on Balanced · **Plus 1.2% · Pro 100 0.12% · Pro 200 0.061% · Pro 500 0.024%**. Two sessions in five hours use an estimated **1.5%** of that Plus window. [Measured costs and community assumptions](docs/usage.md#plan-a-term)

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
