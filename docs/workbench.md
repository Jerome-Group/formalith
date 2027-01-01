# At the workbench

Start a workspace in an empty folder. Formalith keeps an editable record of each goal, the material you used, and what you worked out. A goal can be as small as one missing implication. A source or a concept can serve several goals.

## Set up on Mac

Follow the [install steps](../README.md#install-on-mac). The installer builds a locally signed app in `~/Applications` and links `formalith` in `~/.local/bin`. Set `FORMALITH_APPS` or `FORMALITH_BIN` to choose different directories. To try the app without installing it, run `bin/build release` and open `dist/Formalith.app`.

In **Settings → Local tools**, point Formalith to existing tools or install just what you need. The complete set of Python, Jupyter, SageMath, TeX, Lean and Mathlib needs about 16 GB plus download space. Run only code you trust. It can access your files and the network.

Reading, notes and the worked example work offline. For tutoring, [install the Codex CLI](https://developers.openai.com/codex/cli/), run `codex` and sign in with ChatGPT. Check **Settings → Chat & models**. An optional API key stays in Keychain and uses separate billing. A failed sign-in never switches accounts or billing routes automatically.

## Start on the dashboard

A **subject** groups work by topic. Nest *Group theory* under *Algebra* as a subfield. A **goal** is a question or project with steps, such as *When can we multiply cosets?* Start it on its own or file it under several subjects. A shared source keeps one history wherever you use it.

Resume the current step, pick another goal or reopen your last document. The next actions use work already in the folder. Expand a subject to see what’s there. Use **New chat** for a separate discussion or **Ask workspace** to organize the collection.

## Arrange your desk

Press Escape, use the close button or click outside a sheet to return to your work. If a form asks whether to discard edits, choose **Keep editing** to resume.

The window starts in native full screen. In **Settings → Window & PDF**, choose how the navigator and inspector should behave. Drag a divider to resize a pane. Formalith keeps these choices separately for each goal and width range on this Mac. **Use Automatic Layout** restores the defaults for that range.

| Available width | Reading a paper or note | Manuscript with PDF, or two documents |
| --- | --- | --- |
| 1168 pt | Narrow navigation rail and inspector | Rail, inspector hidden |
| 1312 or 1496 pt | Rail and inspector | Rail and inspector |
| 1728 pt | 223 pt navigator and 435 pt inspector | 46 pt rail and 435 pt inspector |
| 2056 pt | 236 pt navigator and 479 pt inspector | Same |
| 2560 pt | 258 pt navigator and 556 pt inspector | Same |

The dashboard, settings, and chat views use their own defaults. A temporary reference pane keeps the original in view. It can hide the inspector until you close the reference. Pin a paper beside a note to follow the source while you write. Switch between side by side and stacked, then swap the order if you prefer to read on the right. The default sizes are 12 pt for the interface, 13 pt for code and chat, and 14 pt for notes.

PDFs show one page across at every width. Use the percentage menu for a different fit or to return to **Automatic** after zooming. Hover over a linked lemma in a generated paper to preview the statement. Click to jump, then choose **Back in PDF** to return. **Settings → Window & PDF → Source PDFs** changes the default on this Mac.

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

Import a PDF or a text reading on Mac, iPad or iPhone. Markdown, text, TeX, Typst and reStructuredText sources keep their original files. Select a passage to ask about it. A citation to a text file opens its saved version.

1. Choose **New chat** on the dashboard. Try “Use the chapter I have open. Create a goal and a plan in the author's order. Explain the first definition with a numerical example and save one exercise.” You can also create a goal by hand. Add notation and open questions when they matter.
2. Import a paper, lecture notes or a book. Check the edition, pages and section boundaries. Put the relevant readings in your path. Give each lecture, tutorial or exam paper its own course step and chat. A step can list several assigned sections. Continuing a lesson stops at the last assigned page, even when a book runs on into exercises.
3. Select text or draw around a diagram. Open the selection menu. Use **Why?** and **Ask here** for a short answer, choose an existing chat to prepare a question, or choose **Linked chat** to branch. Keep the answer as an annotation if useful. Selecting by itself leaves your draft alone.
4. Choose **Teach** to follow the author's order. Try “Why do we introduce this object?” or “Show me where the second equality uses normality.” Choose **Hint** to leave the next step to you. A margin answer keeps the question and a link to the exchange. Reopen a settled question to continue it.
   On your Mac, open the goal’s **Path**, choose **Edit step** from the step menu and select **Add reading**. Give the section a title and enter PDF page numbers. Set **Stop before** if an exercise set starts on the last page. From the course outline on any device, expand **Reading list**. Select a title to open its source or **Study** for an editable question on the first pages still to discuss. **Review** starts again at the beginning. Only answered lessons with whole page images count toward the page tally.
5. Collect the useful passages, exchanges and computations in a study note. Keep a shared definition in a concept note. When another problem uses the same letter differently, attach that interpretation to the other goal.
6. Revise the next reading when you discover a gap. Keep earlier work and mark what is still unclear. Exercises record attempts and the help you used. Reading a solution and reproducing it independently are different events.

Choose **Page actions → Study a page range** to prepare a question with up to four full page images. Expand the range to check its contents before sending. **Continue with** offers the following pages in the same edition. It never sends the next question automatically.

Hover over a linked result to read its exact statement. If the paragraph already quotes it, the popover gives the source and offers **Compare original** or **Open beside**. Follow a citation to its original edition, page, block or declaration. On a scan, transcribe a page and correct the text while keeping the original image. If a fraction, bound or diagram is unclear, choose **Page actions → Ask with page image**. Check the page before sending. This attaches the entire visible PDF page, including its margins. When the printed page differs from the PDF index, check both. Two sections can share a page. A choice of destinations means Formalith needs your help identifying the passage. An earlier version stays available when the current text changes.

## Follow a goal on the roadmap

From **Dashboard**, open **Roadmap** to see the current goal, its steps, and the work that supports them. Choose **All links** to see the broader graph. Use ⌥⌘M to explore connections around any open item. Select a node to explore its neighbours. Use **Open** to read the work, the trail to move up and ⌘[ to return. Inspect the connection to see its reason. A tentative link suggests a possible connection. A required premise can trigger review when it changes. Raising importance for a goal also raises the item's priority when assembling context.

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

Choose **Ask workspace** for an ongoing conversation about this workspace. Ask the agent to sort unfiled notes, label reading steps, or create a subfield and a plan. It can look up the whole collection in batches under full access. Your exclusions still apply. A short display label preserves the original title.

With **Link workspace**, review up to 40 active subject and goal titles from each of up to three other workspaces. Only those outlines go with the next message. They remain in the saved request. The agent can edit only the current workspace.

Try “Turn off the sketch grid on this Mac.” Review the old and new values. Approving changes the setting across workspaces on this Mac. You control credentials, permissions, and billing directly.

Use one message for a combined request such as “Teach this and formalize the statement in Lean.” The mode is a preference. Return or ⌘Return sends and ⇧Return adds a line. Scroll up to read while an answer arrives. Pausing follow lets generation continue. **Stop** cancels work. Elapsed time includes waits for your approval. Active time excludes them.

**Full access** is the initial default for the open workspace. The current material and goal have priority. Open **Context** to inspect the passages and exclusions. You can attach one record or bring a single exchange into a fresh chat. Choose **Scoped** for a single request or set the device default in **Settings → Chat & models**. The next request returns to that default. Public literature lookup requires a separate choice. Running code needs permission and can use your Mac account's file and network access.

Authorized edits and study drafts save automatically. **Settings → Chat & models** has separate review options for edits and guided drafts. Follow **Review** under a reply. Accept the parent subject or plan first. For a new plan you can file the starting chat with it. **Accepted** opens the saved revision. An outdated proposal cannot replace a later edit. Use history to inspect or reverse a change.

## Sketch or dictate a question

Choose the pen in the composer. Draw or highlight, then choose **Attach**. The editable page stays in Notes with its revision history. Reopen it to make a correction. The default ink follows light and dark appearance. A question uses the attached image, so check the page before sending.

Use the microphone for live dictation or choose **Transcribe audio file**. Allow microphone or speech access when prompted. A language download may be required. Audio stays on the device. Compare **Original** and **Cleaned**, edit the text and choose **Insert**. This adds to the draft without sending. Cleanup trims spacing, removes a few isolated fillers and breaks long passages into paragraphs. On supported English devices, Apple’s on-device model can suggest sentence boundaries. Formalith rejects changes to the word sequence. Check names, signs and notation against what you said.

**Settings → Learning** controls reference previews, follow-ups, Tab drafts, the sketch grid and cleanup.

## Models, suggestions and cost

In **Settings → Chat & models**, refresh the model list or reset your choices. Choose **Light** for Luna at max effort, **Balanced** for Sol at medium effort (the default), or **Deep** for Astra at medium effort. Check the model and effort beside the draft. Simple filing and settings requests can use Luna at low effort across profiles. Compare [measured costs and examples](usage.md). A chat choice overrides the project, then goal, then device default. Reset a choice to inherit again. Inspect **Run**, **Context**, **Actions** and **Requests** after a reply to check what ran. Keep receipts private. They can include selected text and images.

Choose one of three follow-up questions under an answer or press Tab to insert the suggested draft. Both leave you in control of sending. Formalith fills missing suggestions locally. **Refine next questions with Luna** can send short excerpts of your question and a longer reply to Codex once. Hints, workspace chat and the API route skip this step. Optional completion while typing can send your draft, mode and up to two titles after a pause.

In a source editor, Tab accepts a visible local completion. Escape dismisses it. In LaTeX, try `\begin{theor`, a label after `\ref{` or a bibliography key after `\cite{`. In a notebook, the suggestion belongs to the current cell. Use ⌥⌘Return for additional help. If local matching cannot finish it, the editor can send the surrounding text to the selected provider. Codex defaults to Luna at low effort. Automatic requests need both **Settings → Text & editor** and trust for that document. API suggestions and an explicit `predict --refine` on the API route can incur charges.

Click a token count or open **Usage**. Choose the last 24 hours, 7, 30 or 90 days. Compare **Cost** or **Tokens** by model or day. **Limits** shows the allowances your account reports. Check the chat, project, goal, subfield, subject or workspace. The same request can belong to several groups. A workspace counts it once. A reply includes model rounds surrounding tools. Cached reads and writes are part of input, and reasoning is part of output. A partial total can omit unreported tokens. Device records such as background suggestions can make a Mac total higher than a mobile copy.

The US dollar figure estimates the [standard API equivalent](https://developers.openai.com/api/docs/pricing) at the date shown. It assumes 30-minute cache writes and prices a total with no split as uncached input. Unknown rates stay unpriced. Totals use unrounded values. A positive estimate below one cent displays as **< US$0.01**. Check your account for actual charges. Chat shows the remaining Codex allowance and reset time when reported.

## Compute, formalize and write

Choose a starter when creating a project or adding a source file. Examples include induction in Lean, a linear system in Python, a finite field in SageMath and a sequence in a notebook. **Blank** for a manuscript still supplies a title, author and document body.

- **Calculator.** Fractions, whole powers and counting problems such as “52 choose 5” run on your device. For symbolic work, type or dictate “Integrate x squared from 0 to 1.” Check the proposed expression and edit it before **Calculate** runs SymPy. For a picture or a question the local parser cannot read, **Interpret** sends the image or question to the model shown. This produces an editable expression. Inspect the answer in Results or keep it in a note.
- **Computation.** Develop a calculation into Python or a notebook. Use SageMath for algebra. Keep input files with the project and compare outputs, plots and engine versions between runs. A portable bundle includes inputs by default. Inspect the file list before sharing.
- **Lean.** Start with the example theorem. Inspect goals at the cursor. Choose the declaration and supply its intended type. Check the file and inspect diagnostics, assumptions and the statement comparison. Revisit the informal claim alongside the exact checked revision. A successful check of a weaker type leaves the stronger claim open.
- **LaTeX.** Select **Formalith research paper** for the A4 template used for generated manuscripts and note handouts. The TeX installer also checks the AMS article, Elsevier preprint and IEEE journal starters. For an existing project choose the entry file. **Auto-compile LaTeX** is on by default for the active manuscript on Mac. Turn it off in the editor or **Settings → Text & editor** for manual builds. Label a lemma with `\label{lem:fibres}` and refer to it with `\namedref{Lemma}{lem:fibres}` in the template. Edit a subfile, insert a citation from the library and build the PDF. Use SyncTeX to move between source and output. If a build fails, the last successful PDF still belongs to its earlier inputs. Inspect the log before requesting a repair.
- **Handouts.** Choose **Note actions → Build PDF handout**. Use **Source** to revisit the saved note. The [sample PDF](../Resources/Examples/Orbit.pdf) shows the title, abstract, linked contents and numbered results. In a generated project edit `sections/abstract.tex`, `sections/introduction.tex` and `preamble.tex`. Insert library citations to build the references section.
- **External editors.** Create a working copy. After editing in another app, compare against the version it started from. Review overlapping changes and save the combined files in Formalith.
- **Coauthors.** Use a clean project export, a local Git repository or an Overleaf project with Git access. Compare first, reconcile incoming files, then select the paths to publish. Confirm deletions individually. The exchange sends manuscript files only. Edits to those files can affect tracked changes and comments in the destination.

## Work from another device

Keep one Mac as the host. It owns the workspace, runs tools and serves the devices you pair. No GitHub account or sync folder is required.

1. Open the workspace on the host. Choose **File → Connect Devices → Host on this Mac**. Choose **Share this workspace and pair**. If you already share other workspaces, first add the current one to **Shared workspaces**, then choose **Pair a device**.
2. Keep both devices on the same local network. On a second Mac, choose **Connect to a Mac** and paste the code. On [iPhone or iPad](../Mobile/README.md#connect-to-your-mac), scan the QR code or paste it. The invitation expires after five minutes, one use or closing the panel.
3. Choose the workspace to open it. A device keeps the workspaces you open available offline. Select **Create workspace** in the host list to make a new one on the main Mac. Find its folder from the hosting panel.

Pair only devices you trust. Each has access to every workspace in the shared list, including saved conversations, files and older revisions. **Use this Mac’s Codex and math tools** lets them spend your Codex allowance, compile papers and request code runs. Review and approve code on the host Mac. Pause hosting or remove a device to stop access. Already downloaded copies remain on that device.

### When the host sleeps

Read, edit and save in the local copy. After reconnecting, changes travel both ways. Completed replies sync as records. A saved question stays unsent until you choose **Send**. A mobile device with its own [ChatGPT connection](../Mobile/README.md#ask-without-your-mac) can still ask questions over the internet.

The host's access and review settings govern conflicting versions. With **Full access**, Formalith combines compatible edits. If two edits disagree, it keeps the host version active and preserves both versions for comparison. If two devices answered the same saved question, look in Chats for **Another answer**. Its link opens the other version with its original usage record. With **Scoped** access or edit review, choose the outcome in **Review**. Older revisions remain available. Editing a different note normally needs no intervention.

### Use a shared folder instead

For file-based exchange, keep the entire workspace available offline in the sync folder on both Macs. Open the folder containing `workspace.json`. On mobile, [link a matching copy in Files](../Mobile/README.md#move-work-between-devices). Tools, credentials and the disposable search index stay local.

An incomplete transfer can leave you on the last complete revision. **Review → Check folder** shows missing files and unresolved versions. Compare overlapping changes and save a resolution. Optional conflict assistance sends the relevant text and title for help. Keep private backups separate from exports. Even a backup of a single goal can contain linked records and earlier conversations.

## Inspect a workspace from Terminal

With `~/.local/bin` on your path, try this in a fresh folder.

~~~sh
desk="$(mktemp -d)/Algebra"
formalith --workspace "$desk" init
formalith --workspace "$desk" new goal "When do the cosets form a group?"
formalith --workspace "$desk" new manuscript "Multiplying cosets" --template formalith
formalith --workspace "$desk" new lean "An induction" --template induction
formalith --workspace "$desk" interpret "integrate x^2 from 0 to 1"
formalith --workspace "$desk" doctor
formalith --gui "$desk"
~~~

For a visual question, use `formalith --workspace "$desk" ask new "How were these bounds chosen?" --source ID --page 2 --page-image` after importing a PDF. Replace `ID` with the record from `list`. Add `--through 3` if the question continues on page 3. Up to four consecutive pages go to the selected tutor as images. This uses your provider allowance.

In another terminal use the same folder with `observe`, `list`, `context GOAL_ID` or `history RECORD_ID`. A running app handles commands for its folder even after you close the window. Pass `--instance UUID` to address that specific writer. Changes use the revision you inspected as `--base`. Reuse an `--operation UUID` with the same request when retrying. Run `formalith --help` for syntax.
