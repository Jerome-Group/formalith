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

1. Choose **Ask**. Try “Use the chapter I have open. Create a goal and a plan in the author's order. Explain the first definition with a numerical example and save one exercise.” You can also create a goal by hand. Add notation and open questions when they matter.
2. Import a paper, lecture notes or a book. Check the edition, pages and section boundaries. Put the relevant readings in your path. Group a lecture with a textbook section to use both in one sitting.
3. Select text or draw around a diagram. Open the selection menu. Use **Why?** and **Ask here** for a short answer, choose an existing chat to prepare a question, or choose **Linked chat** to branch. Keep the answer as an annotation if useful. Selecting by itself leaves your draft alone.
4. Choose **Teach** to follow the author's order. Try “Why do we introduce this object?” or “Show me where the second equality uses normality.” Choose **Hint** to leave the next step to you. A margin answer keeps the question and a link to the exchange. Reopen a settled question to continue it.
5. Collect the useful passages, exchanges and computations in a study note. Keep a shared definition in a concept note. When another problem uses the same letter differently, attach that interpretation to the other goal.
6. Revise the next reading when you discover a gap. Keep earlier work and mark what is still unclear. Exercises record attempts and the help you used. Reading a solution and reproducing it independently are different events.

Follow a citation in the reply to its original edition, page, block or declaration. On a scan, transcribe a page and correct the text while keeping the original image. When the printed page differs from the PDF index, check both. Two sections can share a page. A choice of destinations means Formalith needs your help identifying the passage. An earlier version stays available when the current text changes.

## Explore the attention map

Open **Attention map** from the workspace, a goal or a document. Select a node to explore its neighbours. Use **Open** to read the work, the trail to move up and ⌘[ to return. Inspect the connection to see its reason. A tentative link suggests a possible connection. A required premise can trigger review when it changes. Raising importance for a goal also raises the item's priority when assembling context.

Drag a node to place it and the background to pan. Use zoom, fit or **Reset positions** to change the view. Positions stay on this device. The arrow keys move focus, Return explores, ⌘Return opens, P toggles a pin and Escape returns focus to the centre.

## Check a claim after an assumption changes

In the worked example, replacing representatives gives

$$
(ah)(bk) = ab\,(b^{-1}hb)\,k.
$$

The argument needs the conjugate to belong to $H$. Knowing that $H$ is normal in $K$ justifies this when $b$ belongs to $K$. To conclude it for every $b$ in $G$, the draft needs more evidence.

Open **Review → Needs review**. Compare the exact premise the author used with the current one. Record the missing case with **Record gap**, or give the reason the step still holds and **Accept with evidence**. Dependent steps show which earlier review they need. A tentative connection on the map has a different role. It suggests something to investigate.

When a source changes edition, review the cited pages alongside their originals. Keep the old edition or choose a new location with your reason. The earlier quotation, page and annotation remain available. Matching a page does not settle a proof obligation.

## Direct the agent

Use one message for a combined request such as “Teach this and formalize the statement in Lean.” The mode is a preference. Return or ⌘Return sends and ⇧Return adds a line. Scroll up to read while an answer arrives. Pausing follow lets generation continue. **Stop** cancels work. Elapsed time includes waits for your approval. Active time excludes them.

**Full access** is the initial default for the open workspace. The current material and goal have priority. Open **Context** to inspect the passages and exclusions. You can attach one record or bring a single exchange into a fresh chat. Choose **Scoped** for a single request or set the device default in **Settings → Agent**. The next request returns to that default. Public literature lookup requires a separate choice. Running code needs permission and can use your Mac account's file and network access.

Authorized edits and study drafts save automatically. **Settings → Agent** has separate review options for edits and guided drafts. Follow **Review** under a reply. Accept the parent subject or plan first. For a new plan you can file the starting chat with it. **Accepted** opens the saved revision. An outdated proposal cannot replace a later edit. Use history to inspect or reverse a change.

## Models, suggestions and cost

In **Settings → Agent**, refresh the model list or reset your choices. Codex starts with gpt-6.2-sol at medium effort when available. Use the model and effort menus in chat. A chat choice overrides the project, then goal, then device default. Reset a choice to inherit again. Inspect **Run**, **Context**, **Actions** and **Requests** after a reply to check what ran. Keep receipts private. They can include selected text and images.

Chat completions and next steps start locally. Accept one to prepare your draft. Optional Codex refinement sends the draft, mode and up to two titles after a pause. It uses Luna low by default and skips hint prompts. For a writing suggestion, use ⌥⌘Return in an editor. It sends a short excerpt, uses Sol low by default on Codex and requires explicit insertion. Automatic editor suggestions require opting in for the document. Using an API key for writing or explicitly running `predict --refine` with the API selected can incur charges.

Click a token count or open **Usage**. Check the chat, project, goal, subfield, subject or workspace. The same request can belong to several groups. A workspace counts it once. A reply includes model rounds surrounding tools. Cached reads and writes are part of input, and reasoning is part of output. A partial total can omit unreported tokens. Device records such as background suggestions can make a Mac total higher than a mobile copy.

The US dollar figure estimates the [standard API equivalent](https://developers.openai.com/api/docs/pricing) at the date shown. It assumes 30-minute cache writes and prices a total with no split as uncached input. Unknown rates stay unpriced. Totals use unrounded values. A positive estimate below one cent displays as **< US$0.01**. Check your account for actual charges. Chat shows the remaining Codex allowance and reset time when reported.

## Compute, formalize and write

- **Computation.** Try an expression in the calculator, then develop it into Python or a notebook. Use SageMath for algebra. Keep input files with the project and compare outputs, plots and engine versions between runs. A portable bundle includes inputs by default. Inspect the file list before sharing.
- **Lean.** Start with the example theorem. Inspect goals at the cursor. Choose the declaration and supply its intended type. Check the file and inspect diagnostics, assumptions and the statement comparison. Revisit the informal claim alongside the exact checked revision. A successful check of a weaker type leaves the stronger claim open.
- **LaTeX.** Import a project and choose the entry file. Edit a subfile, insert a citation from the library and build the PDF. Use SyncTeX to move between source and output. If a build fails, the last successful PDF still belongs to its earlier inputs. Inspect the log before requesting a repair.
- **External editors.** Create a working copy. After editing in another app, compare against the version it started from. Review overlapping changes and save the combined files in Formalith.
- **Coauthors.** Use a clean project export, a local Git repository or an Overleaf project with Git access. Compare first, reconcile incoming files, then select the paths to publish. Confirm deletions individually. The exchange sends manuscript files only. Edits to those files can affect tracked changes and comments in the destination.

## Move work between Macs

Create the workspace in Google Drive for desktop and keep its whole folder available offline on each Mac. On the second Mac, choose **Open Workspace** and select the same folder containing `workspace.json`. Tools, credentials, layout preferences and the disposable search index belong to each device.

During a partial transfer, Formalith can open the last complete revision. **Review → Check folder** shows missing files and unresolved versions. Independent changes merge automatically. On an overlap, compare both versions and save a resolution. Keep private backups separate from exports. Even a backup for one goal can include linked records and older conversations.

Conflict assistance is off by default. Enabling it in **Settings → Agent** lets you send the conflicting text and title for help. Ask without directions to review a draft. Clear directions can apply a resolution immediately when edit review is off. If a meaning is ambiguous, answer the question first. Compare again if another version arrives.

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
