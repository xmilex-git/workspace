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
