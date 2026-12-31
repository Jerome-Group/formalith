# What does a lesson cost?

Open **Usage** on the Mac to inspect a specific lesson, goal or workspace. **Limits** shows the allowance your account reports. **Cost** estimates the standard API price of the recorded tokens. A subscription request can show a cost here even when it adds nothing to your bill.

[Estimate your own study week](https://jerome-group.github.io/formalith/usage.html) · [How to choose a model](workbench.md#models-suggestions-and-cost)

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

For a personal estimate, note how much remains before and after a batch of similar questions on one profile. Avoid other account activity or a reset during the sample. If 12 comparable questions used 4 percentage points, a whole window would support roughly 300 at that pace. With 60% left, that would leave about 180. This example is illustrative. Repeat for each window and profile. The [estimator](https://jerome-group.github.io/formalith/usage.html) runs entirely in your browser.

[Reproduce a synthetic routing check](../Verification/Journeys.md) · [Return to Formalith](../README.md)
