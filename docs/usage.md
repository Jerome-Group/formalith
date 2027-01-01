# What does a lesson cost?

Open **Usage** on the Mac to inspect a specific lesson, goal or workspace. **Limits** shows the allowance your account reports. **Cost** estimates the standard API price of the recorded tokens. A subscription request can show a cost here even when it adds nothing to your bill.

[Study planner](https://jerome-group.github.io/formalith/usage.html) · [How to choose a model](workbench.md#models-suggestions-and-cost)

## Plan a term

Start with two six-turn sessions per module per week. Across five modules that’s 60 requests a week. This example holds the pace steady for 13 weeks. [Change the workload](https://jerome-group.github.io/formalith/usage.html) to try a single module, exam practice or a proof seminar with longer sources.

| Profile | Week, five modules | Term, one module | Term, five modules | Estimated Plus week | Estimated Plus 5h¹ |
| --- | ---: | ---: | ---: | ---: | ---: |
| Light | $0.05 | $0.13 | $0.67 | 0.13% | 0.16% |
| **Balanced** | **$0.57** | **$1.48** | **$7.38** | **1.2%** | **1.5%** |
| Deep | $3.03 | $7.89 | $39.45 | 2.8% | 3.4% |

¹ Two sessions within the busiest five hours. The same activity counts against both Plus windows. All dollar amounts are US API equivalents. These measurements were made on the subscription route and incurred no separate API charge.

### What we measured

We ran the [two study sessions](../Verification/StudySessions.json) on each profile with [this app revision](https://github.com/Jerome-Group/formalith/commit/0d0bd52993bd33c39b5225d555ece7db131f9419) on 1 January 2027. Each started from a short, selected text. We kept the conversation open for an explanation, an example, a follow-up, a hint, a correction and a request to save a note. Each chat produced one revision note. We included the tool rounds and used local suggestions.

| Two sessions | Input | Of which cached | Output | Model rounds | API equivalent |
| --- | ---: | ---: | ---: | ---: | ---: |
| Light | 46,589 | 6,652 | 12,617 | 14 | $0.010369 |
| Balanced | 45,453 | 6,597 | 3,521 | 14 | $0.113582 |
| Deep | 53,920 | 7,657 | 5,842 | 14 | $0.606847 |

The planner averages the two session costs before multiplying. A week contains ten sessions and a term has 26 sessions per module. For each extra reading option, we price the chosen number of new input tokens on **every** question, keeping output and cache reuse unchanged. Selecting 4,000 extra tokens on Balanced takes the example from $0.57 to $1.05 a week. The app may retrieve less than a full page or revisit the same source several times.

To repeat, build the app and run `bin/verify-routing "$app" --live --sessions --profiles light balanced deep --evidence "$folder"` with the executable and a new evidence directory. This uses your Codex allowance for 36 requests. Keep the saved conversations private. The six independent questions below test mathematical quality separately.

### How we estimate the plan share

OpenAI reports allowance remaining and reset times. A percentage has no fixed exchange rate to tokens or dollars. We use a [community comparison by model](https://www.reddit.com/r/codex/comments/1xhhrxs/allowance_table_update_for_gpt_competitors_and/) as an approximate size for each Plus window at standard speed. These **illustrative workloads priced at API rates** carry no promise of a specific OpenAI allowance.

| Plus workload assumption | Five hours | Week |
| --- | ---: | ---: |
| Luna | $6.50 | $39.00 |
| Sol | $7.80 | $46.80 |
| Astra | $17.80 | $106.80 |

On Balanced, dividing $0.568 by $46.80 gives about **1.2% of a Plus week**. Our Pro scenarios divide that share by [reported multiples](https://planyield.dev/best/is-chatgpt-pro-worth-it/) of **10, 20 and 50**. For Pro 100, Pro 200 and Pro 500 respectively, that gives about **0.12%, 0.061% and 0.024%**. The five-hour calculation uses the peak workload only.

The examples cover two short conversations. A long proof, lengthy chat history, large files, images, additional tools, retries, service speed or another app sharing the plan can substantially change the result. [Observed allowance use can vary even for similar token counts](https://github.com/openai/codex/issues/70375). If your own readings differ, use the meter in the planner. Check current limits in your account before choosing a plan.

## Six undergraduate questions

We asked each configuration to teach four problems and correct two attempted proofs or calculations. Each request started with one selected exercise and a 420-word target. There was no conversation history, extra tool call or optional suggestion request. These are totals for all six independent responses in the revised run, measured on 31 December 2026 UTC.

| Profile | Codex configuration | Input | Output¹ | API equivalent | Median wait | Complete² |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Light | GPT-6 Luna, max | 15,712 | 18,659 | $0.01090 | 58.1 s | 4 of 6 |
| **Balanced** | **GPT-6.2 Sol, medium** | **15,712** | **4,149** | **$0.07291** | **16.5 s** | **5 of 6** |
| Deep | GPT-6.3 Astra, medium | 15,704 | 4,342 | $0.29931 | 17.0 s | 6 of 6 |
| Manual comparison | GPT-6.1 Terra, medium | 15,732 | 4,641 | $0.03687 | 18.1 s | 6 of 6 |

1. Output includes reported reasoning. Terra reused 2,176 input tokens from cache. The other three runs reported no cached input. Elapsed time includes the local request and provider response.
2. Each exercise had four mathematical checks covering the conclusion, key steps and requested edge cases. A response had to satisfy all four to count as complete. The set covered group theory, vector calculus, probability and commutative algebra. Solutions were held out. An AI coding assistant reviewed the answers against a rubric. Model labels were hidden during the first three comparisons. The additional Deep run was scored with its label visible.

Use the figures to compare the scale of these particular requests. The examples informed prompt design. Six examples give little information about other topics. Light missed a justification about localization and misidentified a vector space as a field. Balanced lost a factor in a simplification. In an earlier pass with different instructions, Balanced and Deep both passed all six, and one Light request failed with no price reported.

**Balanced** is the default when available. **Light** can cost less even when it takes longer and generates more reasoning. **Deep** gives the hardest work to Astra. Verify important arguments in every mode. A chat, project or goal override can change the lesson model. Check the recorded request after sending.

## Where the savings came from

- The app handles source targets, previews, most labels, initial follow-ups and common code completions locally. Typing does not require a provider. You can opt into additional suggestions.
- A simple Codex workspace filing or preference request can use Luna at low effort across all three profiles. Tasks that also ask for mathematics stay with the lesson model. The separate API route keeps your configured model.
- On 12 editor prompts, local matching handled seven. Provider calls fell from 11 to five. Total API equivalent fell from $0.000607 to $0.000126 in that run. Suggested code still needs checking.
- On three other problems, asking Sol to outline and Luna to write cost $0.02454 in total versus $0.02033 for Sol alone. A smaller tool list brought the pair down to $0.01538, but the rewrite introduced two incorrect intermediate values. Formalith keeps one model responsible for the lesson.

For the study sample, multiply uncached input, cached input and output by their respective [standard rates](https://developers.openai.com/api/docs/pricing), then divide the sum by one million. Balanced used `(15,712 × 2 + 4,149 × 10) / 1,000,000 = US$0.072914`. Long context, additional rounds, tool output, retries, uploads and speed settings can materially change a real session. A missing rate or missing usage leaves a partial estimate.

## How far will my plan go?

For **Plus**, OpenAI estimates **350–3,000** local Luna messages, **17–180** Sol messages or **18–150** Astra messages per five-hour period. Those are broad [Codex message ranges](https://developers.openai.com/codex/pricing/), independent of the six examples above. A long lesson can include several requests. A weekly limit can bind first.

**Pro 100, Pro 200 and Pro 500** use a shared weekly allowance with no general five-hour cap. The amount rises by tier. Some models and features can have their own limits. See [Pro tiers](https://help.openai.com/en/articles/9793128-about-chatgpt-pro-tiers) and [how usage windows work](https://help.openai.com/en/articles/20001516-managing-usage-with-gpt-6-astra-in-chatgpt-and-codex).

For a personal estimate, note how much remains before and after a batch of similar sessions on one profile. Avoid other account activity or a reset during the sample. If 12 comparable sessions used 4 percentage points, a whole window would support roughly 300 at that pace. With 60% left, that would leave about 180. This example is illustrative. Repeat for each window and profile. The [study planner](https://jerome-group.github.io/formalith/usage.html) runs entirely in your browser.

[Reproduce a synthetic routing check](../Verification/Journeys.md) · [Return to Formalith](../README.md)
