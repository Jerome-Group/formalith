# At the workbench

Start a workspace in an empty folder. Formalith keeps an editable record of each goal, the material you used, and what you worked out. A goal can be as small as one missing implication. A source or a concept can serve several goals.

## Arrange your desk

The window starts in native full screen. In **Settings → Layout**, choose how the navigator and inspector should behave. Drag a divider to resize a pane. Formalith keeps these choices separately for each goal and width range on this Mac. **Use Automatic Layout** restores the defaults for that range.

| Available width | Reading a paper or note | Manuscript with PDF, or two documents |
| --- | --- | --- |
| 1168 pt | Narrow navigation rail and inspector | Rail, inspector hidden |
| 1312 or 1496 pt | Rail and inspector | Rail and inspector |
| 1728 pt | 223 pt navigator and 435 pt inspector | 46 pt rail and 435 pt inspector |
| 2056 pt | 236 pt navigator and 479 pt inspector | Same |
| 2560 pt | 258 pt navigator and 556 pt inspector | Same |

The overview, settings and dedicated conversation views use their own defaults. Pin a paper beside a note to follow the source while you write. Switch between side by side and stacked, then swap the order if you prefer to read on the right. The default sizes are 12 pt for the interface, 13 pt for code and chat, and 14 pt for notes.

A source PDF opens as one page on the 1728 pt laptop layout. On a 2560 pt display, Automatic shows a pair of portrait pages when both fit at reading size. Click the page you want before choosing **Ask about this page**. Use the percentage menu for a different fit or to return to Automatic after zooming. **Settings → Layout → Source PDFs** changes the default on this Mac.

| Shortcut | Action |
| --- | --- |
| ⌘O / ⇧⌘O | Import material / open a workspace |
| ⌘K / ⌘L | Search the workspace / jump within the current document |
| ⇧⌘P | Find a command |
| ⌘0 / ⌥⌘0 | Toggle navigator / inspector |
| ⇧⌘\ | Focus the document or return to the previous layout |
| ⌘[ / ⌘] | Go back / forward |
| ⌘J / ⇧⌘N | Focus the agent / open a fresh conversation |
| ⌘N / ⌥⌘Return | Create a note / request an insertion at the cursor |
| ⌥⌘M / ⌥⌘L | Open the attention map / find literature |
| ⌥⌘= / ⇧⌘R | Open the calculator / review changes |
| ⌘1 | Show the workspace after closing its window |

## Work through a difficult passage

1. Create a goal and enter the target, notation and open questions. Add a subject if you want a second way to find it. Use the attention map to set importance for this goal. That setting also affects the order in which material enters a request.
2. Import a paper, lecture notes or a book. Check the edition, pages and section boundaries. Put the relevant readings in your path. Group a lecture with a textbook section to use both in one sitting.
3. Select a line in the reader, or draw around a diagram or a scanned formula. Save an idea or ask a question. On a scan, you can also transcribe a page on the Mac and correct the text while keeping the original image.
4. Choose **Teach** to follow the author's order. Try “Why do we introduce this object?” or “Show me where the second equality uses normality.” Choose **Hint** to leave the next step to you. A margin answer keeps the question and a link to the exchange. Reopen a settled question to continue it.
5. Collect the useful passages, exchanges and computations in a study note. Keep a shared definition in a concept note. When another problem uses the same letter differently, attach that interpretation to the other goal.
6. Revise the next reading when you discover a gap. Keep earlier work and mark what is still unclear. Exercises record attempts and the help you used. Reading a solution and reproducing it independently are different events.

## Check a claim after an assumption changes

In the worked example, replacing representatives gives

$$
(ah)(bk) = ab\,(b^{-1}hb)\,k.
$$

The argument needs the conjugate to belong to $H$. Knowing that $H$ is normal in $K$ justifies this when $b$ belongs to $K$. To conclude it for every $b$ in $G$, the draft needs more evidence.

Open **Review → Needs review**. Compare the exact premise the author used with the current one. Record the missing case with **Record gap**, or give the reason the step still holds and **Accept with evidence**. Dependent steps show which earlier review they need. A tentative connection on the map has a different role. It suggests something to investigate.

When a source changes edition, review the cited pages alongside their originals. Keep the old edition or choose a new location with your reason. The earlier quotation, page and annotation remain available. Matching a page does not settle a proof obligation.

## Direct the agent

Each request starts scoped. Open **Context** to inspect the passages, additions and omissions. You can add one record or start a fresh conversation with a single earlier exchange. A new conversation carries the goal's working context and waits for a new task. **Full access** expands that request to the workspace. Running code needs separate care because it can use the permissions of your Mac account.

Authorized edits and study drafts save automatically. **Settings → Agent** has separate review options for edits and guided drafts. Conflict assistance starts off. An outdated proposal cannot replace a later edit. Use history to inspect or reverse a change against the version you are reviewing.

After a reply, inspect **Run**, **Context**, **Actions** and **Requests** to distinguish the chosen model, the material prepared, the actions taken and the requests recorded. Keep complete receipts private. They can include selected text and images. Inline suggestions send a short excerpt and require explicit insertion. Automatic requests also require opting in for that document.

## Compute, formalize and write

- **Computation.** Try an expression in the calculator, then develop it into Python or a notebook. Use SageMath for algebra. Keep input files with the project and compare outputs, plots and engine versions between runs. A portable bundle includes inputs by default. Inspect the file list before sharing.
- **Lean.** Start with the example theorem. Inspect goals at the cursor. Choose the declaration and supply its intended type. Check the file and inspect diagnostics, assumptions and the statement comparison. Revisit the informal claim alongside the exact checked revision. A successful check of a weaker type leaves the stronger claim open.
- **LaTeX.** Import a project and choose the entry file. Edit a subfile, insert a citation from the library and build the PDF. Use SyncTeX to move between source and output. If a build fails, the last successful PDF still belongs to its earlier inputs. Inspect the log before requesting a repair.
- **External editors.** Create a working copy. After editing in another app, compare against the version it started from. Review overlapping changes and save the combined files in Formalith.
- **Coauthors.** Use a clean project export, a local Git repository or an Overleaf project with Git access. Compare first, reconcile incoming files, then select the paths to publish. Confirm deletions individually. The exchange sends manuscript files only. Edits to those files can affect tracked changes and comments in the destination.

## Move work between Macs

Create the workspace in Google Drive for desktop and keep its whole folder available offline on each Mac. On the second Mac, choose **Open Workspace** and select the same folder containing `workspace.json`. Tools, credentials, layout preferences and the disposable search index belong to each device.

During a partial transfer, Formalith can open the last complete revision. **Review → Check folder** shows missing files and unresolved versions. Independent changes merge automatically. On an overlap, compare both versions and save a resolution. Keep private backups separate from exports. Even a backup for one goal can include linked records and older conversations.

On [iPhone or iPad](../Mobile/README.md), import a complete copy from Files. Merge and export explicitly when moving between devices.

## Inspect a workspace from Terminal

With `~/.local/bin` on your path, try this in a fresh folder.

~~~sh
desk="$(mktemp -d)/Algebra"
formalith --workspace "$desk" init
formalith --workspace "$desk" new goal "When do the cosets form a group?"
formalith --workspace "$desk" doctor
formalith --gui "$desk"
~~~

In another terminal use the same folder with `observe`, `list`, `context GOAL_ID` or `history RECORD_ID`. A running app handles commands for its folder even after you close the window. Pass `--instance UUID` to address that specific writer. Changes use the revision you inspected as `--base`. Reuse an `--operation UUID` with the same request when retrying. Run `formalith --help` for syntax.
