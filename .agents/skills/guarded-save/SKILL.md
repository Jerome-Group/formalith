---
name: guarded-save
description: Check stale edits, concurrent save or merge decisions, and retry receipts after changes to Vault or its writers.
---

Keep a late edit visible. One operation may publish at most once. Use a private checkout for deliberate changes.

## Run

Point TLA2TOOLS at the release 1.7.4 tla2tools.jar. Use Java 21 and the Swift toolchain from the README. Run `bin/check-save`. Then exercise the installed writer using [verify](../verify/SKILL.md). Inspect the original error and trace on failure. The two controls must fail their named rules. A missing tool, unrelated error, or skipped test fails the run.

## Correspondence

[GuardedSave.tla](../../../Verification/GuardedSave.tla) bounds one record, one prepared operation, one independent arrival, one refresh and one retry. The arrival can occur before capture, before publication or after it. Cancellation stops a prepared request before publication.

| Action | Implementation and observation |
| --- | --- |
| Prepare, Stale, Refresh | [Commands](../../../Sources/Formalith/Mac/Commands.swift) supplies the base. [Vault.write](../../../Sources/Vault/Vault.swift) compares every parent with the scanned heads. The caller rereads after rejection. |
| OtherCopy | A complete peer revision becomes visible to [the graph](../../../Sources/Vault/RevisionGraph.swift) after folder sync or Vault.mergeAvailable. [Device transfers](../../../Sources/Vault/Transfer.swift) validate incoming files in a staging directory before this call. Check pending files separately. The writer sees either side of the arrival. |
| Save | Vault.write holds the file lock across identity, receipt, heads, assets and publication. A peer arriving during publication can leave two heads. |
| Retry, DifferentPayload | The graph looks up the operation before the base check. A mismatch in record, parents, author, assets or bytes fails. |

The model counts publications. Runtime checks also compare returned revisions and exercise the real lock. The model omits crash consistency, transport ordering inside a file copy, additional replicas, payload merging, asset validation and cancellation races once publication begins.

## Maintenance

Last correspondence review at dc3bb4529bcb7c2bac67c641b6fe565f994eab5f. A checkpoint captures the current history for transfer. Incoming competing heads stay pending across refresh and reopen until the host or a reviewer resolves those exact heads. The writer’s lock, base comparison, publication and receipt lookup are unchanged. [Merge assistance](../../../Sources/Formalith/Agent/MergeAssistance.swift) checks captured heads before returning a choice. A direct resolution and an [accepted suggestion](../../../Sources/Formalith/Agent/Changes.swift) still pass the original set to Vault.resolve. The model covers one publication. It omits assistant judgment, saving the proposal's status with the applied revision and filing a chat after a plan.

TLC 2.19 reached 19 distinct states. SkipBase breaks NoLostWork after another copy arrives. RepeatWrite breaks SingleReceipt on retry. In an isolated build, omitting the parent comparison failed testOverlapRequiresResolutionAgainstEveryLiveHead. Publishing again on a matching receipt failed testIdempotentReplayUsesOriginalReceiptBeforeCheckingBase. Restoring the writer passed all 17 Vault tests. [Transfer tests](../../../Tests/VaultTests/TransferTests.swift) exercise incomplete, corrupt and unreferenced data before publication.

After changes, compare the critical section, publication boundary and retry order with the model. Minimize a failing trace in the actual CLI or [VaultTests](../../../Tests/VaultTests/VaultTests.swift) before deciding whether to change the model. Advance the reviewed commit only after the comparison and both positive and negative runs.
