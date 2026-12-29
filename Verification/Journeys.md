# Formalith verification

Profile 1 is product focused. The CLI returns JSON over protocol 1. The workspace uses record schema 1. [Run the driver](../.agents/skills/verify/SKILL.md) for normal use and the negative control. Its evidence is one JSON object per line with command arguments, exit status, stdout and stderr. Record the build and tool versions, Git head and base, and any skipped inputs alongside the run.

| Area | Entry point and check |
| --- | --- |
| Writer and recovery | `bin/verify` saves through both paths. [Guarded save](../.agents/skills/guarded-save/SKILL.md) checks stale bases and receipt reuse. `backup`, `merge`, `validate` and `versions` must retain both sides of overlapping changes. Run VaultTests for partial arrivals and independent changes. |
| Workspaces and layout | Create or open a folder. Try ⌘L, ⇧⌘P, bookmarks, tabs, sidebar, inspector and pinning. Compare the actual full screen with `observe`. Close the window during a job. Check `jobs` with the same instance, reopen and test Quit. |
| Library | `import` PDF, notes and BibTeX. Search by title, indexed words and literal symbols. Verify the page on open. Clear only the disposable index with `clear-cache` and repeat. Check incomplete results with the helper unavailable. |
| Literature and editions | `discover`, `material`, `editions` and `edition`. Check source, rights, digest and first-page access. Attach identical, shifted and duplicated pages. Compare the current location with the exact original and inspect Review. |
| Reader | Select text, rectangle and lasso. Save an idea, ask and follow up in the same margin. Compare `margins`, `history` and `trace`. Check manual correction after `transcribe`. Test a missing PDF and `restore-original` with both wrong and exact bytes. |
| Study | Add a subject, two goals, a study note, selected units and a companion text. Inspect `path`, `readings` and `context`. Change notation, compare attention map importance and a tentative link. Check separate interpretations after `collect`. |
| Proof dependency | `bind` a premise, edit it and inspect `reviews`. Record a gap via `assess`. Test a stale review token and downstream blocking with PremiseTests. |
| Agent | `models`, `ask`, `trace`, `review` and `cancel`. Test a scoped addition, Full access, a fresh chat, selected exchange, manual review, undo and a stale edit. Check the dispatched selection and provider identity. Test optional conflict assistance on two disposable heads. |
| Writing | Edit a subfile, `cite`, `run`, jump both ways with SyncTeX. Break a command, check prior PDF and `fix-build`. Compare clean, review and Overleaf `export`. Request a suggestion with `suggest` and try applying after a later edit. |
| Collaboration | `working` create, compare and apply an external edit. Use `exchange` on a disposable Git repository with two copies. Check conflicting files, destination commit and the selected paths before publishing. |
| Computation | `calculate` then `develop`. Run a script, SageMath and notebook cells. Check artifacts, inputs and engine stamps, compare a rerun, then open a portable run bundle. |
| Lean and exercises | `lean-goals` and `run` on an exact Mathlib statement, a hole, a changed target and a failed build. Compare the saved evidence. In Exercises reveal one hint, submit an `attempt` and check assistance history. |
| Setup and mobile | Settings → Tools shows resolved paths. Test installation in a fresh prefix. Follow [mobile verification](../Mobile/README.md#verify) on phone and tablet. Test Drive and Files on real devices separately. |

Use `formalith --help` for flags. Use `swift test` for affected Swift targets and `cargo test --locked --manifest-path Search/Cargo.toml` for the helper. Live engine and account tests report their prerequisites when skipped. Record functional results separately from mathematical conclusions.
