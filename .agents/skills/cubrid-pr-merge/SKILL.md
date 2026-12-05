---
name: cubrid-pr-merge
description: Merge one CUBRID engine PR (or a standalone TC PR) unattended — hourly CI watch, failure triage, temporary exclusion, squash merge, Jira Resolved.
disable-model-invocation: true
---

# CUBRID PR merge

Input: one `CUBRID/cubrid` PR number or URL (engine merge **+ Jira Resolved**), or one TC PR URL (**merge only**, Jira untouched). One PR per invocation.

**The invocation is the approval.** The user has read the PR; every step below runs without a question: TEMP commits and reverts on the bot branches, `/run all` and `/run rerun` comments, TC PR close/merge, resolving review threads, the squash merge, Jira reassignment and transitions. The only stops are the four in [Stops](#stops). Report in Korean.

Terms (GLOSSARY): **bot branch** = `tc/pr-<N>` in `cubrid-testcases` (sql, medium) and `cubrid-testcases-private-ex` (shell); **flake**, **always-failing case**, **sync mismatch**, **temporary exclusion**. Why a green under exclusion counts: ADR 0076.

## State

Keep the PR's state in auto-memory `pr<N>-merge-state.md`: engine head sha, current run id, rerun count, each failed case with its verdict and evidence, each TEMP commit sha and its revert sha. Every wake-up starts by reading it and `gh pr view <N> -R CUBRID/cubrid --json state,headRefOid,mergeStateStatus`; a merged or closed PR ends the loop.

## 1. Loop: get CI green

Each pass:

0. **Conflict with develop** (`mergeStateStatus: DIRTY`) → bring develop in through `cubrid-pr-sync` (its Overlap path: local merges in the PR's worktree, intent check, `-fsyntax-only` of the changed TUs), push, and post `/run all`: the old green belongs to the old head. (P1) A worktree with a merge already in progress is someone else's work — read `git status` there first.
1. **Run for the current head.** `gh pr checks <N> -R CUBRID/cubrid`. When no gha-ci run covers the current engine head, post `gh pr comment <N> -R CUBRID/cubrid --body '/run all'`. A comment-triggered run's `headSha` can differ from what it tested: read the `resolved: ... sha=` lines of its `gate`/`plan` job log.
2. **Still running** → `ScheduleWakeup` 2700 s with the prompt `/cubrid-pr-merge <N>`, start the background watcher, and end the turn. A wait on CI is a `ScheduleWakeup` of 2700 s, never 3600 s, plus a `run_in_background` script that polls `gh pr checks` and exits when no `gha-ci: test_*` check is pending: the harness compacts an idle session about 55 minutes after its last turn, and a wake-up due after that compaction did not fire. (P7)
3. **Finished with failures in `test_sql`, `test_medium` or `test_shell`** → read `http://192.168.1.48:30080/runs/<run id>/<suite>/collect/failed.list`, [triage](#triage) every case, act, then post one `/run rerun <run id>` for the whole pass and go to 2. After a `/run rerun`, the background watcher waits for the `gha-ci: test_*` checks to point at a run id other than the one just rerun and then for none to be pending: the checks keep the old run's result until the rerun's plan reports, so a watcher that only waits for "none pending" exits at once. (P9)
4. **Required checks green** (`gh pr checks <N> --required`; `Check TC PRs` aside) → first confirm what a rerun tested: a `/run rerun` reports under a new run id (the URL in `gh pr checks`), and its `<suite>/plan/split.meta` must show this head's `sha`, the bot branch tip in `tc_sha`, and `rerun_failed=` the earlier failure count; `plan/cases.list` names the cases it ran. (P4) Then step 2 of the procedure below. Other failing checks: `Check TC PRs` is handled in step 2; a non-required failure (`ci/circleci: download-build` is infrastructure) goes into the final report.

### Triage

Every failed case gets exactly one verdict, proven in this order — cheapest evidence first:

| Verdict | Evidence | Action |
|---|---|---|
| **always-failing case** | the case is in `failed.list` of every finished full shell/sql run of unrelated PRs since it appeared (at least 5 runs, N of N) and its engine commit is an ancestor of this head (P2); or it fails on the develop archive build with TC develop (`just ctp <suite> <case dirs>`, `BUILD=` the unpacked `builds/develop/<sha>/debug`, `TC_REF=develop`) | temporary exclusion |
| **sync mismatch** | the case (or its answer) came to TC develop with another PR whose engine commit is missing from this PR's head, or the reverse — the squash commit messages on both develops carry the CBRD key: `git log origin/develop -- <case path>` in the TC repo, then `git merge-base --is-ancestor <engine commit of that key> <engine head>` | temporary exclusion |
| **flake** | the same case in `failed.list` of some, not all, unrelated PRs' runs or a develop dispatch | first failure: plain `/run rerun`; the same case failing again: temporary exclusion |
| **suspected flake** | the case fails in no other run, and it exercises nothing the PR's diff can reach (a broker parameter case against a parallel scan fix) — read the failing check in the shard's `feedback.log` (P3) | plain `/run rerun`; passing on the same head proves the flake, failing again is engine-caused |
| **engine-caused** | passes on the develop build with the same TC ref and fails on the PR head — and the default whenever none of the above is proven | **stop** |

Other runs are read from the artifact server: the index `http://192.168.1.48:30080/runs/` lists run ids (take the newest ~120), `<id>/<suite>/collect/failed.list` and `verdict` exist only for finished runs (`curl -sf`, a 404 is a running run), and `<id>/<suite>/plan/split.meta` names the run's `sha`, `tc_branch` and `total` (a full run has thousands; a rerun a handful). One shard's log is `<id>/<suite>/shard/<nn>/artifacts/feedback.log`.

A failed shell case with a core is judged by the core's stack before by how rarely it fails: the `CORE ANALYZER` block of `<suite>/shard/<nn>/artifacts/feedback.log` carries its `SUMMARY` line and frames, and a frame in a function the PR changed makes it engine-caused even when the case failed in 1 of 50 runs. (P6)

A case that fails in most but not all runs of other PRs is checked for a sync mismatch before it is called a flake: `git log origin/develop -3 -- <case dir>` in the TC repo names the PR that last touched the case or its answers, and when that key's engine PR is still open (`gh pr list -R CUBRID/cubrid --search "<CBRD key> in:title" --state all`) the case fails on every branch that took the TC commit and passes on the branches that have not, so the run counts alone read as a flake. (P8)

A failure that appears only in a one-shard `/run rerun` (it inherits state from the directories run ahead of it there) is not a flake's second failure and gets no exclusion: post `/run sql sql_by_cci` instead (cubrid-pr-sync P9).

A verdict without its evidence line in the state file is not a verdict.

### Temporary exclusion

In a worktree of the bot branch (`~/dev/cubrid-tc-worktree/`, `~/dev/cubrid-tc-ex-worktree/`; add one for `tc/pr-<N>` rather than checking out in a peer's):

1. One commit per pass that deletes the excluded case files (case, answer, and for shell the case directory), titled `[TEMP, revert before merge] exclude <n> cases for CI`, body = one line per case with its verdict. Push to `origin` (fast-forward).
2. Record the sha, post `/run rerun <run id>`.
3. Never a three-repo develop sync here: a moved engine head costs a `/run all`.

## 2. Procedure once CI is green

1. **Review.** One APPROVED review from anyone is enough (`gh api --paginate repos/CUBRID/cubrid/pulls/<N>/reviews`). Commits after the approval and re-requested reviewers do not block; list them in the final report. No approval → stop.
2. **Revert every TEMP commit** with `git revert --no-edit <sha>` (newest first) and push; no force-push. The engine checks stay as they are: the green under exclusion is the merge evidence.
3. **TC PRs** (`gh pr view <n> -R CUBRID/<tc-repo> --json state,isDraft,changedFiles,headRefOid,mergeStateStatus`), each of the two:
   - **0 changed files** (init commit only, or TEMP + revert): re-read `state,changedFiles,headRefOid` right before, close with the comment `No TC changes needed for CUBRID/cubrid#<N>.`, confirm `CLOSED`.
   - **changed files**: part of the change set, approved with the engine PR. `gh pr ready` if draft, squash-merge with a message that says `Related engine PR: CUBRID/cubrid#<N>` — never `Fixes`/`Closes`/`Resolves`, which would close the engine PR. Right after, confirm the engine PR is still OPEN at the expected head; a closed engine PR is a stop.
   - Then re-run the failed `Check TC PRs` gate, one at a time (`gh run rerun <run id> -R CUBRID/cubrid --failed`, `gh run watch ... --exit-status`); when both `github-checks / Check TC PRs` and `TC Merge Gate / Check TC PRs` are required, both must pass. A stale gate result pinned to the head, or a rerun queued with 0 jobs, is a stop: no admin merge, no check manipulation.
4. **Squash message** into `.git_ignored_dir/scratch/pr<N>-squash.txt`:
   - Subject: the PR title unchanged + ` (#<N>)`.
   - Body: English plain text, no markdown or backticks —

     ```
     http://jira.cubrid.org/browse/CBRD-XXXXX

     Purpose
     ...

     Implementation
     <file name per line, files sharing one explanation in one block>
     ...

     Remarks
     ...
     ```

     Translate the Korean PR body, add what later commits changed, turn flow diagrams into Purpose prose, end Remarks with the TC paths when a TC PR added cases. Test history (exclusions) stays out of it.
5. **Merge.** `gh pr merge <N> -R CUBRID/cubrid --squash --match-head-commit <headOid> --subject "..." --body-file <file>`, then `gh api repos/CUBRID/cubrid/commits/<mergeOid>`.
   - BLOCKED with green checks: `gh api -X PUT repos/CUBRID/cubrid/pulls/<N>/merge -f sha=<head> -f merge_method=squash` names the reason. `All comments must be resolved` → resolve every open review thread (GraphQL `resolveReviewThread`) and merge.
6. **Exclusion comment.** When anything was excluded, post one Korean comment on the engine PR right after the merge: per case its path, verdict, the reason with the evidence run URL, the TEMP and revert shas.
7. **Jira.** For every CBRD key the PR body says it fixes:

   ```bash
   bash .agents/skills/cubrid-pr-merge/scripts/jira-resolve.sh <CBRD-KEY> <Required|"Not Required"> [fix version]
   ```

   QA Scenario is `Required` when a TC PR of this engine PR merged with changes, `Not Required` when both were closed empty. Fix version defaults to `guava`. The script reassigns the issue to the user whoever holds it, walks (Start Develop →) Accept the fix → Check in fix, verifies every step by reading the status back, and leaves an already-resolved issue alone. The script's `before:` line shows the QA Scenario the issue carried; when it differs from the computed one, the computed one is written and the final report says what it replaced. (P5) A standalone TC PR merge skips this step.
8. **Close the state**: delete `pr<N>-merge-state.md` and its `MEMORY.md` line.
9. **Final report** (Korean): merge commit, each Jira's final line from the script, excluded cases with verdicts, resolved threads, commits after approval, non-required CI failures.

## Stops

Stop the loop, change nothing more, and report with the evidence:

- **engine-caused** failure — add a recommended engine fix; this skill does not edit engine code.
- A case still failing after its exclusion, or a fourth `/run rerun` on one head.
- CI green with no approval.
- A blocker this skill may not work around: stale `Check TC PRs` gate, engine PR closed by accident, a Jira transition or allowed value that is missing.
