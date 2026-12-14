# ADR 0076: A CI green under temporary exclusion is merge evidence

Date: 2026-12-03
Status: Accepted

An engine PR's `test_sql` / `test_medium` / `test_shell` can fail on cases the PR did not break: a flake, an always-failing case, or a sync mismatch between the engine head and the bot branch. `cubrid-pr-merge` deletes such cases on the bot branch in a "[TEMP, revert before merge]" commit, passes CI with `/run rerun`, reverts the commit, and merges without running CI again; the excluded cases and the reason for each are posted on the engine PR after the merge.

## Considered options

- **Re-pass on the final input after the revert** (the rule of the earlier Hermes `cubrid-pr-merge-and-resolve` procedure): rejected, because the reverted cases fail again for the same non-PR reason and the PR could never merge.
- **Three-repo develop sync, then `/run all`**: rejected, it costs 2-4 hours per attempt and does not cure flakes or always-failing cases.

## Consequences

- A case is excluded only with recorded evidence of one of the three verdicts; an unproven failure counts as engine-caused and stops the merge.
- Invoking the skill is the user's approval for every step (TEMP commits, reruns, TC PR close/merge, resolving review threads, the squash merge, Jira reassignment and transitions); it is user-invoked only (`disable-model-invocation`).

## Update (2026-12-14, ADR 0093)

The decision stands: a green under temporary exclusion is merge evidence, and the TEMP commits are reverted right before the merge with no CI after them. What changed is the order around it: once gha-ci tests every `/run` merged with develop (CUBRIDQA-1741), the three-repo sync is no longer the rejected alternative above but a step before the exclusion — the TEMP commit goes onto `tc/pr-<N>` after `cubrid-pr-sync`, followed by `/run rerun <id>` when the sync left the engine head where it was and `/run all` when it moved it. Once the bot merges TC PRs (CUBRIDQA-1742), `cubrid-pr-merge` no longer closes or merges TC PRs: the invocation approves TEMP commits and reverts, syncs and `/run` comments, resolving review threads, the squash merge of the engine PR, and the Jira steps.
