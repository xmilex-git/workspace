---
name: ci-test-result-handle
description: Act on a finished gha-ci run of a CUBRID engine PR — on green, report merge readiness; on failures, give every failed case one proven verdict (engine-caused, flake, always-failing, sync mismatch, one-shard rerun artifact), exclude the cases the PR did not break with a TEMP commit on the bot branch, and post the rerun. Use when a PR's CI finished, failed or went green, to triage or classify CI failures ("CI 실패 분류", "CI 결과 처리"), and as the CI step of cubrid-pr-merge and cubrid-pr-sync.
---

# ci-test-result-handle

Input: one `CUBRID/cubrid` PR number or URL. Report in Korean.

Terms (GLOSSARY): **bot branch** = `tc/pr-<N>` in `cubrid-testcases` (sql, medium) and `cubrid-testcases-private-ex` (shell); **flake**, **always-failing case**, **sync mismatch**, **temporary exclusion**; **머지 준비 완료** = the required gha-ci checks green and at least one APPROVED review. Why a green under exclusion counts: ADR 0076.

Without asking, this skill posts `/run all`, `/run rerun` and `/run sql sql_by_cci` and pushes TEMP commits to the bot branches. It edits no engine code and merges nothing: an engine-caused failure goes back to the PR's lead, a merge to `cubrid-pr-merge`.

## State

Keep the PR's CI state in its auto-memory state file (`pr<N>-ci-state.md` when the PR has none): engine head sha, current run id, rerun count, each failed case with its verdict and evidence, each TEMP commit sha. Every invocation starts by reading it and `gh pr view <N> -R CUBRID/cubrid --json state,headRefOid,mergeStateStatus`; a merged or closed PR ends the work. A verdict without its evidence line in the state file is not a verdict.

## 1. Read the run for the current head

1. `gh pr checks <N> -R CUBRID/cubrid`. When no gha-ci run covers the current engine head, post `gh pr comment <N> -R CUBRID/cubrid --body '/run all'` and wait. A comment-triggered run's `headSha` can differ from what it tested: read the `resolved: ... sha=` lines of its `gate`/`plan` job log.
2. **Still running** → wait.
3. **Finished with failures in `test_sql`, `test_sql_by_cci`, `test_medium` or `test_shell`** → read `http://192.168.1.48:30080/runs/<run id>/<suite>/collect/failed.list`, [triage](#triage) every case, act, then post one `/run rerun <run id>` for the whole pass (or `/run sql sql_by_cci` for a one-shard artifact) and wait. `test_sql_by_cci` is not a required check (`gh pr checks <N> --required` does not list it): its failed cases are triaged only to find the ones this PR caused, which go back to the PR's lead; every other case gets no TEMP exclusion and no rerun and goes into the report as a non-required failure, and nobody is pinged about it. (P13)
4. **Required checks green** (`gh pr checks <N> --required`; `Check TC PRs` aside: it passes only once the TC PRs merge, inside `cubrid-pr-merge`) → first confirm what a rerun tested: a `/run rerun` reports under a new run id (the URL in `gh pr checks`), and its `<suite>/plan/split.meta` must show this head's `sha`, the bot branch tip in `tc_sha`, and `rerun_failed=` the earlier failure count; `plan/cases.list` names the cases it ran. (P3) Then report: a draft engine PR is first made ready for review (`gh pr ready <N>`; its TC PRs stay draft until `cubrid-pr-merge`), and the PR is 머지 준비 완료 only when it is not a draft and has at least one APPROVED review (`gh api --paginate repos/CUBRID/cubrid/pulls/<N>/reviews`); otherwise it is "CI green, 승인 대기". (P11) Every PR of ours that leaves draft — the engine PR and each TC PR in either TC repo — gets `shparkcubrid` requested as a reviewer in the same step (`gh pr edit <n> -R CUBRID/<repo> --add-reviewer shparkcubrid`, checked in `gh pr view <n> -R CUBRID/<repo> --json reviewRequests`): he assigns the reviewers and leaves, or reviews it himself, so no other reviewer is picked at that step. (P12) A non-required failure (`ci/circleci: download-build` is infrastructure) goes into the report.

## Waiting

- **Under `cubrid-orchestrate`** (this session is a work session): after posting, send `CI 대기` and end the turn. The notifier sees the run finish and the orchestrator types `/ci-test-result-handle <N>` in.
- **Otherwise**: A wait on CI is a `ScheduleWakeup` of 2700 s, never 3600 s, plus a `run_in_background` script that polls `gh pr checks` and exits when no `gha-ci: test_*` check is pending: the harness compacts an idle session about 55 minutes after its last turn, and a wake-up due after that compaction did not fire. (P5) The wake-up prompt is the invoking skill's: `/cubrid-pr-merge <N>` inside a merge, else `/ci-test-result-handle <N>`. After a `/run rerun`, the background watcher waits for the `gha-ci: test_*` checks to point at a run id other than the one just rerun and then for none to be pending: the checks keep the old run's result until the rerun's plan reports, so a watcher that only waits for "none pending" exits at once. (P7)

## Triage

Every failed case gets exactly one verdict, proven in this order — cheapest evidence first:

| Verdict | Evidence | Action |
|---|---|---|
| **always-failing case** | the case is in `failed.list` of every finished full shell/sql run of unrelated PRs since it appeared (at least 5 runs, N of N) and its engine commit is an ancestor of this head (P1); or it fails on the develop archive build with TC develop (`just ctp <suite> <case dirs>`, `BUILD=` the unpacked `builds/develop/<sha>/debug`, `TC_REF=develop`) | temporary exclusion |
| **sync mismatch** | the case (or its answer) came to TC develop with another PR whose engine commit is missing from this PR's head, or the reverse — the squash commit messages on both develops carry the CBRD key: `git log origin/develop -- <case path>` in the TC repo, then `git merge-base --is-ancestor <engine commit of that key> <engine head>` | temporary exclusion |
| **flake** | the same case in `failed.list` of some, not all, unrelated PRs' runs or a develop dispatch | first failure: plain `/run rerun`; the same case failing again: temporary exclusion |
| **suspected flake** | the case fails in no other run, and it exercises nothing the PR's diff can reach (a broker parameter case against a parallel scan fix) — read the failing check in the shard's `feedback.log` (P2) | plain `/run rerun`; passing on the same head proves the flake, failing again is engine-caused |
| **engine-caused** | passes on the develop build with the same TC ref and fails on the PR head — and the default whenever none of the above is proven | **stop** |

Other runs are read from the artifact server: the index `http://192.168.1.48:30080/runs/` lists run ids (take the newest ~120), `<id>/<suite>/collect/failed.list` and `verdict` exist only for finished runs (`curl -sf`, a 404 is a running run), and `<id>/<suite>/plan/split.meta` names the run's `sha`, `tc_branch` and `total` (a full run has thousands; a rerun a handful). One shard's log is `<id>/<suite>/shard/<nn>/artifacts/feedback.log`.

A failed shell case with a core is judged by the core's stack before by how rarely it fails: the `CORE ANALYZER` block of `<suite>/shard/<nn>/artifacts/feedback.log` carries its `SUMMARY` line and frames, and a frame in a function the PR changed makes it engine-caused even when the case failed in 1 of 50 runs. (P4)

A case that fails in most but not all runs of other PRs is checked for a sync mismatch before it is called a flake: `git log origin/develop -3 -- <case dir>` in the TC repo names the PR that last touched the case or its answers, and when that key's engine PR is still open (`gh pr list -R CUBRID/cubrid --search "<CBRD key> in:title" --state all`) the case fails on every branch that took the TC commit and passes on the branches that have not, so the run counts alone read as a flake. (P6)

A failure list that several unrelated PRs' runs share case for case, while other runs of the same period pass those cases, is split before it is called a flake: take the TC develop commit of that period that rewrote answers in bulk (`git log origin/develop -- <answer of a failed case>` in the TC repo) and tabulate, with `git merge-base --is-ancestor <that commit> <tc_sha>`, whether each failing and each passing run's `tc_sha` (from `plan/split.meta`) contains it; when exactly the failing runs lack it, the verdict is sync mismatch and the fix is a merge of TC develop into this PR's bot branches (TEMP commits kept) followed by `/run sql sql_by_cci`, never an exclusion of the list. (P14)

A sync mismatch whose fix is a TC develop commit that revised the failing cases for an engine commit already in this head is fixed by `git cherry-pick -x` of only those revising commits onto the bot branch when TC develop also carries cases of engine PRs this head lacks (`git merge-base --is-ancestor <their engine commit> <engine head>` for each TC commit between the branch's cut and develop): a merge of develop there trades the old mismatch for new ones; the cherry-picks are no TEMP commits and owe no revert, and the rerun is `/run rerun <run id>`. (P15)

A failure that appears only in a one-shard `/run rerun` is not a flake's second failure and gets no exclusion. A `/run rerun` runs every failed case's whole top-level directory in one shard (`par=1`, directories in name order), so a case that fails only there — it inherits session variables or server state from the directories ahead of it — is cleared by `/run sql sql_by_cci` (ten shards split by top-level directory), or for medium by `/run medium` (all eight directories in order), never by another rerun; read the rerun's `plan/cases.list` and the case in `failed.list` of recent full runs before calling it the PR's. (P9)

Before a local reproduction of a case that newly fails on develop, look for work already on it: `gh pr list -R CUBRID/<tc repo> --search "<case name>" --state all` and a JQL `text ~ "<case name>"` over the last two weeks, because the author of the commit that broke it may already have filed the issue and revised the case. (P10)

## Temporary exclusion

In a worktree of the bot branch (`~/dev/cubrid-tc-worktree/`, `~/dev/cubrid-tc-ex-worktree/`; add one for `tc/pr-<N>` rather than checking out in a peer's):

1. One commit per pass that deletes the excluded case files (case, answer, and for shell the case directory), titled `[TEMP, revert before merge] exclude <n> cases for CI`, body = one line per case with its verdict. Push to `origin` (fast-forward).
2. Record the sha, post `/run rerun <run id>`.
3. Never a three-repo develop sync here: a moved engine head costs a `/run all`.

When a PR's CI fails only on cases another PR's TC put on TC develop before its engine PR merged, push a commit titled "[TEMP, revert before merge]" to `tc/pr-<N>` that removes those cases (or takes the answers an open TC PR already fixed for them), post `/run rerun <run id>`, record the commit sha in the PR's state, and undo it with a `git revert` commit (no force-push) before the TC PR is merged or closed — never a three-repo develop sync for this. (P8)

The TEMP commits are reverted by `cubrid-pr-merge` right before the merge; the green under exclusion stays the merge evidence (ADR 0076).

## Stops

Stop, change nothing more, and report with the evidence:

- **engine-caused** failure — with a recommended engine fix; the PR's lead makes it.
- A case still failing after its exclusion, or a fourth `/run rerun` on one head.
- A blocker this skill may not work around: an engine PR closed by accident, a run that never reports.
