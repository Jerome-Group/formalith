# How much does a study week cost?

**Start with Balanced** for a new topic. Use Light for familiar practice where you can check the result, and Deep for a difficult proof. The percentages below are a rough guide to plan usage. The app shows your account’s reported limits under **Usage → Limits**.

[Visual comparison](https://jerome-group.github.io/formalith/usage.html) · [Model settings](workbench.md#models-suggestions-and-cost) · [Aggregate measurements](../Verification/StudyWorkload.json)

## Plan a term

We mapped one undergraduate calculus course into **48 chats**, one per lecture (12), tutorial (12), midterm (14) and final (10). Working through its assigned readings, lesson pages, questions and solution comparisons gives **485 planned prompts**. One prompt can cover several pages or subparts. A turn is a question and its answer, including any tool calls.

Assume **five similar modules over 15 weeks**. Ask a follow-up on half the prompts, about **243 turns a week** in all. We ran a selection of long chats and projected the rest. The same model and standard speed are assumed throughout each profile.

| Profile | API equivalent per week | Plus week | Pro 100 week | Pro 200 week | Pro 500 week |
| --- | ---: | ---: | ---: | ---: | ---: |
| Light | $0.92 | 2.3% | 0.23% | 0.12% | 0.05% |
| Balanced | $9.21 | 19.7% | 2% | 0.98% | 0.39% |
| Deep | $64.01 | 59.9% | 6% | 3% | 1.2% |

The dollar figure is what the tokens would cost at standard API rates. There is no additional API bill for a turn covered by your ChatGPT plan. The percentages are estimates using [unofficial capacity assumptions](#allowance-assumptions). Other usage shares your allowance.

| Profile | One module without follow-ups | One with follow-ups | All five with follow-ups | Busy five hours | Plus five-hour share |
| --- | ---: | ---: | ---: | ---: | ---: |
| Light | $2.08 | $2.75 | $13.74 | $0.30 | 4.6% |
| Balanced | $20.91 | $27.63 | $138.15 | $2.94 | 37.8% |
| Deep | $149.07 | $192.04 | $960.20 | $18.87 | 106% |

The five-hour example combines the measured 30-turn lecture and 13-turn tutorial with 15 and 7 extra questions respectively. This prices 65 turns directly. A Plus window may run out even when the weekly meter looks comfortable.

### Other workloads

These are alternative weeks across five modules. The last two spread 970 turns per module over the same 15 weeks. Repricing every cached read at full input cost isolates the cache effect. Longer replies, extra tools or retries could cost more still.

| Scenario | Profile | API equivalent | Plus week | Pro 100 week | Pro 200 week | Pro 500 week |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Revision · 300 turns | Light | $0.95 | 2.4% | 0.24% | 0.12% | 0.05% |
| Revision · 300 turns | Balanced | $9.50 | 20.3% | 2% | 1% | 0.41% |
| Revision · 300 turns | Deep | $73.98 | 69.3% | 6.9% | 3.5% | 1.4% |
| Every step · 323 turns | Light | $1.14 | 2.9% | 0.29% | 0.15% | 0.06% |
| Every step · 323 turns | Balanced | $11.45 | 24.5% | 2.4% | 1.2% | 0.49% |
| Every step · 323 turns | Deep | $78.34 | 73.3% | 7.3% | 3.7% | 1.5% |
| Every step, no reuse · 323 turns | Light | $1.80 | 4.6% | 0.46% | 0.23% | 0.09% |
| Every step, no reuse · 323 turns | Balanced | $17.64 | 37.7% | 3.8% | 1.9% | 0.75% |
| Every step, no reuse · 323 turns | Deep | $99.27 | 92.9% | 9.3% | 4.6% | 1.9% |

Revision means one long midterm with solutions and one final per module, asking a follow-up on each of their 22 and 8 base turns.

## What we measured

We used four separate conversations on each profile through the Mac app’s Codex route. We worked through the same 73 prompts in order, then asked three more questions in each chat. The sample emphasizes long materials and multi-part work. The table covers the matched 73 turns before follow-ups.

| Profile | Lecture (30) | Tutorial (13) | Midterm (22) | Final (8) | Total | Model requests | Mean per turn |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Light | $0.20 | $0.04 | $0.09 | $0.02 | $0.34 | 177 | 105.5 s |
| Balanced | $1.91 | $0.40 | $1.00 | $0.16 | $3.47 | 124 | 37.4 s |
| Deep | $11.85 | $3.03 | $8.52 | $1.09 | $24.47 | 130 | 115.4 s |

Light cost the least and made the most model requests. Balanced completed the same work fastest on average. Times include tool use in each completed turn. They exclude failed attempts, time spent reading the reply and time spent writing the next question.

| Profile | Input including reuse | Of which cached | Output incl. reasoning | First 3 per chat, input | Last 3 per chat, input | 12 extra turns |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Light | 3,396,163 | 2,212,075 | 404,373 | 138,351 | 496,883 | $0.03 |
| Balanced | 2,073,238 | 978,119 | 117,891 | 113,574 | 351,002 | $0.31 |
| Deep | 2,133,539 | 1,040,707 | 382,891 | 121,191 | 273,231 | $2.04 |

Later turns can cost more. On Balanced, the first 12 turns took 12 model requests and the last 12 took 23. Their API equivalents were $0.35 and $0.54. The comparison includes different tasks, images and tool calls, so it cannot isolate the cost of history alone. Formalith retrieves relevant earlier work from the current chat. Opening a new lecture does not append the previous lecture to every request.

**Limits of the sample.** The runs span several builds during improvements to source selection, conversation history and tool use. Three Deep attempts timed out without token counts. Each affected question contributes only its successful retry. Failed attempts may have consumed allowance. Another 49 Balanced turns across four chats provided a cross-check and are excluded from the matched comparison. No course material or conversation content is published.

A correct final answer can hide mistakes in the working. A Light tutorial gave the wrong value after setting up an integral correctly. In another tutorial, Balanced dropped a term in one method and subtracted incorrectly in the other. Both methods appeared to agree on the same wrong value. Both chats corrected the steps on review. Recompute important arithmetic and check the cited page.

## Reproducing the estimate

The [forecast](../Verification/StudyCosts.cjs) uses [standard API rates](https://developers.openai.com/api/docs/pricing) in US dollars per million tokens. All measured requests were below the long-context threshold and reported no cache writes.

| Profile | Model and effort | New input | Cache read | Output |
| --- | --- | ---: | ---: | ---: |
| Light | GPT-6 Luna · Max | $0.10 | $0.01 | $0.50 |
| Balanced | GPT-6.2 Sol · Medium | $2.00 | $0.10 | $10.00 |
| Deep | GPT-6.3 Astra · Medium | $8.00 | $0.40 | $40.00 |

1. Subtract cached reads from total input. Multiply the three counts by their respective rates, add and divide by one million. This includes every reported model request in the turn.
2. For each of eight kinds of work, apply the measured average to the planned count. These are 137 lecture prompts, 14 supplements, 93 reading prompts, 79 tutorial questions, 36 solution checks, 48 midterm questions, 18 exam reviews and 60 final questions.
3. Estimate extra questions separately for lectures, tutorials, midterms and finals using the three follow-ups measured after each chat. Use the lecture rate for readings and supplements, tutorial for solution checks and midterm for exam reviews. This is a small sample. It does not reproduce every possible conversation length.
4. Multiply by five and divide by 15 for the average week. Round only for display. Run `node --test Verification/StudyCosts.test.cjs` to compare the published figures with the aggregate data.

## Allowance assumptions

[Plus uses five-hour and weekly windows](https://help.openai.com/en/articles/20001516-managing-usage-with-gpt-6-astra-in-chatgpt-and-codex). [Pro plans share a weekly allowance](https://help.openai.com/en/articles/9793128-about-chatgpt-pro-tiers) across ChatGPT and Codex without a general five-hour cap. Specific features may have their own limits.

OpenAI gives [broad Codex task ranges](https://developers.openai.com/codex/pricing/) without a fixed API-dollar exchange rate for included use. We use [one community comparison](https://www.reddit.com/r/codex/comments/1yj2zmz/astra_63_allowance_measured_its_good_gpt_models/) as an illustrative baseline. It assumes a Plus week equals six five-hour windows and Pro 100, 200 and 500 provide 10×, 20× and 50× as much weekly capacity respectively. **These ratios are unverified.** Do not use them alone to choose a subscription.

| Model | Assumed Plus five hours | Assumed Plus week |
| --- | ---: | ---: |
| Luna | $6.50 | $39.00 |
| Sol | $7.80 | $46.80 |
| Astra | $17.80 | $106.80 |

For example, $9.21 divided by $46.80 gives roughly 19.7% of a Plus week. If your usable capacity is half the assumption, double that share. Prefer the change in your own account meter across a few comparable lessons without a reset or other activity.

## Where the savings came from

- The app handles source targets, previews, most labels, initial follow-ups and common code completions locally. Typing does not require a provider. You can opt into additional suggestions.
- A simple Codex workspace filing or preference request can use Luna at low effort across all three profiles. Tasks that also ask for mathematics stay with the lesson model. The separate API route keeps your configured model.
- On 12 editor prompts, local matching handled seven. Provider calls fell from 11 to five. Total API equivalent fell from $0.000607 to $0.000126 in that run. Suggested code still needs checking.
- On three other problems, asking Sol to outline and Luna to write cost $0.02454 in total versus $0.02033 for Sol alone. A smaller tool list brought the pair down to $0.01538, but the rewrite introduced two incorrect intermediate values. Formalith keeps one model responsible for the lesson.

[Run a synthetic routing check](../Verification/Journeys.md) · [Return to Formalith](../README.md)
